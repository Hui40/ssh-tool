#requires -version 5.1
<#
  ssht Windows 安装脚本 (PowerShell)
  仓库: https://github.com/Hui40/ssh-tool

  用法（任选）:
    powershell -ExecutionPolicy Bypass -File .\install.ps1
    powershell -ExecutionPolicy Bypass -Command "iwr -UseBasicParsing https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.ps1 | iex"

  参数:
    -Deps     安装后自动检查/安装依赖
    -NoPath   不修改 PATH
#>
param(
    [switch]$Deps,
    [switch]$NoPath
)

$ErrorActionPreference = "Stop"
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$RepoRaw = "https://raw.githubusercontent.com/Hui40/ssh-tool/main"

function Say([string]$m) { Write-Host "[安装] $m" -ForegroundColor Cyan }
function Fail([string]$m) { Write-Host "[错误] $m" -ForegroundColor Red; exit 1 }

try {
    $homeDir = if ($HOME) { $HOME } elseif ($env:USERPROFILE) { $env:USERPROFILE } else { $env:HOME }
    $binDir = Join-Path $homeDir "bin"
    if (-not (Test-Path -LiteralPath $binDir)) { New-Item -ItemType Directory -Path $binDir -Force | Out-Null }

    $targetPs1 = Join-Path $binDir "ssht.ps1"
    $targetCmd = Join-Path $binDir "ssht.cmd"

    # 1) 取 ssht.ps1：优先本地同目录，否则下载
    $localPs1 = $null
    if ($PSScriptRoot) {
        $cand = Join-Path $PSScriptRoot "ssht.ps1"
        if (Test-Path -LiteralPath $cand) { $localPs1 = $cand }
    }
    if ($localPs1) {
        Say "使用本地文件: $localPs1"
        Copy-Item -LiteralPath $localPs1 -Destination $targetPs1 -Force
    } else {
        Say "下载 ssht.ps1 ..."
        try {
            Invoke-WebRequest -Uri "$RepoRaw/ssht.ps1" -OutFile $targetPs1 -UseBasicParsing
        } catch {
            Fail ("下载失败: " + $_.Exception.Message)
        }
    }

    # 2) 语法快速检查（仅提示，不因编码差异误判而中止）
    try {
        $tok = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($targetPs1, [ref]$tok, [ref]$errs)
        if ($errs -and $errs.Count -gt 0) {
            Write-Host ("[提示] ssht.ps1 语法提示 {0} 处（继续安装，稍后用 ssht version 验证）。" -f $errs.Count) -ForegroundColor Yellow
        }
    } catch {
        Write-Host ("[提示] 语法检查跳过: " + $_.Exception.Message) -ForegroundColor Yellow
    }

    # 3) 生成 ssht.cmd 包装器
    $cmd = @'
@echo off
where pwsh >nul 2>&1
if %errorlevel%==0 (
  pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0ssht.ps1" %*
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ssht.ps1" %*
)
'@
    Set-Content -LiteralPath $targetCmd -Value $cmd -Encoding ASCII
    Say "已安装: $targetPs1"
    Say "已生成: $targetCmd"

    # 4) 加入用户 PATH
    if (-not $NoPath) {
        $cur = [Environment]::GetEnvironmentVariable("Path", "User")
        if (-not $cur) { $cur = "" }
        $parts = $cur.Split(";") | Where-Object { $_ -ne "" }
        if (-not ($parts -contains $binDir)) {
            $new = (($parts + $binDir) -join ";")
            [Environment]::SetEnvironmentVariable("Path", $new, "User")
            Say "已把 $binDir 加入用户 PATH（重开终端后生效）。"
        } else {
            Say "$binDir 已在 PATH 中。"
        }
        if (-not (($env:Path.Split(";")) -contains $binDir)) { $env:Path = $env:Path + ";" + $binDir }
    }

    if ($Deps) {
        Say "检查依赖..."
        & $targetCmd deps | Out-Null
    }

    # 版本自检（仅 Windows，能实际验证脚本可运行）
    if ($env:OS -eq "Windows_NT") {
        try {
            $ver = (& $targetCmd version 2>&1 | Out-String).Trim()
            if ($ver -match "ssht v") { Say ("版本验证通过: " + $ver) }
            else { Write-Host ("[警告] 版本验证未返回预期结果: " + $ver) -ForegroundColor Yellow }
        } catch {
            Write-Host ("[警告] 版本验证出错: " + $_.Exception.Message) -ForegroundColor Yellow
        }
    }

    Say "安装完成！新开一个终端，运行  ssht  即可（首次可在菜单 3 检查依赖）。"
} catch {
    Fail ("安装出错: " + $_.Exception.Message)
}
