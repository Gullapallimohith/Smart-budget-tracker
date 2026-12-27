[CmdletBinding()]
param(
    [int]$DebounceSeconds = 60,
    [int]$RetryIntervalSeconds = 30,
    [string]$Remote = "origin",
    [string]$Branch = "main",
    [string]$RepoRoot = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
}

$env:GCM_INTERACTIVE = "never"
$env:GIT_TERMINAL_PROMPT = "0"

$LogDir = Join-Path $PSScriptRoot "logs"
$null = New-Item -ItemType Directory -Path $LogDir -Force

$LogFile = Join-Path $LogDir "auto-sync.log"
$PidFile = Join-Path $LogDir "sync.pid"
$StatusFile = Join-Path $LogDir "status.json"
$AlertFile = Join-Path $LogDir "ALERT.txt"
$StopSignalFile = Join-Path $LogDir "stop.signal"
$ScannerScript = Join-Path $PSScriptRoot "secret-scan.ps1"

function Write-SyncLog {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR", "SUCCESS", "SECURITY", "CONFLICT", "NETWORK")]
        [string]$Level = "INFO"
    )
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $line = "[$ts] [$Level] $Message"
    try {
        if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 2MB)) {
            $backup = "$LogFile.1"
            if (Test-Path $backup) { Remove-Item $backup -Force -ErrorAction SilentlyContinue }
            Move-Item $LogFile $backup -Force -ErrorAction SilentlyContinue
        }
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
    } catch {}
}

function Show-DesktopAlert {
    param(
        [string]$Title,
        [string]$Message
    )
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
        $notify = New-Object System.Windows.Forms.NotifyIcon
        $notify.Icon = [System.Drawing.SystemIcons]::Warning
        $notify.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Warning
        $notify.BalloonTipTitle = $Title
        $notify.BalloonTipText = $Message
        $notify.Visible = $true
        $notify.ShowBalloonTip(8000)
        Start-Sleep -Milliseconds 500
        $notify.Dispose()
    } catch {
        # Headless or non-interactive session; file log + ALERT.txt still recorded
    }
}

function Set-Alert {
    param(
        [string]$Kind,
        [string]$Message
    )
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $content = @"
[$ts] [$Kind]
Repository: $RepoRoot
Details: $Message

Resolution:
- Review the issue above and resolve it manually.
- Once resolved, clear or delete this alert (or save an updated file) and restart/verify via:
  powershell -ExecutionPolicy Bypass -File scripts\sync-service.ps1 status
"@
    [System.IO.File]::WriteAllText($AlertFile, $content, [System.Text.UTF8Encoding]::new($false))
    Show-DesktopAlert -Title "Smart Budget Tracker Sync Alert ($Kind)" -Message $Message
}

function Clear-Alert {
    if (Test-Path $AlertFile) {
        Remove-Item $AlertFile -Force -ErrorAction SilentlyContinue
    }
}

$script:State = [ordered]@{
    state             = "Starting"
    pid               = $PID
    repoRoot          = $RepoRoot
    remote            = $Remote
    branch            = $Branch
    debounceSeconds   = $DebounceSeconds
    startedAt         = (Get-Date).ToString("o")
    lastHeartbeat     = (Get-Date).ToString("o")
    lastEvent         = $null
    lastEventTime     = $null
    lastSyncTime      = $null
    lastCommitId      = $null
    pendingChanges    = $false
    pendingPush       = $false
    lastError         = $null
    alert             = $null
}

