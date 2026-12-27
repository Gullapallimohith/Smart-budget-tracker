[CmdletBinding()]
param(
    [ValidateSet("Staged", "Working", "Outgoing", "All")]
    [string]$Mode = "Staged",
    [string]$RepoRoot = "",
    [string]$RemoteRef = "origin/main"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
}

# Existing baseline dev/test placeholder already present in commit fe27af2
$AllowedBaselineStrings = @(
    "SmartBudgetTrackerSuperSecretKeyForJWTTokenGeneration2025!"
)

$ForbiddenFileRegexes = @(
    '(?i)(^|[\\/])\.env(\..+)?$',
    '(?i)\.pem$',
    '(?i)\.key$',
    '(?i)\.p12$',
    '(?i)\.pfx$',
    '(?i)\.jks$',
    '(?i)\.keystore$',
    '(?i)\.token$',
    '(?i)(^|[\\/])\.(npmrc|netrc|pypirc)$',
    '(?i)\.(db|sqlite|sqlite3|mv\.db|trace\.db|h2\.db)$',
    '(?i)(^|[\\/])dump\.sql$',
    '(?i)\.sql\.bak$',
    '(?i)\.(csv|xlsx|xls|ofx|qif|qfx)$',
    '(?i)(^|[\\/])application-(local|prod|secret)\.(properties|yml|yaml)$',
    '(?i)(^|[\\/]).*(secret|credential|bank|statement|financial[-_]?record|personal[-_]?finance).*\.(json|ya?ml|properties|txt|xml|conf|ini)$'
)

$ForbiddenFileAllowlist = @(
    '(?i)^\.env\.example$'
)

$ContentRules = @(
    @{ Name = "Private Key Block"; Regex = '-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----' },
    @{ Name = "GitHub Token"; Regex = '\b(ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|ghu_[A-Za-z0-9]{20,}|ghs_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b' },
    @{ Name = "AWS Access Key"; Regex = '\b(AKIA|ASIA)[0-9A-Z]{16}\b' },
    @{ Name = "API Secret Key (sk-/AIza/xox)"; Regex = '\b(sk_live_[0-9a-zA-Z]{16,}|sk-[A-Za-z0-9]{20,}|AIza[0-9A-Za-z\-_]{35}|xox[baprs]-[0-9A-Za-z-]{10,})\b' },
    @{ Name = "Hardcoded JWT Token"; Regex = '\beyJ[A-Za-z0-9_-]{12,}\.[A-Za-z0-9_-]{12,}\.[A-Za-z0-9_-]{12,}\b' },
    @{ Name = "Database URL With Embedded Credentials"; Regex = '(?i)(jdbc:[a-z0-9]+://|mongodb(\+srv)?://|postgres(ql)?://|mysql://)[^\s/"'']+:[^\s@"'']+@[A-Za-z0-9.\-]+' },
    @{ Name = "Hardcoded Secret/Password/Token Assignment"; Regex = '(?i)(api[_-]?key|secret[_-]?key|access[_-]?token|auth[_-]?token|client[_-]?secret|private[_-]?key|db[_-]?password|spring\.datasource\.password|jwt\.secret)\s*[:=]\s*["'']?(?!\$\{|your_|replace_with_|example|demo|null\b|empty\b|<)[A-Za-z0-9!@#$%^&*_+\-=/.]{8,}["'']?' },
    @{ Name = "Bank Account / Routing / IFSC Identifier"; Regex = '(?i)(bank[_\s-]*account[_\s-]*(no|num|number)?|routing[_\s-]*(no|num|number)|ifsc[_\s-]*(code)?|iban)\s*[:=]\s*["'']?[A-Za-z0-9]{6,}["'']?' },
    @{ Name = "Payment Card Number"; Regex = '\b(?:4[0-9]{12}(?:[0-9]{3})?|5[1-5][0-9]{14}|3[47][0-9]{13})\b' },
    @{ Name = "US SSN Pattern"; Regex = '\b\d{3}-\d{2}-\d{4}\b' },
    @{ Name = "Indian PAN Pattern"; Regex = '\b[A-Z]{5}\d{4}[A-Z]\b' }
)

$Findings = [System.Collections.Generic.List[string]]::new()
$Advisory = [System.Collections.Generic.List[string]]::new()

