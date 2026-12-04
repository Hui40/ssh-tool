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

    # 2) 校验语法
    try {
        $tok = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($targetPs1, [ref]$tok, [ref]$errs)
        if ($errs -and $errs.Count -gt 0) { Fail "ssht.ps1 语法校验失败，已中止。" }
    } catch { Fail ("语法校验异常: " + $_.Exception.Message) }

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

    Say "安装完成！新开一个终端，运行  ssht  即可（首次可在菜单 3 检查依赖）。"
} catch {
    Fail ("安装出错: " + $_.Exception.Message)
}