function Save-Status {
    $script:State.lastHeartbeat = (Get-Date).ToString("o")
    try {
        [System.IO.File]::WriteAllText($StatusFile, ($script:State | ConvertTo-Json -Depth 4), [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function Get-WorkingTreeSnapshot {
    $lines = @(git status --porcelain -uall 2>$null | Sort-Object)
    return ($lines -join "`n")
}

function Test-GitInProgressState {
    $gitDir = Join-Path $RepoRoot ".git"
    return (
        (Test-Path (Join-Path $gitDir "MERGE_HEAD")) -or
        (Test-Path (Join-Path $gitDir "rebase-merge")) -or
        (Test-Path (Join-Path $gitDir "rebase-apply")) -or
        (Test-Path (Join-Path $gitDir "CHERRY_PICK_HEAD"))
    )
}

function Get-CommitMessageFromStaged {
    $changes = @(git diff --cached --name-status 2>$null)
    if ($changes.Count -eq 0) {
        return "Auto-sync: update workspace"
    }

    $added = [System.Collections.Generic.List[string]]::new()
    $modified = [System.Collections.Generic.List[string]]::new()
    $deleted = [System.Collections.Generic.List[string]]::new()
    $renamed = [System.Collections.Generic.List[string]]::new()
    $scopes = [System.Collections.Generic.HashSet[string]]::new()
    $details = [System.Collections.Generic.List[string]]::new()

    foreach ($line in $changes) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $parts = $line -split "`t"
        $status = $parts[0]
        $path = if ($parts.Count -ge 3) { "$($parts[1]) -> $($parts[2])" } elseif ($parts.Count -ge 2) { $parts[1] } else { $line }
        $targetPath = if ($parts.Count -ge 3) { $parts[2] } elseif ($parts.Count -ge 2) { $parts[1] } else { $line }

        $details.Add("- $status $path")
        if ($targetPath -match '^frontend/') { $null = $scopes.Add("frontend") }
        elseif ($targetPath -match '^backend/') { $null = $scopes.Add("backend") }
        elseif ($targetPath -match '^scripts/') { $null = $scopes.Add("scripts") }
        elseif ($targetPath -match '^\.github/') { $null = $scopes.Add("ci") }
        elseif ($targetPath -match '(?i)readme|\.md$') { $null = $scopes.Add("docs") }
        else { $null = $scopes.Add("repo") }

        $leaf = [System.IO.Path]::GetFileName($targetPath)
        if ($status -match '^A') { $added.Add($leaf) }
        elseif ($status -match '^D') { $deleted.Add($leaf) }
        elseif ($status -match '^R') { $renamed.Add("$(([System.IO.Path]::GetFileName($parts[1]))) -> $leaf") }
        else { $modified.Add($leaf) }
    }

    $summaryParts = [System.Collections.Generic.List[string]]::new()
    if ($added.Count -eq 1 -and $modified.Count -eq 0 -and $deleted.Count -eq 0 -and $renamed.Count -eq 0) {
        $summaryParts.Add("add $($added[0])")
    } elseif ($modified.Count -eq 1 -and $added.Count -eq 0 -and $deleted.Count -eq 0 -and $renamed.Count -eq 0) {
        $summaryParts.Add("update $($modified[0])")
    } elseif ($deleted.Count -eq 1 -and $added.Count -eq 0 -and $modified.Count -eq 0 -and $renamed.Count -eq 0) {
        $summaryParts.Add("remove $($deleted[0])")
    } elseif ($renamed.Count -eq 1 -and $added.Count -eq 0 -and $modified.Count -eq 0 -and $deleted.Count -eq 0) {
        $summaryParts.Add("rename $($renamed[0])")
    } else {
        if ($added.Count -gt 0) { $summaryParts.Add("add $($added.Count) file$(if($added.Count -gt 1){'s'})") }
        if ($modified.Count -gt 0) { $summaryParts.Add("update $($modified.Count) file$(if($modified.Count -gt 1){'s'})") }
        if ($renamed.Count -gt 0) { $summaryParts.Add("rename $($renamed.Count) file$(if($renamed.Count -gt 1){'s'})") }
        if ($deleted.Count -gt 0) { $summaryParts.Add("delete $($deleted.Count) file$(if($deleted.Count -gt 1){'s'})") }
    }

    $scopeText = ($scopes | Sort-Object) -join ", "
    $subject = "Auto-sync: $($summaryParts -join ', ') ($scopeText)"
    $bodyLines = $details | Select-Object -First 20
    if ($details.Count -gt 20) {
        $bodyLines += "- ...and $($details.Count - 20) more change(s)"
    }
    return "$subject`n`n$($bodyLines -join "`n")"
}

function Test-IsNetworkFailure {
    param([string]$OutputText)
    return $OutputText -match '(?i)(Could not resolve host|unable to access|Failed to connect|Connection timed out|Connection reset|network is unreachable|name resolution|SSL_ERROR|Recv failure|Send failure|Empty reply from server|Temporary failure)'
}

function Invoke-SyncCycle {
    param([string]$TriggerReason)

    if (Test-GitInProgressState) {
        $msg = "Git merge/rebase is currently in progress. Resolve conflicts manually before auto-sync can continue."
        Write-SyncLog $msg "CONFLICT"
        $script:State.state = "ConflictPaused"
        $script:State.alert = $msg
        $script:State.lastError = $msg
        Set-Alert -Kind "MERGE_CONFLICT" -Message $msg
        Save-Status
        return "Paused"
    }

    $currentBranch = ("$(git rev-parse --abbrev-ref HEAD 2>$null)").Trim()
    if ($currentBranch -ne $Branch) {
        $msg = "Active branch is '$currentBranch' instead of '$Branch'. Auto-sync paused to avoid pushing to wrong branch."
        Write-SyncLog $msg "WARN"
        $script:State.state = "PausedBranchMismatch"
        $script:State.lastError = $msg
        Save-Status
        return "Paused"
    }

    # Check working tree changes and stage eligible files
    $snapshotBefore = Get-WorkingTreeSnapshot
    $committedNow = $false

    if (-not [string]::IsNullOrWhiteSpace($snapshotBefore)) {
        Write-SyncLog "Triggering sync ($TriggerReason). Staging eligible changes..." "INFO"
        $null = git add -A 2>&1

        $stagedFiles = @(git diff --cached --name-only 2>$null)
        if ($stagedFiles.Count -gt 0) {
            # Verify tree actually differs from HEAD (avoid empty/duplicate commits)
            $stagedTree = ("$(git write-tree 2>$null)").Trim()
            $headTree = ("$(git rev-parse 'HEAD^{tree}' 2>$null)").Trim()

            if ($stagedTree -eq $headTree) {
                Write-SyncLog "Staged tree matches HEAD^{tree}; skipping duplicate/empty commit." "INFO"
                $null = git reset HEAD --quiet 2>$null
            } else {
                # Secret scan before every automatic commit
                $scanOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScannerScript -Mode Staged -RepoRoot $RepoRoot 2>&1 | Out-String
                if ($LASTEXITCODE -ne 0) {
                    $null = git reset HEAD --quiet 2>$null
                    $errMsg = "Secret scan blocked commit: $($scanOutput.Trim())"
                    Write-SyncLog $errMsg "SECURITY"
                    $script:State.state = "SecurityBlocked"
                    $script:State.alert = $errMsg
                    $script:State.lastError = $errMsg
                    Set-Alert -Kind "SECRET_DETECTED" -Message $errMsg
                    Save-Status
                    return "SecurityBlocked"
                }

                $commitMsg = Get-CommitMessageFromStaged
                $msgFile = Join-Path $LogDir "commit-msg.tmp"
                [System.IO.File]::WriteAllText($msgFile, $commitMsg, [System.Text.UTF8Encoding]::new($false))
                $commitOut = git commit -F $msgFile 2>&1 | Out-String
                Remove-Item $msgFile -Force -ErrorAction SilentlyContinue

                if ($LASTEXITCODE -ne 0) {
                    if ($commitOut -match '(?i)nothing to commit|no changes added') {
                        Write-SyncLog "Nothing to commit after staging." "INFO"
                    } else {
                        Write-SyncLog "Commit failed: $($commitOut.Trim())" "ERROR"
                        $script:State.lastError = $commitOut.Trim()
                        Save-Status
                        return "Error"
                    }
                } else {
                    $sha = ("$(git rev-parse --short HEAD 2>$null)").Trim()
                    $subjectLine = ($commitMsg -split "`n")[0]
                    Write-SyncLog "Created commit $sha - $subjectLine" "SUCCESS"
                    $script:State.lastCommitId = ("$(git rev-parse HEAD 2>$null)").Trim()
                    $committedNow = $true
                    Clear-Alert
                }
            }
        }
    }

    # Fetch remote changes before pushing
    $fetchOut = git fetch $Remote $Branch 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        if (Test-IsNetworkFailure $fetchOut) {
            Write-SyncLog "Network unavailable during fetch ($($fetchOut.Trim())). Will retry in ${RetryIntervalSeconds}s." "NETWORK"
            $script:State.state = "WaitingForNetwork"
            $script:State.pendingPush = $true
            $script:State.lastError = "Network unavailable during fetch"
            Save-Status
            return "NetworkRetry"
        } else {
            Write-SyncLog "git fetch failed: $($fetchOut.Trim())" "ERROR"
            $script:State.state = "Error"
            $script:State.lastError = $fetchOut.Trim()
            Set-Alert -Kind "REMOTE_FETCH_ERROR" -Message $fetchOut.Trim()
            Save-Status
            return "Error"
        }
    }

    $countsRaw = ("$(git rev-list --left-right --count "HEAD...$Remote/$Branch" 2>$null)").Trim()
    $counts = if ($countsRaw) { $countsRaw -split '\s+' } else { @() }
    $ahead = if ($counts.Count -ge 1 -and $counts[0]) { [int]$counts[0] } else { 0 }
    $behind = if ($counts.Count -ge 2 -and $counts[1]) { [int]$counts[1] } else { 0 }

    if ($behind -gt 0) {
        Write-SyncLog "Remote $Remote/$Branch has $behind new commit(s) (local ahead=$ahead). Synchronizing safely..." "INFO"
        if ($ahead -eq 0) {
            $pullOut = git pull --ff-only $Remote $Branch 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) {
                Write-SyncLog "Fast-forward pull failed: $($pullOut.Trim())" "ERROR"
                $script:State.state = "Error"
                $script:State.lastError = $pullOut.Trim()
                Save-Status
                return "Error"
            }
            Write-SyncLog "Fast-forwarded local $Branch to match $Remote/$Branch." "SUCCESS"
        } else {
            $mergeOut = git merge --no-edit "$Remote/$Branch" 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) {
                $conflicts = @(git diff --name-only --diff-filter=U 2>$null)
                $null = git merge --abort 2>&1
                $conflictList = if ($conflicts.Count -gt 0) { $conflicts -join ", " } else { "unknown files" }
                $msg = "Merge conflict detected against $Remote/$Branch in: $conflictList. Auto-sync aborted merge cleanly to keep workspace unbroken and has paused. Run 'git pull $Remote $Branch' to resolve manually."
                Write-SyncLog $msg "CONFLICT"
                $script:State.state = "ConflictPaused"
                $script:State.alert = $msg
                $script:State.lastError = $msg
                Set-Alert -Kind "MERGE_CONFLICT" -Message $msg
                Save-Status
                return "Conflict"
            }
            Write-SyncLog "Merged remote changes cleanly with no conflicts." "SUCCESS"
        }
        $countsRaw2 = ("$(git rev-list --left-right --count "HEAD...$Remote/$Branch" 2>$null)").Trim()
        $counts = if ($countsRaw2) { $countsRaw2 -split '\s+' } else { @() }
        $ahead = if ($counts.Count -ge 1 -and $counts[0]) { [int]$counts[0] } else { 0 }
    }

    if ($ahead -gt 0) {
        # Final outgoing commit scan before push
        $outScan = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScannerScript -Mode Outgoing -RepoRoot $RepoRoot -RemoteRef "$Remote/$Branch" 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) {
            $errMsg = "Outgoing commit history secret scan failed: $($outScan.Trim())"
            Write-SyncLog $errMsg "SECURITY"
            $script:State.state = "SecurityBlocked"
            $script:State.alert = $errMsg
            $script:State.lastError = $errMsg
            Set-Alert -Kind "SECRET_DETECTED" -Message $errMsg
            Save-Status
            return "SecurityBlocked"
        }

        $pushOut = git push -u $Remote $Branch 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) {
            if (Test-IsNetworkFailure $pushOut) {
                Write-SyncLog "Push failed due to network connectivity ($($pushOut.Trim())). Retrying in ${RetryIntervalSeconds}s." "NETWORK"
                $script:State.state = "WaitingForNetwork"
                $script:State.pendingPush = $true
                $script:State.lastError = "Network unavailable during push"
                Save-Status
                return "NetworkRetry"
            } else {
                Write-SyncLog "Push failed: $($pushOut.Trim())" "ERROR"
                $script:State.state = "Error"
                $script:State.pendingPush = $true
                $script:State.lastError = $pushOut.Trim()
                Set-Alert -Kind "PUSH_FAILED" -Message $pushOut.Trim()
                Save-Status
                return "Error"
            }
        }

        $headSha = ("$(git rev-parse --short HEAD 2>$null)").Trim()
        Write-SyncLog "Successfully pushed $ahead commit(s) to $Remote/$Branch (HEAD=$headSha)." "SUCCESS"
        $script:State.lastSyncTime = (Get-Date).ToString("o")
        $script:State.lastCommitId = ("$(git rev-parse HEAD 2>$null)").Trim()
        $script:State.pendingPush = $false
        $script:State.lastError = $null
        $script:State.alert = $null
        Clear-Alert
    } elseif ($committedNow) {
        $script:State.lastSyncTime = (Get-Date).ToString("o")
    }

    $script:State.state = "Watching"
    $script:State.pendingChanges = $false
    $script:State.pendingPush = $false
    $script:State.lastError = $null
    $script:State.alert = $null
    Save-Status
    return "Success"
}

