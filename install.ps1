#requires -version 5.1
<#
  ssht Windows installer (PowerShell)
  Repo: https://github.com/Hui40/ssh-tool

  Usage:
    powershell -ExecutionPolicy Bypass -File .\install.ps1
    powershell -ExecutionPolicy Bypass -Command "iwr -UseBasicParsing https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.ps1 -OutFile $env:TEMP\ssht_install.ps1; & $env:TEMP\ssht_install.ps1"

  Options:
    -Deps     check/install dependencies after install
    -NoPath   do not modify user PATH
#>
param(
    [switch]$Deps,
    [switch]$NoPath
)
$ErrorActionPreference = "Stop"
$RepoRaw = "https://raw.githubusercontent.com/Hui40/ssh-tool/main"

function Say([string]$m)  { Write-Host "[install] $m" -ForegroundColor Cyan }
function Warn([string]$m) { Write-Host "[warn] $m" -ForegroundColor Yellow }
function Fail([string]$m) { Write-Host "[error] $m" -ForegroundColor Red; exit 1 }

try {
    $homeDir = if ($HOME) { $HOME } elseif ($env:USERPROFILE) { $env:USERPROFILE } else { $env:HOME }
    $binDir = Join-Path $homeDir "bin"
    if (-not (Test-Path -LiteralPath $binDir)) { New-Item -ItemType Directory -Path $binDir -Force | Out-Null }

    $targetPs1 = Join-Path $binDir "ssht.ps1"
    $targetCmd = Join-Path $binDir "ssht.cmd"

    # 1) get ssht.ps1: prefer local file next to this script, otherwise download
    $localPs1 = $null
    if ($PSScriptRoot) {
        $cand = Join-Path $PSScriptRoot "ssht.ps1"
        if (Test-Path -LiteralPath $cand) { $localPs1 = $cand }
    }
    if ($localPs1) {
        Say "using local file: $localPs1"
        Copy-Item -LiteralPath $localPs1 -Destination $targetPs1 -Force
    } else {
        Say "downloading ssht.ps1 ..."
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        try {
            Invoke-WebRequest -Uri "$RepoRaw/ssht.ps1" -OutFile $targetPs1 -UseBasicParsing
        } catch {
            Fail ("download failed: " + $_.Exception.Message)
        }
    }

    # 2) ensure UTF-8 BOM (Windows PowerShell 5.1 needs it to read Chinese correctly)
    try {
        $bytes = [IO.File]::ReadAllBytes($targetPs1)
        $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        if (-not $hasBom) {
            $txt = [Text.Encoding]::UTF8.GetString($bytes)
            [IO.File]::WriteAllText($targetPs1, $txt, (New-Object System.Text.UTF8Encoding -ArgumentList $true))
            Say "re-encoded ssht.ps1 to UTF-8 (BOM)"
        }
    } catch {
        Warn ("BOM check skipped: " + $_.Exception.Message)
    }

    # 3) lenient syntax check (never abort on encoding false-positive)
    try {
        $tok = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($targetPs1, [ref]$tok, [ref]$errs)
        if ($errs -and $errs.Count -gt 0) {
            Warn ("syntax hints: {0} (continuing; verify with 'ssht version')" -f $errs.Count)
        }
    } catch {
        Warn ("syntax check skipped: " + $_.Exception.Message)
    }

    # 4) create ssht.cmd wrapper
    $cmd = @(
        '@echo off',
        'where pwsh >nul 2>&1',
        'if %errorlevel%==0 (',
        '  pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0ssht.ps1" %*',
        ') else (',
        '  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ssht.ps1" %*',
        ')'
    )
    Set-Content -LiteralPath $targetCmd -Value $cmd -Encoding ASCII
    Say "installed: $targetPs1"
    Say "created:   $targetCmd"

    # 5) add to user PATH
    if (-not $NoPath) {
        $cur = [Environment]::GetEnvironmentVariable("Path", "User")
        if (-not $cur) { $cur = "" }
        $parts = $cur.Split(";") | Where-Object { $_ -ne "" }
        if (-not ($parts -contains $binDir)) {
            [Environment]::SetEnvironmentVariable("Path", (($parts + $binDir) -join ";"), "User")
            Say "added $binDir to user PATH (reopen terminal)"
        } else {
            Say "$binDir already in PATH"
        }
        if (-not (($env:Path.Split(";")) -contains $binDir)) { $env:Path = $env:Path + ";" + $binDir }
    }

    if ($Deps) {
        Say "checking dependencies ..."
        & $targetCmd deps | Out-Null
    }

    # 6) version self-check (Windows only)
    if ($env:OS -eq "Windows_NT") {
        try {
            $ver = (& $targetCmd version 2>&1 | Out-String).Trim()
            if ($ver -match "ssht v") { Say "version check OK: $ver" }
            else { Warn ("version check unexpected: " + $ver) }
        } catch {
            Warn ("version check error: " + $_.Exception.Message)
        }
    }

    Say "done. Open a NEW terminal and run:  ssht"
} catch {
    Fail ("install error: " + $_.Exception.Message)
}