function Test-FilenameForbidden {
    param([string]$RelPath)
    $norm = $RelPath.Replace('\', '/')
    foreach ($allow in $ForbiddenFileAllowlist) {
        if ($norm -match $allow) { return $false }
    }
    foreach ($rx in $ForbiddenFileRegexes) {
        if ($norm -match $rx) { return $true }
    }
    return $false
}

function Scan-TextLines {
    param(
        [string]$SourceLabel,
        [string[]]$Lines,
        [bool]$AllowKnownBaseline = $false
    )
    $normSource = $SourceLabel.Replace('\', '/')
    # Skip scanning the secret scanner itself or documentation/lockfiles for regex/token words
    if ($normSource -match '(^|/)scripts/secret-scan\.ps1$' -or $normSource -match '(^|/)frontend/package-lock\.json$') {
        return
    }
    $isExampleOrDoc = ($normSource -match '(^|/)\.env\.example$' -or $normSource -match '\.md$')
    $lineNum = 0
    foreach ($line in $Lines) {
        $lineNum++
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $isBaseline = $false
        foreach ($allowed in $AllowedBaselineStrings) {
            if ($line.Contains($allowed)) {
                $isBaseline = $true
                break
            }
        }
        foreach ($rule in $ContentRules) {
            if ($isExampleOrDoc -and $rule.Name -eq "Hardcoded Secret/Password/Token Assignment") {
                continue
            }
            if ($line -match $rule.Regex) {
                if ($isBaseline -and $AllowKnownBaseline) {
                    $Advisory.Add("[$SourceLabel`:$lineNum] Known baseline dev/test placeholder detected ($($rule.Name))")
                } else {
                    $Findings.Add("[$SourceLabel`:$lineNum] $($rule.Name)")
                }
            }
        }
    }
}

Push-Location $RepoRoot
try {
    if ($Mode -in @("Staged", "All")) {
        $stagedFiles = @(git diff --cached --name-only --diff-filter=ACMR 2>$null)
        foreach ($f in $stagedFiles) {
            if ([string]::IsNullOrWhiteSpace($f)) { continue }
            if (Test-FilenameForbidden $f) {
                $Findings.Add("[Staged File] Forbidden sensitive/excluded file pattern: $f")
                continue
            }
            $diffLines = @(git diff --cached -U0 -- "$f" 2>$null | Where-Object { $_ -match '^\+[^+]' } | ForEach-Object { $_.Substring(1) })
            if ($diffLines.Count -gt 0) {
                Scan-TextLines -SourceLabel "staged:$f" -Lines $diffLines -AllowKnownBaseline $false
            }
        }
    }

    if ($Mode -in @("Working", "All")) {
        $workingFiles = @(git status --porcelain -uall 2>$null | ForEach-Object {
            if ($_.Length -gt 3) {
                $p = $_.Substring(3)
                if ($p -match ' -> ') { $p = ($p -split ' -> ')[-1] }
                $p.Trim('"')
            }
        })
        foreach ($f in $workingFiles) {
            if ([string]::IsNullOrWhiteSpace($f)) { continue }
            if (Test-FilenameForbidden $f) {
                $Findings.Add("[Working Tree] Sensitive/excluded file detected: $f")
                continue
            }
            $full = Join-Path $RepoRoot $f
            if ((Test-Path $full -PathType Leaf) -and ((Get-Item $full).Length -lt 2MB)) {
                $content = Get-Content -LiteralPath $full -ErrorAction SilentlyContinue
                if ($content) {
                    Scan-TextLines -SourceLabel "working:$f" -Lines $content -AllowKnownBaseline $false
                }
            }
        }
    }

    if ($Mode -in @("Outgoing", "All")) {
        $hasRemote = $false
        git rev-parse --verify $RemoteRef 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $hasRemote = $true }

        $range = if ($hasRemote) { "$RemoteRef..HEAD" } else { "HEAD" }
        $commits = @(git rev-list $range 2>$null)
        foreach ($c in $commits) {
            if ([string]::IsNullOrWhiteSpace($c)) { continue }
            $shortSha = $c.Substring(0, 7)
            $filesInCommit = @(git diff-tree --root --no-commit-id --name-only --diff-filter=ACMR -r $c 2>$null)
            $isExistingHistory = ($c -eq "fe27af27b994f12a640677b260d227f3ce7b205b")
            foreach ($f in $filesInCommit) {
                if ([string]::IsNullOrWhiteSpace($f)) { continue }
                if (Test-FilenameForbidden $f) {
                    $Findings.Add("[Commit $shortSha] Forbidden file in outgoing history: $f")
                    continue
                }
                $patchLines = @(git show --format= -U0 $c -- "$f" 2>$null | Where-Object { $_ -match '^\+[^+]' } | ForEach-Object { $_.Substring(1) })
                if ($patchLines.Count -gt 0) {
                    Scan-TextLines -SourceLabel "commit:$shortSha`:$f" -Lines $patchLines -AllowKnownBaseline $isExistingHistory
                }
            }
        }
    }

    foreach ($adv in $Advisory) {
        Write-Warning $adv
    }

    if ($Findings.Count -gt 0) {
        Write-Error ("SECRET SCAN FAILED - Push/Commit blocked! Findings:`n - " + ($Findings -join "`n - "))
        exit 1
    }

    Write-Output "SECRET SCAN PASSED (Mode=$Mode, Advisories=$($Advisory.Count), Findings=0)"
    exit 0
}
finally {
    Pop-Location
}