# ── Single-instance Mutex Lock ─────────────────────────────────────────────────
$hash = [System.BitConverter]::ToString(
    [System.Security.Cryptography.SHA256]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes($RepoRoot.ToLowerInvariant()))
).Replace("-", "").Substring(0, 12)
$mutexName = "Local\SmartBudgetTrackerAutoSync_$hash"
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($false, $mutexName, [ref]$createdNew)
$hasLock = $false

try {
    try {
        $hasLock = $mutex.WaitOne(0, $false)
    } catch [System.Threading.AbandonedMutexException] {
        $hasLock = $true
    }

    if (-not $hasLock) {
        Write-SyncLog "Duplicate instance detected (mutex '$mutexName' already held). Exiting." "WARN"
        exit 0
    }

    if (Test-Path $StopSignalFile) {
        Remove-Item $StopSignalFile -Force -ErrorAction SilentlyContinue
    }
    Set-Content -LiteralPath $PidFile -Value $PID -Encoding ASCII

    Push-Location $RepoRoot
    Write-SyncLog "Auto-sync service started (PID=$PID, Debounce=${DebounceSeconds}s, Retry=${RetryIntervalSeconds}s, Target=$Remote/$Branch)." "INFO"

    # Setup FileSystemWatcher for instant detection of create/modify/rename/delete
    $watcher = New-Object System.IO.FileSystemWatcher
    $watcher.Path = $RepoRoot
    $watcher.IncludeSubdirectories = $true
    $watcher.NotifyFilter = [System.IO.NotifyFilters]::FileName -bor [System.IO.NotifyFilters]::DirectoryName -bor [System.IO.NotifyFilters]::LastWrite -bor [System.IO.NotifyFilters]::Size
    $watcher.InternalBufferSize = 65536
    $watcher.EnableRaisingEvents = $true

    $sourceIdPrefix = "SBTWatcher_$PID"
    $null = Register-ObjectEvent -InputObject $watcher -EventName Changed -SourceIdentifier "${sourceIdPrefix}_Changed"
    $null = Register-ObjectEvent -InputObject $watcher -EventName Created -SourceIdentifier "${sourceIdPrefix}_Created"
    $null = Register-ObjectEvent -InputObject $watcher -EventName Deleted -SourceIdentifier "${sourceIdPrefix}_Deleted"
    $null = Register-ObjectEvent -InputObject $watcher -EventName Renamed -SourceIdentifier "${sourceIdPrefix}_Renamed"

    $ignoreRegex = '(?i)(^|[\\/])(\.git|node_modules|target|dist|dist-ssr|\.sync-state|scripts[\\/]logs|\.vscode|\.idea)([\\/]|$)'

    $lastSnapshot = Get-WorkingTreeSnapshot
    $hasPendingChanges = -not [string]::IsNullOrWhiteSpace($lastSnapshot)
    $lastChangeTime = if ($hasPendingChanges) { Get-Date } else { [datetime]::MinValue }
    $lastPollTime = Get-Date
    $lastRetryTime = [datetime]::MinValue
    $blockedSnapshot = $null

    # Check on startup if unpushed commits exist from an offline session
    $initCountsRaw = ("$(git rev-list --left-right --count "HEAD...$Remote/$Branch" 2>$null)").Trim()
    $initCounts = if ($initCountsRaw) { $initCountsRaw -split '\s+' } else { @() }
    $initAhead = if ($initCounts.Count -ge 1 -and $initCounts[0]) { [int]$initCounts[0] } else { 0 }
    if ($initAhead -gt 0) {
        $script:State.pendingPush = $true
        Write-SyncLog "Detected $initAhead unpushed local commit(s) on startup; will sync." "INFO"
    }
    if ($hasPendingChanges) {
        $script:State.pendingChanges = $true
        $script:State.lastEvent = "Uncommitted changes present on startup"
        $script:State.lastEventTime = (Get-Date).ToString("o")
        Write-SyncLog "Detected uncommitted changes on startup; waiting ${DebounceSeconds}s before syncing." "INFO"
    }

    $script:State.state = "Watching"
    $script:State.lastCommitId = ("$(git rev-parse HEAD 2>$null)").Trim()
    Save-Status

    while ($true) {
        if (Test-Path $StopSignalFile) {
            Write-SyncLog "Stop signal received. Shutting down gracefully..." "INFO"
            break
        }

        # Drain FileSystemWatcher events
        $events = @(Get-Event -ErrorAction SilentlyContinue | Where-Object { $_.SourceIdentifier -like "${sourceIdPrefix}_*" })
        foreach ($ev in $events) {
            $fullPath = $ev.SourceEventArgs.FullPath
            $evType = $ev.SourceEventArgs.ChangeType
            Remove-Event -EventIdentifier $ev.EventIdentifier -ErrorAction SilentlyContinue
            if ($fullPath -and ($fullPath -notmatch $ignoreRegex)) {
                $relPath = $fullPath.Replace($RepoRoot, "").TrimStart('\', '/')
                $null = git check-ignore -q -- "$relPath" 2>$null
                if ($LASTEXITCODE -eq 0) { continue }
                $lastChangeTime = Get-Date
                $hasPendingChanges = $true
                $script:State.pendingChanges = $true
                $script:State.lastEvent = "${evType}: $relPath"
                $script:State.lastEventTime = $lastChangeTime.ToString("o")
            }
        }

        # Periodic git status verification every 5s (respects .gitignore & catches missed/startup edits)
        if (((Get-Date) - $lastPollTime).TotalSeconds -ge 5) {
            $lastPollTime = Get-Date
            $currentSnapshot = Get-WorkingTreeSnapshot

            if ($currentSnapshot -ne $lastSnapshot) {
                $lastSnapshot = $currentSnapshot
                $blockedSnapshot = $null
                if (-not [string]::IsNullOrWhiteSpace($currentSnapshot)) {
                    $lastChangeTime = Get-Date
                    $hasPendingChanges = $true
                    $script:State.pendingChanges = $true
                    $script:State.lastEvent = "Working tree change detected"
                    $script:State.lastEventTime = $lastChangeTime.ToString("o")
                    Write-SyncLog "Change detected in working tree; debounce timer reset (${DebounceSeconds}s)." "INFO"
                } else {
                    $hasPendingChanges = $false
                    $script:State.pendingChanges = $false
                }
            }

            Save-Status
        }

        $now = Get-Date
        $debounceElapsed = $hasPendingChanges -and ($lastChangeTime -ne [datetime]::MinValue) -and (($now - $lastChangeTime).TotalSeconds -ge $DebounceSeconds)
        $needsPushRetry = $script:State.pendingPush -and (($now - $lastRetryTime).TotalSeconds -ge $RetryIntervalSeconds)

        if ($debounceElapsed -or $needsPushRetry) {
            $snap = Get-WorkingTreeSnapshot
            if ($blockedSnapshot -and ($snap -eq $blockedSnapshot) -and (-not $needsPushRetry)) {
                # Wait until blocked state is resolved by user
                $hasPendingChanges = $false
                $script:State.pendingChanges = $false
                Save-Status
            } else {
                $reason = if ($debounceElapsed) { "60s quiet period elapsed" } else { "scheduled push retry" }
                $lastRetryTime = $now
                $result = Invoke-SyncCycle -TriggerReason $reason
                $lastSnapshot = Get-WorkingTreeSnapshot
                $hasPendingChanges = $false

                if ($result -in @("SecurityBlocked", "Conflict", "Paused")) {
                    $blockedSnapshot = $lastSnapshot
                } else {
                    $blockedSnapshot = $null
                }
            }
        }

        Start-Sleep -Seconds 2
    }
}
finally {
    try {
        Get-EventSubscriber -ErrorAction SilentlyContinue | Where-Object { $_.SourceIdentifier -like "SBTWatcher_$PID*" } | Unregister-Event -Force -ErrorAction SilentlyContinue
        Get-Event -ErrorAction SilentlyContinue | Where-Object { $_.SourceIdentifier -like "SBTWatcher_$PID*" } | Remove-Event -ErrorAction SilentlyContinue
        if ($watcher) { $watcher.Dispose() }
    } catch {}
    if (Test-Path $StopSignalFile) { Remove-Item $StopSignalFile -Force -ErrorAction SilentlyContinue }
    if (Test-Path $PidFile) {
        $recordedPid = Get-Content $PidFile -ErrorAction SilentlyContinue
        if ($recordedPid -eq "$PID") { Remove-Item $PidFile -Force -ErrorAction SilentlyContinue }
    }
    $script:State.state = "Stopped"
    $script:State.pid = $null
    Save-Status
    Write-SyncLog "Auto-sync service stopped." "INFO"
    try { Pop-Location } catch {}
    if ($hasLock) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
