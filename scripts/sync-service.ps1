[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet("start", "stop", "restart", "status", "logs", "scan", "install-startup", "uninstall-startup")]
    [string]$Action = "status",
    [int]$DebounceSeconds = 60,
    [int]$TailLines = 20
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$LogDir = Join-Path $PSScriptRoot "logs"
$null = New-Item -ItemType Directory -Path $LogDir -Force

$AutoSyncScript = Join-Path $PSScriptRoot "auto-sync.ps1"
$ScannerScript = Join-Path $PSScriptRoot "secret-scan.ps1"
$LogFile = Join-Path $LogDir "auto-sync.log"
$PidFile = Join-Path $LogDir "sync.pid"
$StatusFile = Join-Path $LogDir "status.json"
$AlertFile = Join-Path $LogDir "ALERT.txt"
$StopSignalFile = Join-Path $LogDir "stop.signal"
$TaskName = "SmartBudgetTracker-AutoSync"

function Get-RunningSyncProcesses {
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -like "*$AutoSyncScript*" }
}

function Start-SyncService {
    $existing = @(Get-RunningSyncProcesses)
    if ($existing.Count -gt 0) {
        $pids = ($existing | ForEach-Object { $_.ProcessId }) -join ", "
        Write-Output "Auto-sync service is ALREADY running (PID: $pids)."
        return
    }

    if (Test-Path $StopSignalFile) {
        Remove-Item $StopSignalFile -Force -ErrorAction SilentlyContinue
    }

    $taskObj = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($taskObj -and $DebounceSeconds -eq 60) {
        Start-ScheduledTask -TaskName $TaskName
        for ($i = 0; $i -lt 10; $i++) {
            Start-Sleep -Milliseconds 500
            $running = @(Get-RunningSyncProcesses)
            if ($running.Count -gt 0) { break }
        }
        $running = @(Get-RunningSyncProcesses)
        if ($running.Count -gt 0) {
            $pids = ($running | ForEach-Object { $_.ProcessId }) -join ", "
            Write-Output "Auto-sync service started via Task Scheduler '$TaskName' (PID: $pids, Debounce: ${DebounceSeconds}s)."
            return
        }
    }

    $argList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-WindowStyle", "Hidden",
        "-File", "`"$AutoSyncScript`"",
        "-DebounceSeconds", "$DebounceSeconds"
    )
    $proc = Start-Process -FilePath "powershell.exe" -ArgumentList $argList -WorkingDirectory $RepoRoot -WindowStyle Hidden -PassThru

    Start-Sleep -Seconds 2
    $running = @(Get-RunningSyncProcesses)
    if ($running.Count -gt 0) {
        Write-Output "Auto-sync service started (PID: $($proc.Id), Debounce: ${DebounceSeconds}s)."
    } else {
        Write-Warning "Auto-sync process launched (PID: $($proc.Id)) but is not active. Check $LogFile."
    }
}

function Stop-SyncService {
    $running = @(Get-RunningSyncProcesses)
    $taskObj = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($running.Count -eq 0 -and (-not $taskObj -or $taskObj.State -ne "Running")) {
        if (Test-Path $PidFile) { Remove-Item $PidFile -Force -ErrorAction SilentlyContinue }
        Write-Output "Auto-sync service is not running."
        return
    }

    Set-Content -LiteralPath $StopSignalFile -Value "stop" -Encoding ASCII
    for ($i = 0; $i -lt 10; $i++) {
        Start-Sleep -Milliseconds 500
        if (@(Get-RunningSyncProcesses).Count -eq 0) { break }
    }

    if ($taskObj -and $taskObj.State -eq "Running") {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    }
    $remaining = @(Get-RunningSyncProcesses)
    foreach ($p in $remaining) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path $StopSignalFile) { Remove-Item $StopSignalFile -Force -ErrorAction SilentlyContinue }
    if (Test-Path $PidFile) { Remove-Item $PidFile -Force -ErrorAction SilentlyContinue }
    Write-Output "Auto-sync service stopped."
}

function Show-SyncStatus {
    $running = @(Get-RunningSyncProcesses)
    Write-Output "=== Smart Budget Tracker Auto-Sync Status ==="
    Write-Output "Repository : $RepoRoot"
    if ($running.Count -gt 0) {
        $pids = ($running | ForEach-Object { $_.ProcessId }) -join ", "
        Write-Output "Process    : RUNNING (PID: $pids)"
    } else {
        Write-Output "Process    : STOPPED"
    }

    $taskObj = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($taskObj) {
        Write-Output "Startup    : REGISTERED ($TaskName) [$($taskObj.State)]"
    } else {
        Write-Output "Startup    : NOT REGISTERED"
    }

    if (Test-Path $StatusFile) {
        try {
            $st = Get-Content -LiteralPath $StatusFile -Raw | ConvertFrom-Json
            Write-Output "State      : $($st.state)"
            Write-Output "Last Event : $($st.lastEvent)"
            Write-Output "Last Sync  : $($st.lastSyncTime)"
            Write-Output "Last Commit: $($st.lastCommitId)"
            Write-Output "Pending    : Changes=$($st.pendingChanges), Push=$($st.pendingPush)"
            if ($st.lastError) { Write-Output "Last Error : $($st.lastError)" }
        } catch {}
    }

    Push-Location $RepoRoot
    try {
        $branch = ("$(git rev-parse --abbrev-ref HEAD 2>$null)").Trim()
        $remote = ("$(git remote get-url origin 2>$null)").Trim()
        $changes = @(git status --porcelain -uall 2>$null).Count
        $ahead = ("$(git rev-list --count "origin/main..HEAD" 2>$null)").Trim()
        if (-not $ahead) { $ahead = "N/A (no upstream fetched yet)" }
        Write-Output "Git Branch : $branch -> $remote"
        Write-Output "Git Tree   : $changes uncommitted item(s), $ahead unpushed commit(s)"
    } finally {
        Pop-Location
    }

    if (Test-Path $AlertFile) {
        Write-Output ""
        Write-Output "!!! ACTIVE ALERT ($AlertFile) !!!"
        Get-Content -LiteralPath $AlertFile
    }

    if (Test-Path $LogFile) {
        Write-Output ""
        Write-Output "--- Recent Log Entries (last $TailLines) ---"
        Get-Content -LiteralPath $LogFile -Tail $TailLines
    }
}

function Install-StartupTask {
    $cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AutoSyncScript`" -DebounceSeconds $DebounceSeconds"
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AutoSyncScript`" -DebounceSeconds $DebounceSeconds" -WorkingDirectory $RepoRoot
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -ExecutionTimeLimit ([TimeSpan]::Zero) `
        -RestartCount 3 `
        -RestartInterval (New-TimeSpan -Minutes 1)

    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Description "Automatic GitHub synchronization for Smart Budget Tracker" -Force | Out-Null
    Write-Output "Scheduled task '$TaskName' registered to start automatically at logon for user '$env:USERNAME'."
}

function Uninstall-StartupTask {
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existing) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Output "Scheduled task '$TaskName' removed."
    } else {
        Write-Output "Scheduled task '$TaskName' is not registered."
    }
}

switch ($Action) {
    "start"             { Start-SyncService }
    "stop"              { Stop-SyncService }
    "restart"           { Stop-SyncService; Start-Sleep -Seconds 1; Start-SyncService }
    "status"            { Show-SyncStatus }
    "logs"              { if (Test-Path $LogFile) { Get-Content -LiteralPath $LogFile -Tail $TailLines } else { Write-Output "No log file yet." } }
    "scan"              { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScannerScript -Mode All -RepoRoot $RepoRoot }
    "install-startup"   { Install-StartupTask }
    "uninstall-startup" { Uninstall-StartupTask }
}
