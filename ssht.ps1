#requires -version 5.1
<#
  ssht.ps1 - SSH 工具箱 (Windows / PowerShell 版)  v1.1.0
  仓库: https://github.com/Hui40/ssh-tool

  支持 Windows PowerShell 5.1 与 PowerShell 7+。
  依赖 Windows 自带的 OpenSSH 客户端（ssh.exe / ssh-keygen.exe）。
  密码自动填充需要 PuTTY 的 plink.exe（可选）；更推荐使用密钥登录。

  用法:
    ssht                    进入交互菜单
    ssht <别名>             直连已保存的主机
    ssht connect <名称>     直连已保存的主机
    ssht list [--known|--all]  列出已保存主机 / known_hosts / 两者
    ssht clean <host>       删除某主机的 known_hosts 缓存
    ssht clean all --yes    清空全部 known_hosts 缓存
    ssht deps [--yes]       检查/安装依赖
    ssht update [--check|--yes]  检查/安装更新
    ssht uninstall          卸载（只删本工具自有数据）
    ssht version | help
#>
param(
    [string]$Command = "",
    [string]$Arg1 = "",
    [string]$Arg2 = ""
)
# 形如 --yes / --check 的开关会被 PowerShell 放进 $args，这里统一收好
$script:CliArgs = @($args)

$ErrorActionPreference = "Continue"
# 尽量让中文在 Windows 控制台正确显示
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

$script:Version = "1.1.0"
$script:RepoRaw = "https://raw.githubusercontent.com/Hui40/ssh-tool/main"
$script:PlinkUrl64 = "https://the.earth.li/~sgtatham/putty/latest/w64/plink.exe"
$script:PlinkUrl32 = "https://the.earth.li/~sgtatham/putty/latest/w32/plink.exe"

$script:UserHome = if ($HOME) { $HOME } elseif ($env:USERPROFILE) { $env:USERPROFILE } else { $env:HOME }
$script:SshDir     = Join-Path $script:UserHome ".ssh"
$script:KnownHosts = Join-Path $script:SshDir "known_hosts"
$script:Config     = Join-Path $script:SshDir "config"
$script:HostsDb    = Join-Path $script:SshDir "ssht_hosts"
$script:PassDb     = Join-Path $script:SshDir "ssht_pass"
$script:SettingsFile = Join-Path $script:SshDir "ssht.conf"
$script:RecentFile = Join-Path $script:SshDir "ssht_recent"
$script:LogFile    = Join-Path $script:SshDir "ssht.log"
$script:PuTTYHostKeysPath = "HKCU:\Software\SimonTatham\PuTTY\SshHostKeys"

$script:SelfPath = $PSCommandPath
if (-not $script:SelfPath) { try { $script:SelfPath = $MyInvocation.MyCommand.Path } catch {} }

$script:IsWin = ($PSVersionTable.PSEdition -eq "Desktop") -or ($PSVersionTable.OS -like "*Windows*")

# 运行时设置（由 Load-Settings 读取）
$script:SettingDefaultPort = 22
$script:SettingDefaultUser = "root"
$script:SettingConnectTimeout = 10
$script:SettingServerAliveInterval = 30
$script:SettingServerAliveCountMax = 3
$script:SettingHostKeyPolicy = "accept-new"
$script:SettingColor = "auto"
$script:SettingAscii = "auto"
$script:UseColor = $true

$script:LastFailKind = ""
$script:LastFailText = ""

# ============================================================
#  数据文件读写（UTF-8 无 BOM / LF，读取兼容 BOM / CRLF）
# ============================================================
function Write-Utf8NoBom([string]$Path, [string[]]$Lines) {
    $count = @($Lines).Count
    $content = ""
    if ($count -gt 0) { $content = ($Lines -join [string][char]10) + [char]10 }
    [IO.File]::WriteAllText($Path, $content, (New-Object Text.UTF8Encoding($false)))
}
function Read-DataLines([string]$Path) {
    $out = @()
    if (-not (Test-Path -LiteralPath $Path)) { return ,$out }
    try {
        $lines = [IO.File]::ReadAllLines($Path, (New-Object Text.UTF8Encoding($false)))
    } catch { return ,$out }
    foreach ($l in $lines) {
        if ($l.Length -gt 0 -and $l[0] -eq [char]0xFEFF) { $l = $l.Substring(1) }
        $out += $l.TrimEnd([char]13)
    }
    return ,$out
}

# ============================================================
#  输出 / 交互
# ============================================================
function Write-Piece([string]$Text, [string]$Color = "") {
    if ($null -eq $Text) { $Text = "" }
    if ($script:UseColor -and $Color) { Write-Host $Text -ForegroundColor $Color -NoNewline }
    else { Write-Host $Text -NoNewline }
}
function Info([string]$m) { Write-Piece "[信息] " "Cyan"; Write-Host $m }
function Ok([string]$m)   { Write-Piece "[成功] " "Green"; Write-Host $m }
function Warn([string]$m) { Write-Piece "[警告] " "Yellow"; Write-Host $m }
function Err([string]$m)  { Write-Piece "[错误] " "Red"; Write-Host $m }

function Test-Tty {
    try { return (-not [Console]::IsInputRedirected) } catch { return $true }
}
function Pause-UntilEnter { if (Test-Tty) { [void](Read-Host "按回车键继续...") } }
function Confirm-Action([string]$prompt) {
    $a = $null
    try { $a = Read-Host "$prompt [y/N]" } catch { }
    if ($null -eq $a) { return $false }
    return ($a -match '^(?i)y(es)?$')
}
function Confirm-ActionYes([string]$prompt) {
    $a = $null
    try { $a = Read-Host "$prompt [Y/n]" } catch { }
    if ($null -eq $a) { return $false }
    if ([string]$a -eq "") { return $true }
    return ($a -match '^(?i)y(es)?$')
}
function Get-Width {
    try {
        $w = $Host.UI.RawUI.WindowSize.Width
        if ($w -and $w -ge 20) { return [int]$w }
    } catch {}
    if ($env:COLUMNS -match '^\d+$') { return [int]$env:COLUMNS }
    return 80
}
function Repeat-Char([string]$c, [int]$n) {
    if ($n -le 0) { return "" }
    return ($c * $n)
}
function Write-Hr([int]$W) {
    $c = if (Test-Ascii) { "-" } else { "─" }
    Write-Host (Repeat-Char $c ([Math]::Max(20, $W)))
}
function Get-DisplayWidth([string]$s) {
    if (-not $s) { return 0 }
    $w = 0
    foreach ($ch in $s.ToCharArray()) {
        $c = [int]$ch
        if ($c -eq 0x2026 -or $c -eq 0x2500 -or $c -eq 0x2713 -or $c -eq 0x2717 -or $c -eq 0x00B7) {
            $w += 1
        } elseif ($c -lt 0x1100) {
            $w += 1
        } else {
            $w += 2
        }
    }
    return $w
}
function Pad-Display([string]$s, [int]$target) {
    $pad = $target - (Get-DisplayWidth $s)
    if ($pad -lt 1) { return $s }
    return $s + (" " * $pad)
}
function Truncate-Middle([string]$s, [int]$max) {
    if ((Get-DisplayWidth $s) -le $max) { return $s }
    if ($max -lt 3) { return $s }
    $ell = [string][char]0x2026
    $chars = $s.ToCharArray()
    $n = $chars.Count
    $left = ""; $right = ""; $lw = 0; $rw = 0
    $i = 0; $j = $n - 1
    while ($i -le $j) {
        $cw = Get-DisplayWidth ([string]$chars[$i])
        if (($lw + $rw + 1 + $cw) -le $max) { $left += [string]$chars[$i]; $lw += $cw; $i++ } else { break }
        if ($i -gt $j) { break }
        $cw = Get-DisplayWidth ([string]$chars[$j])
        if (($lw + $rw + 1 + $cw) -le $max) { $right = [string]$chars[$j] + $right; $rw += $cw; $j-- } else { break }
    }
    return ($left + $ell + $right)
}
function Write-Title([string]$Title, [string]$Right = "") {
    $w = Get-Width
    $sep = if (Test-Ascii) { "-" } else { "─" }
    $hw = Get-DisplayWidth (" " + $Title + " ")
    $rw = 0
    if ($Right) { $rw = Get-DisplayWidth (" " + $Right) }
    $fill = $w - $hw - $rw
    if ($fill -lt 2) { $fill = 2 }
    Write-Piece (" " + $Title + " ") "White"
    Write-Piece (Repeat-Char $sep $fill) "DarkGray"
    if ($Right) { Write-Piece (" " + $Right) "DarkGray" }
    Write-Host ""
}
function Write-KeyLine([string[]]$Items) {
    $w = Get-Width
    $line = ""
    foreach ($it in $Items) {
        if (-not $line) { $line = "  " + $it }
        else {
            $cand = $line + "  " + $it
            if ((Get-DisplayWidth $cand) -le $w) { $line = $cand }
            else { Write-Host $line; $line = "  " + $it }
        }
    }
    if ($line) { Write-Host $line }
}
function Write-Prompt([string]$Range) {
    Write-Piece ("请选择 [" + $Range + "]: ") "White"
}
function Read-MenuKey {
    if (-not (Test-Tty)) {
        $v = $null
        try { $v = Read-Host } catch { return "0" }
        if ($null -eq $v) { return "0" }
        $v = ([string]$v).Trim()
        if ($v -eq "") { return "enter" }
        if ($v -match '^[A-Za-z]$') { return $v.ToLower() }
        return $v
    }
    try {
        $k = [Console]::ReadKey($true)
        Write-Host ""
        if ($k.Key -eq [ConsoleKey]::Enter) { return "enter" }
        if ($k.Key -eq [ConsoleKey]::Escape) { return "esc" }
        $c = [string]$k.KeyChar
        if ($c -match '^[A-Za-z]$') { return $c.ToLower() }
        return $c
    } catch {
        $v = $null
        try { $v = Read-Host } catch { return "0" }
        if ($null -eq $v) { return "0" }
        if (-not $v) { return "enter" }
        $v = ([string]$v).Trim()
        if ($v -match '^[A-Za-z]$') { return $v.ToLower() }
        return $v
    }
}
function Read-PlainPassword([string]$Prompt) {
    if (Test-Tty) {
        $sec = $null
        try { $sec = Read-Host $Prompt -AsSecureString } catch { return "" }
        if ($null -eq $sec -or $sec.Length -eq 0) { return "" }
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try { return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    }
    $v = $null
    try { $v = Read-Host $Prompt } catch { return "" }
    if ($null -eq $v) { return "" }
    return [string]$v
}

# ============================================================
#  设置
# ============================================================
function Set-SettingsDefaults {
    $script:SettingDefaultPort = 22
    $script:SettingDefaultUser = "root"
    $script:SettingConnectTimeout = 10
    $script:SettingServerAliveInterval = 30
    $script:SettingServerAliveCountMax = 3
    $script:SettingHostKeyPolicy = "accept-new"
    $script:SettingColor = "auto"
    $script:SettingAscii = "auto"
}
function Load-Settings {
    Set-SettingsDefaults
    foreach ($line in (Read-DataLines $script:SettingsFile)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line.TrimStart().StartsWith("#")) { continue }
        $eq = $line.IndexOf("=")
        if ($eq -lt 0) { continue }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim()
        if ($k -eq "default_port") {
            if ($v -match '^\d+$' -and [int]$v -ge 1 -and [int]$v -le 65535) { $script:SettingDefaultPort = [int]$v }
        } elseif ($k -eq "default_user") {
            if ($v) { $script:SettingDefaultUser = $v }
        } elseif ($k -eq "connect_timeout") {
            if ($v -match '^\d+$') { $script:SettingConnectTimeout = [int]$v }
        } elseif ($k -eq "server_alive_interval") {
            if ($v -match '^\d+$') { $script:SettingServerAliveInterval = [int]$v }
        } elseif ($k -eq "server_alive_count_max") {
            if ($v -match '^\d+$') { $script:SettingServerAliveCountMax = [int]$v }
        } elseif ($k -eq "hostkey_policy") {
            if ($v -eq "accept-new" -or $v -eq "ask" -or $v -eq "strict") { $script:SettingHostKeyPolicy = $v }
        } elseif ($k -eq "color") {
            if ($v -eq "auto" -or $v -eq "on" -or $v -eq "off") { $script:SettingColor = $v }
        } elseif ($k -eq "ascii") {
            if ($v -eq "auto" -or $v -eq "on" -or $v -eq "off") { $script:SettingAscii = $v }
        }
    }
}
function Save-Settings {
    Ensure-SshDir
    $lines = @(
        "# ssht settings v1",
        ("default_port=" + $script:SettingDefaultPort),
        ("default_user=" + $script:SettingDefaultUser),
        ("connect_timeout=" + $script:SettingConnectTimeout),
        ("server_alive_interval=" + $script:SettingServerAliveInterval),
        ("server_alive_count_max=" + $script:SettingServerAliveCountMax),
        ("hostkey_policy=" + $script:SettingHostKeyPolicy),
        ("color=" + $script:SettingColor),
        ("ascii=" + $script:SettingAscii)
    )
    try { Write-Utf8NoBom $script:SettingsFile $lines; return $true } catch { return $false }
}
function Get-HostKeySshValue {
    switch ($script:SettingHostKeyPolicy) {
        "strict" { return "yes" }
        "ask" { return "ask" }
        default { return "accept-new" }
    }
}
function Get-SshOptions {
    $o = @("-o", ("StrictHostKeyChecking=" + (Get-HostKeySshValue)))
    if ([int]$script:SettingConnectTimeout -gt 0) { $o += @("-o", ("ConnectTimeout=" + $script:SettingConnectTimeout)) }
    if ([int]$script:SettingServerAliveInterval -gt 0) { $o += @("-o", ("ServerAliveInterval=" + $script:SettingServerAliveInterval)) }
    if ([int]$script:SettingServerAliveCountMax -gt 0) { $o += @("-o", ("ServerAliveCountMax=" + $script:SettingServerAliveCountMax)) }
    return $o
}
function Set-Colors {
    $use = $true
    if ($env:NO_COLOR) { $use = $false }
    if ($script:SettingColor -eq "off") { $use = $false }
    if ($script:SettingColor -eq "auto") {
        try { if ([Console]::IsOutputRedirected) { $use = $false } } catch {}
    }
    $script:UseColor = $use
}
function Test-Ascii {
    if ($script:SettingAscii -eq "on") { return $true }
    if ($script:SettingAscii -eq "off") { return $false }
    if ($env:SSHT_ASCII) { return $true }
    if ($env:TERM -eq "dumb") { return $true }
    return $false
}
function Test-VersionGe([string]$a, [string]$b) {
    $pa = $a.Split(".")
    $pb = $b.Split(".")
    $n = [Math]::Max($pa.Count, $pb.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = 0; $y = 0
        if ($i -lt $pa.Count -and $pa[$i] -match '^\d+$') { $x = [int]$pa[$i] }
        if ($i -lt $pb.Count -and $pb[$i] -match '^\d+$') { $y = [int]$pb[$i] }
        if ($x -gt $y) { return $true }
        if ($x -lt $y) { return $false }
    }
    return $true
}

# ============================================================
#  基础数据 / 目录
# ============================================================
function Ensure-SshDir {
    if (-not (Test-Path -LiteralPath $script:SshDir)) {
        try { New-Item -ItemType Directory -Path $script:SshDir -Force | Out-Null } catch {}
    }
}
function Write-Log([string]$m) {
    try {
        Ensure-SshDir
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $line = ("{0}`t{1}" -f $ts, $m)
        [IO.File]::AppendAllText($script:LogFile, $line + [string][char]10, (New-Object Text.UTF8Encoding($false)))
    } catch {}
}
function Ensure-Data {
    Ensure-SshDir
    $oldHosts = Join-Path $script:SshDir "sshlist_hosts"
    $oldPass  = Join-Path $script:SshDir "sshlist_pass"
    if (-not (Test-Path $script:HostsDb) -and (Test-Path $oldHosts)) {
        try { Copy-Item -LiteralPath $oldHosts -Destination $script:HostsDb -Force; Info "已迁移旧主机库 sshlist_hosts -> ssht_hosts" } catch {}
    }
    if (-not (Test-Path $script:PassDb) -and (Test-Path $oldPass)) {
        try { Copy-Item -LiteralPath $oldPass -Destination $script:PassDb -Force; Info "已迁移旧密码库 sshlist_pass -> ssht_pass" } catch {}
    }
}

# ============================================================
#  依赖 / 可执行文件
# ============================================================
function Find-Exe([string]$name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    if ($script:IsWin) {
        $p = Join-Path $env:WINDIR ("System32\OpenSSH\{0}.exe" -f $name)
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}
function Find-Ssh { return (Find-Exe "ssh") }

function Find-Plink {
    $c = Get-Command plink -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $cands = New-Object System.Collections.Generic.List[string]
    $cands.Add((Join-Path $script:UserHome "bin\plink.exe"))
    if ($env:LOCALAPPDATA) { $cands.Add((Join-Path $env:LOCALAPPDATA "ssht\plink.exe")) }
    foreach ($p in $cands) { if ($p -and (Test-Path -LiteralPath $p)) { return $p } }
    return $null
}
# 自动下载安装 plink.exe（PuTTY 官方），返回路径；失败返回 $null
function Install-Plink {
    $existing = Find-Plink
    if ($existing) { return $existing }
    if (-not $script:IsWin) { return $null }
    $arch = "$env:PROCESSOR_ARCHITECTURE"
    $url = if ($arch -eq "x86") { $script:PlinkUrl32 } else { $script:PlinkUrl64 }
    $dir = Join-Path $script:UserHome "bin"
    try { if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null } } catch { return $null }
    $dest = Join-Path $dir "plink.exe"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
        if ((Get-Item -LiteralPath $dest).Length -gt 100000) {
            if (-not (($env:Path.Split(";")) -contains $dir)) { $env:Path = $env:Path + ";" + $dir }
            # 记录「这份 plink 是脚本装的」，供卸载时精确清理
            try { Ensure-SshDir; [IO.File]::WriteAllText((Join-Path $script:SshDir "ssht_plink_owner"), $dest, (New-Object Text.UTF8Encoding($false))) } catch {}
            return $dest
        }
    } catch {}
    return $null
}

function Get-MissingDeps {
    $miss = @()
    if (-not (Find-Exe "ssh")) { $miss += "ssh" }
    if (-not (Find-Exe "ssh-keygen")) { $miss += "ssh-keygen" }
    return ,$miss
}
function Install-Deps([string]$auto = "") {
    $miss = Get-MissingDeps
    if ($miss.Count -eq 0) { Ok "依赖齐全（ssh / ssh-keygen）。"; return 0 }
    Info ("缺少: " + ($miss -join ", "))
    if ($script:IsWin) {
        Info "Windows 可通过系统可选功能安装 OpenSSH 客户端。"
        if ($auto -ne "--yes" -and $auto -ne "-y") {
            if (-not (Confirm-Action "现在尝试安装 OpenSSH 客户端？（需要管理员权限）")) { Info "已跳过。"; return 1 }
        }
        try {
            Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0 | Out-Null
            Ok "OpenSSH 客户端安装完成。"
            Write-Log "install OpenSSH.Client"
        } catch {
            Err "安装失败。请以管理员身份运行 PowerShell，或到 设置→应用→可选功能 安装 OpenSSH 客户端。"
            return 1
        }
    } else {
        Info "非 Windows 环境，请用系统包管理器安装 openssh（如 apt install openssh-client）。"
    }
    return 0
}
function Show-DepsMenu {
    Clear-Host
    Write-Title "依赖检查 / 安装"
    $miss = Get-MissingDeps
    if ($miss.Count -eq 0) {
        Ok "ssh / ssh-keygen 已就绪。"
    } else {
        Info ("缺少: " + ($miss -join ", "))
        Install-Deps | Out-Null
    }
    $plink = Find-Plink
    if ($plink) {
        Ok ("已检测到 PuTTY plink（密码自动填充可用）: " + $plink)
    } else {
        Info "未检测到 plink（Windows 下保存密码自动登录需要它）。"
        if ($script:IsWin) {
            if (Confirm-Action "现在自动下载安装 plink.exe（约 1MB，来自 PuTTY 官方）？") {
                $p = Install-Plink
                if ($p) { Ok ("已安装: " + $p) }
                else { Warn "自动安装失败；也可手动执行：winget install PuTTY.PuTTY" }
            }
        }
    }
    Pause-UntilEnter
}

# ============================================================
#  主机库
# ============================================================
function Get-SavedHosts {
    $list = @()
    foreach ($line in (Read-DataLines $script:HostsDb)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line.StartsWith("#")) { continue }
        $p = $line.Split("|")
        if ($p.Count -lt 2) { continue }
        if ([string]::IsNullOrEmpty($p[0])) { continue }
        $port = if ($p.Count -ge 3 -and $p[2]) { $p[2] } else { "22" }
        $user = if ($p.Count -ge 4) { $p[3] } else { "" }
        $list += [pscustomobject]@{ Name = $p[0]; Host = $p[1]; Port = $port; User = $user }
    }
    return ,$list
}
function Save-SavedHosts($list) {
    Ensure-SshDir
    $lines = @()
    foreach ($h in @($list)) { $lines += ("{0}|{1}|{2}|{3}" -f $h.Name, $h.Host, $h.Port, $h.User) }
    Write-Utf8NoBom $script:HostsDb $lines
}
function Get-SavedIndexByName([string]$name) {
    $list = Get-SavedHosts
    for ($i = 0; $i -lt $list.Count; $i++) { if ($list[$i].Name -eq $name) { return $i } }
    return -1
}
function Test-EndpointUsedByOther($list, [int]$SkipIndex, [string]$h, [string]$p, [string]$u) {
    $arr = @($list)
    for ($i = 0; $i -lt $arr.Count; $i++) {
        if ($i -eq $SkipIndex) { continue }
        $x = $arr[$i]
        if ($x.Host -eq $h -and $x.Port -eq $p -and $x.User -eq $u) { return $true }
    }
    return $false
}
function Save-HostEntry([string]$name, [string]$hostName, [string]$port, [string]$user) {
    $list = Get-SavedHosts
    $idx = -1
    for ($i = 0; $i -lt $list.Count; $i++) { if ($list[$i].Name -eq $name) { $idx = $i; break } }
    if ($idx -ge 0) {
        $list[$idx].Name = $name
        $list[$idx].Host = $hostName
        $list[$idx].Port = $port
        $list[$idx].User = $user
    } else {
        $list += [pscustomobject]@{ Name = $name; Host = $hostName; Port = $port; User = $user }
    }
    Save-SavedHosts $list
}
function Get-SavedNameForEndpoint([string]$h, [string]$p, [string]$u) {
    foreach ($s in (Get-SavedHosts)) {
        if ($s.Host -eq $h -and $s.Port -eq $p -and $s.User -eq $u) { return $s.Name }
    }
    return ""
}
function Resolve-HostName([string]$token, [bool]$exactOnly = $false) {
    if ($token -like "|1|*") { return "" }
    $hHost = $token; $hPort = "22"
    if ($token -match '^\[(.+)\]:(\d+)$') { $hHost = $matches[1]; $hPort = $matches[2] }
    $list = Get-SavedHosts
    foreach ($h in $list) { if ($h.Host -eq $hHost -and $h.Port -eq $hPort) { return $h.Name } }
    if ($exactOnly) { return "" }
    $byHost = @($list | Where-Object { $_.Host -eq $hHost })
    if ($byHost.Count -eq 1) { return $byHost[0].Name }
    return ""
}

# ============================================================
#  密码库
# ============================================================
function ConvertTo-B64([string]$s) { return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
function ConvertFrom-B64([string]$s) { try { return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s)) } catch { return "" } }
function Get-StoredPassword([string]$hostName, [string]$port, [string]$user) {
    foreach ($line in (Read-DataLines $script:PassDb)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $p = $line.Split("|")
        if ($p.Count -lt 4) { continue }
        if ($p[0] -eq $hostName -and $p[1] -eq $port -and $p[2] -eq $user) { return (ConvertFrom-B64 $p[3]) }
    }
    return $null
}
function Save-StoredPassword([string]$hostName, [string]$port, [string]$user, [string]$pw) {
    Ensure-SshDir
    $lines = @()
    foreach ($line in (Read-DataLines $script:PassDb)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $p = $line.Split("|")
        if ($p.Count -lt 4) { continue }
        if ($p[0] -eq $hostName -and $p[1] -eq $port -and $p[2] -eq $user) { continue }
        $lines += $line
    }
    if ($pw) { $lines += ("{0}|{1}|{2}|{3}" -f $hostName, $port, $user, (ConvertTo-B64 $pw)) }
    Write-Utf8NoBom $script:PassDb $lines
}
function Clear-StoredPassword([string]$hostName, [string]$port, [string]$user) {
    Save-StoredPassword $hostName $port $user ""
}
function Has-StoredPassword([string]$hostName, [string]$port, [string]$user) {
    return [bool](Get-StoredPassword $hostName $port $user)
}

# ============================================================
#  最近使用
# ============================================================
function Get-Recent {
    $list = @()
    foreach ($line in (Read-DataLines $script:RecentFile)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line.StartsWith("#")) { continue }
        $p = $line.Split("|")
        if ($p.Count -lt 4) { continue }
        $list += [pscustomobject]@{ Epoch = $p[0]; Host = $p[1]; Port = $p[2]; User = $p[3] }
    }
    return ,$list
}
function Get-RecentEpochFor([string]$h, [string]$p, [string]$u) {
    foreach ($r in (Get-Recent)) {
        if ($r.Host -eq $h -and $r.Port -eq $p -and $r.User -eq $u) { return [long]$r.Epoch }
    }
    return [long]0
}
function Record-Recent([string]$h, [string]$p, [string]$u) {
    $now = "0"
    try { $now = [string]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) }
    catch { try { $now = [string][long]([double]::Parse((Get-Date -UFormat %s))) } catch { $now = "0" } }
    $lines = @()
    $lines += ("{0}|{1}|{2}|{3}" -f $now, $h, $p, $u)
    $c = 0
    foreach ($r in (Get-Recent)) {
        if ($r.Host -eq $h -and $r.Port -eq $p -and $r.User -eq $u) { continue }
        if ($c -ge 19) { break }
        $lines += ("{0}|{1}|{2}|{3}" -f $r.Epoch, $r.Host, $r.Port, $r.User)
        $c++
    }
    try { Write-Utf8NoBom $script:RecentFile $lines } catch {}
}
function Remove-RecentEndpoint([string]$h, [string]$p, [string]$u) {
    if (-not (Test-Path -LiteralPath $script:RecentFile)) { return }
    $lines = @()
    foreach ($r in (Get-Recent)) {
        if ($r.Host -eq $h -and $r.Port -eq $p -and $r.User -eq $u) { continue }
        $lines += ("{0}|{1}|{2}|{3}" -f $r.Epoch, $r.Host, $r.Port, $r.User)
    }
    try { Write-Utf8NoBom $script:RecentFile $lines } catch {}
}

# ============================================================
#  校验 / 解析
# ============================================================
function Validate-Name([string]$n) {
    if (-not $n) { Err "名称不能为空"; return $false }
    if ($n.Contains("|") -or $n.Contains("`n") -or $n.Contains("`r")) { Err "名称不能包含 | 或换行"; return $false }
    return $true
}
function Validate-Port([string]$p) {
    if ($p -match '^\d+$' -and [int]$p -ge 1 -and [int]$p -le 65535) { return $true }
    Err ("端口无效：{0}（应为 1-65535）" -f $p)
    return $false
}
function Validate-Host([string]$h) {
    if (-not $h) { Err "主机不能为空"; return $false }
    if ($h.Contains("|") -or $h.Contains("`n")) { Err "主机不能包含 | 或换行"; return $false }
    return $true
}
function Validate-User([string]$u) {
    if (-not $u -or -not $u.Contains("|")) { return $true }
    Err "用户名不能包含 |"
    return $false
}
# 支持：ssh -p 2222 root@1.2.3.4 / root@1.2.3.4:2222 / ssh://root@1.2.3.4:2222
function Parse-SshCommand([string]$inputText) {
    $result = [pscustomobject]@{ Host = ""; Port = ""; User = "" }
    if ($null -eq $inputText) { return $null }
    $inputText = $inputText.Trim()
    if (-not $inputText) { return $null }
    $hostpart = ""
    $user = ""
    $port = ""
    $toks = @($inputText -split '\s+' | Where-Object { $_ -ne "" })
    if ($toks.Count -gt 0 -and $toks[0] -eq "ssh") {
        $i = 1
        while ($i -lt $toks.Count) {
            $tok = $toks[$i]
            if ($tok -eq "-p") { if ($i + 1 -lt $toks.Count) { $port = $toks[$i + 1] }; $i += 2 }
            elseif ($tok -eq "-l") { if ($i + 1 -lt $toks.Count) { $user = $toks[$i + 1] }; $i += 2 }
            elseif ($tok -match '^-(o|i|F|J|L|R|D|W|b|c|E|m|O|Q|S)$') { $i += 2 }
            elseif ($tok.StartsWith("-")) { $i++ }
            else { if (-not $hostpart) { $hostpart = $tok }; $i++ }
        }
        if (-not $hostpart -and $toks.Count -gt 0) { $hostpart = $toks[$toks.Count - 1] }
    } else {
        $hostpart = $inputText
    }
    if (-not $hostpart) { return $null }
    if ($hostpart.StartsWith("ssh://")) {
        $hostpart = $hostpart.Substring(6)
        if ($hostpart.Contains("@")) { $user = $hostpart.Substring(0, $hostpart.IndexOf("@")); $hostpart = $hostpart.Substring($hostpart.IndexOf("@") + 1) }
        if ($hostpart.Contains(":")) { $idx = $hostpart.LastIndexOf(":"); $port = $hostpart.Substring($idx + 1); $hostpart = $hostpart.Substring(0, $idx) }
    } else {
        if ($hostpart.Contains("@")) { $user = $hostpart.Substring(0, $hostpart.IndexOf("@")); $hostpart = $hostpart.Substring($hostpart.IndexOf("@") + 1) }
        $colons = ([regex]::Matches($hostpart, ":")).Count
        if ($colons -eq 1) { $idx = $hostpart.LastIndexOf(":"); $port = $hostpart.Substring($idx + 1); $hostpart = $hostpart.Substring(0, $idx) }
    }
    if ($hostpart.StartsWith("[")) { $hostpart = $hostpart.Substring(1) }
    if ($hostpart.EndsWith("]")) { $hostpart = $hostpart.Substring(0, $hostpart.Length - 1) }
    if (-not $hostpart) { return $null }
    $result.Host = $hostpart
    $result.Port = $port
    $result.User = $user
    return $result
}

# ============================================================
#  排版 / 列表
# ============================================================
function Format-Target([string]$user, [string]$hostName, [string]$port) {
    $h = $hostName
    if ($h -and $h.Contains(":") -and -not ($h.StartsWith("[") -and $h.EndsWith("]"))) { $h = "[" + $h + "]" }
    if ($user) { return ("{0}@{1}:{2}" -f $user, $h, $port) }
    return ("{0}:{1}" -f $h, $port)
}
function Format-SshTarget([string]$user, [string]$hostName) {
    $h = $hostName
    if ($h -and $h.Contains(":") -and -not ($h.StartsWith("[") -and $h.EndsWith("]"))) { $h = "[" + $h + "]" }
    if ($user) { return ("{0}@{1}" -f $user, $h) }
    return $h
}
function Get-SortLabel([string]$s) {
    switch ($s) {
        "name" { return "名称" }
        "recent" { return "最近" }
        default { return "原始" }
    }
}
function Get-NextSort([string]$s) {
    switch ($s) {
        "recent" { return "name" }
        "name" { return "original" }
        default { return "recent" }
    }
}
function Get-SavedView([string]$Filter, [string]$Sort) {
    $hosts = Get-SavedHosts
    $recent = Get-Recent
    $rows = @()
    $i = 0
    foreach ($h in $hosts) {
        $match = $true
        if ($Filter) {
            $lf = $Filter.ToLower()
            $nameL = ([string]$h.Name).ToLower()
            $hostL = ([string]$h.Host).ToLower()
            $userL = ([string]$h.User).ToLower()
            if (-not ($nameL.Contains($lf) -or $hostL.Contains($lf) -or $userL.Contains($lf))) { $match = $false }
        }
        if ($match) {
            $rank = [long]0
            if ($Sort -eq "recent") {
                foreach ($r in $recent) {
                    if ($r.Host -eq $h.Host -and $r.Port -eq $h.Port -and $r.User -eq $h.User) { $rank = [long]$r.Epoch; break }
                }
            }
            $rows += [pscustomobject]@{
                Index = $i
                Name = $h.Name
                Host = $h.Host
                Port = $h.Port
                User = $h.User
                Rank = $rank
                HasPassword = (Has-StoredPassword $h.Host $h.Port $h.User)
            }
        }
        $i++
    }
    if ($rows.Count -eq 0) { return @() }
    if ($Sort -eq "recent") {
        $rows = @($rows | Sort-Object @{Expression = { [long]$_.Rank }; Descending = $true }, @{Expression = { ([string]$_.Name).ToLower() }})
    } elseif ($Sort -eq "name") {
        $rows = @($rows | Sort-Object @{Expression = { ([string]$_.Name).ToLower() }})
    } else {
        $rows = @($rows | Sort-Object Index)
    }
    return ,$rows
}
function Render-SavedTable($view) {
    $w = Get-Width
    $n = @($view).Count
    $idxW = ([string]$n).Length
    if ($idxW -lt 2) { $idxW = 2 }
    $nameW = 4
    $addrW = 10
    foreach ($h in $view) {
        $nm = if ($h.Name) { $h.Name } else { "未命名" }
        $nw = Get-DisplayWidth $nm
        if ($nw -gt $nameW) { $nameW = $nw }
        $tw = Get-DisplayWidth (Format-Target $h.User $h.Host $h.Port)
        if ($tw -gt $addrW) { $addrW = $tw }
    }
    if ($nameW -gt 18) { $nameW = 18 }
    if ($addrW -gt 30) { $addrW = 30 }
    $wide = $true
    if ($w -lt 60) { $wide = $false }
    if ((2 + $idxW + 2 + $nameW + 2 + $addrW + 2 + 6) -gt $w) { $wide = $false }
    for ($i = 0; $i -lt $n; $i++) {
        $h = $view[$i]
        $target = Format-Target $h.User $h.Host $h.Port
        $nm = if ($h.Name) { $h.Name } else { "未命名" }
        $idxDisp = ([string]($i + 1)).PadLeft($idxW)
        if ($wide) {
            $nameDisp = Truncate-Middle $nm $nameW
            $addrDisp = Truncate-Middle $target $addrW
            Write-Piece ("  " + $idxDisp + "  ") "Cyan"
            Write-Piece (Pad-Display $nameDisp $nameW) "White"
            Write-Piece "  " ""
            Write-Piece (Pad-Display $addrDisp $addrW) "DarkGray"
            if ($h.HasPassword) { Write-Piece "  [密码]" "Yellow" }
            Write-Host ""
        } else {
            Write-Piece ("  " + $idxDisp + "  ") "Cyan"
            Write-Piece $nm "White"
            Write-Host ""
            Write-Piece ("      " + $target) "DarkGray"
            if ($h.HasPassword) { Write-Piece "  [密码]" "Yellow" }
            Write-Host ""
        }
    }
}
function Render-RecentRow([int]$idx, [string]$name, [string]$hostName, [string]$port, [string]$user, [bool]$hasPw) {
    $target = Format-Target $user $hostName $port
    $nm = if ($name) { $name } else { "未命名" }
    Write-Piece ("  " + ([string]$idx).PadLeft(2) + "  ") "Cyan"
    Write-Piece $nm "White"
    Write-Host ""
    Write-Piece ("      " + $target) "DarkGray"
    if ($hasPw) { Write-Piece "  [密码]" "Yellow" }
    Write-Host ""
}

# ============================================================
#  known_hosts 解析
# ============================================================
function Get-KnownHostEntries {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $script:KnownHosts)) { return $out }
    foreach ($line in Get-Content -LiteralPath $script:KnownHosts) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -match '^\s*#') { continue }
        $parts = $line -split '\s+'
        $hf = 0
        if ($parts[0].StartsWith("@")) { $hf = 1 }
        if ($parts.Count -le $hf) { continue }
        $kt = ""
        if ($parts.Count -gt ($hf + 1)) { $kt = $parts[$hf + 1] }
        foreach ($h in ($parts[$hf] -split ",")) {
            if ($h) { $out.Add([pscustomobject]@{ Host = $h; KeyType = $kt }) }
        }
    }
    return $out
}
function Build-HostArrays([string]$filter = "") {
    $order = New-Object System.Collections.Generic.List[string]
    $counts = @{}
    $types = @{}
    foreach ($e in (Get-KnownHostEntries)) {
        $h = $e.Host
        if ($filter -and ($h.ToLower() -notlike ("*" + $filter.ToLower() + "*"))) { continue }
        if (-not $counts.ContainsKey($h)) {
            $counts[$h] = 0
            $types[$h] = New-Object System.Collections.Generic.List[string]
            $order.Add($h)
        }
        $counts[$h] = $counts[$h] + 1
        if (-not $types[$h].Contains($e.KeyType)) { $types[$h].Add($e.KeyType) }
    }
    return [pscustomobject]@{ Order = $order; Counts = $counts; Types = $types }
}
function Format-HostDisplay([string]$token) {
    if ($token -like "|1|*") { return ("[哈希] " + $token.Substring(0, [Math]::Min(22, $token.Length)) + "… （无法还原IP）") }
    return $token
}
function Test-HostTokenMatch([string]$token, [string]$target) {
    if ($token -eq $target) { return $true }
    if ($token -match '^\[(.+)\]:\d+$') { return ($matches[1] -eq $target) }
    return $false
}
function Get-HostTokenCount([string]$target, [bool]$withPortForms = $false) {
    $n = 0
    foreach ($e in (Get-KnownHostEntries)) {
        if ($e.Host -eq $target) { $n++ }
        elseif ($withPortForms -and (Test-HostTokenMatch $e.Host $target)) { $n++ }
    }
    return $n
}
function Remove-KnownHostToken([string]$target, [bool]$withPortForms = $false) {
    if (-not (Test-Path -LiteralPath $script:KnownHosts)) { return $false }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in Get-Content -LiteralPath $script:KnownHosts) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line -match '^\s*#') { $out.Add($line); continue }
        $parts = $line -split '\s+'
        $hf = 0
        if ($parts[0].StartsWith("@")) { $hf = 1 }
        if ($parts.Count -le $hf) { $out.Add($line); continue }
        $kept = @()
        foreach ($h in ($parts[$hf] -split ",")) {
            $drop = $false
            if ($h -eq $target) { $drop = $true }
            elseif ($withPortForms -and (Test-HostTokenMatch $h $target)) { $drop = $true }
            if (-not $drop) { $kept += $h }
        }
        if ($kept.Count -eq 0) { continue }
        $parts[$hf] = ($kept -join ",")
        $out.Add(($parts -join " "))
    }
    [IO.File]::WriteAllLines($script:KnownHosts, $out.ToArray(), (New-Object Text.ASCIIEncoding))
    return $true
}
function Backup-KnownHosts {
    if (-not (Test-Path -LiteralPath $script:KnownHosts)) { return }
    $ts = (Get-Date).ToString("yyyyMMddHHmmss")
    try { Copy-Item -LiteralPath $script:KnownHosts -Destination ($script:KnownHosts + ".ssht." + $ts + ".bak") -Force } catch {}
}

# ============================================================
#  PuTTY / plink 主机密钥缓存
# ============================================================
function Get-PuTTYHostKeyEntries {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $script:IsWin) { return $out }
    if (-not (Test-Path -LiteralPath $script:PuTTYHostKeysPath)) { return $out }
    try {
        $props = Get-ItemProperty -LiteralPath $script:PuTTYHostKeysPath -ErrorAction Stop
        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -eq "PSPath" -or $prop.Name -eq "PSParentPath" -or
                $prop.Name -eq "PSChildName" -or $prop.Name -eq "PSDrive" -or
                $prop.Name -eq "PSProvider") { continue }
            $match = [regex]::Match($prop.Name, '^(.+?)@(?:(\d+):)?(.+)$')
            if (-not $match.Success) { continue }
            $keyType = $match.Groups[1].Value
            if ($keyType -notmatch '^(ssh-|ecdsa-)') { continue }
            $port = if ($match.Groups[2].Success) { $match.Groups[2].Value } else { "22" }
            $hostName = $match.Groups[3].Value
            $out.Add([pscustomobject]@{
                RegistryName = $prop.Name
                KeyType      = $keyType
                Host         = $hostName
                Port         = $port
            })
        }
    } catch { }
    return $out
}
function Get-PuTTYHostKeys {
    $out = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $script:PuTTYHostKeysPath)) { return $out }
    try {
        $props = Get-ItemProperty -LiteralPath $script:PuTTYHostKeysPath -ErrorAction Stop
        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -eq "PSPath" -or $prop.Name -eq "PSParentPath" -or
                $prop.Name -eq "PSChildName" -or $prop.Name -eq "PSDrive" -or
                $prop.Name -eq "PSProvider") { continue }
            $out.Add($prop.Name)
        }
    } catch { }
    return $out
}
function Find-PuTTYHostKeyNames([string]$hostName, [string]$port) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($e in (Get-PuTTYHostKeyEntries)) {
        if ($e.Host -eq $hostName -and $e.Port -eq $port) { $out.Add($e.RegistryName) }
    }
    return $out
}
function Get-CleanCacheRows([string]$filter = "") {
    $arr = Build-HostArrays $filter
    $puttyEntries = @(Get-PuTTYHostKeyEntries)
    $puttyGroups = @{}
    foreach ($e in $puttyEntries) {
        $key = $e.Host + "|" + $e.Port
        if (-not $puttyGroups.ContainsKey($key)) {
            $puttyGroups[$key] = New-Object System.Collections.Generic.List[object]
        }
        $puttyGroups[$key].Add($e)
    }
    $usedPutty = @{}
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($token in $arr.Order) {
        $canonical = $null
        if ($token -match '^\[(.+)\]:(\d+)$') {
            $canonical = $matches[1] + "|" + $matches[2]
        } elseif ($token -notlike '|1|*') {
            $canonical = $token + "|22"
        }
        $puttyKey = $null
        $puttyCount = 0
        $puttyTypes = @()
        if ($canonical -and $puttyGroups.ContainsKey($canonical)) {
            $puttyKey = $canonical
            $puttyCount = $puttyGroups[$canonical].Count
            $puttyTypes = @($puttyGroups[$canonical] | ForEach-Object { $_.KeyType } | Select-Object -Unique)
            $usedPutty[$canonical] = $true
        }
        $knownTypes = @($arr.Types[$token])
        $types = @($knownTypes + $puttyTypes | Select-Object -Unique)
        $source = if ($puttyKey) { "OpenSSH + PuTTY" } else { "OpenSSH" }
        $rows.Add([pscustomobject]@{
            Token = $token
            PuttyKey = $puttyKey
            Display = (Format-HostDisplay $token)
            Alias = (Resolve-HostName $token $true)
            KnownCount = $arr.Counts[$token]
            PuttyCount = $puttyCount
            Types = ($types -join ", ")
            Source = $source
        })
    }
    foreach ($key in $puttyGroups.Keys) {
        if ($usedPutty.ContainsKey($key)) { continue }
        $parts = $key.Split("|")
        $entryHost = $parts[0]
        $entryPort = $parts[1]
        if ($filter) {
            $lf = $filter.ToLower()
            $matchesFilter = $entryHost.ToLower().Contains($lf) -or $entryPort.Contains($filter) -or
                (@($puttyGroups[$key] | Where-Object { $_.KeyType.ToLower().Contains($lf) }).Count -gt 0)
            if (-not $matchesFilter) { continue }
        }
        $display = if ($entryPort -eq "22") { $entryHost } else { "[${entryHost}]:${entryPort}" }
        $entries = $puttyGroups[$key]
        $types = @($entries | ForEach-Object { $_.KeyType } | Select-Object -Unique)
        $rows.Add([pscustomobject]@{
            Token = $null
            PuttyKey = $key
            Display = $display
            Alias = (Resolve-HostName $display $true)
            KnownCount = 0
            PuttyCount = $entries.Count
            Types = ($types -join ", ")
            Source = "PuTTY"
        })
    }
    return $rows
}
function Remove-CleanCacheRow($row) {
    $ok = $true
    if ($row.Token) {
        if (-not (Remove-KnownHostToken $row.Token)) { $ok = $false }
    }
    if ($row.PuttyKey) {
        $parts = $row.PuttyKey.Split("|")
        foreach ($keyName in (Find-PuTTYHostKeyNames $parts[0] $parts[1])) {
            try { Remove-ItemProperty -LiteralPath $script:PuTTYHostKeysPath -Name $keyName -ErrorAction Stop }
            catch { $ok = $false }
        }
    }
    return $ok
}
function Get-NewHostKey([string]$hostName, [string]$port) {
    $sc = Find-Exe "ssh-keyscan"
    if ($sc) {
        try {
            $lines = @(& $sc -T 5 -p $port $hostName 2>$null)
            $best = $lines | Where-Object { $_ -match '\s(ssh-ed25519|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|ssh-rsa)\s' } |
                Sort-Object { if ($_ -match '\sssh-ed25519\s') { 0 } elseif ($_ -match '\secdsa-sha2-nistp256\s') { 1 } elseif ($_ -match '\secdsa-sha2-nistp384\s') { 2 } elseif ($_ -match '\secdsa-sha2-nistp521\s') { 3 } else { 4 } } |
                Select-Object -First 1
            if ($best -and $best -match '^(\S+)\s+(\S+)\s+(\S+)') {
                if ($matches[2] -eq "ssh-rsa" -or $matches[2] -eq "ssh-ed25519" -or $matches[2] -like "ecdsa-*") {
                    return [pscustomobject]@{ Host = $matches[1]; KeyType = $matches[2]; PublicKey = $matches[3]; Fingerprint = ""; Line = $best }
                }
            }
        } catch { }
    }
    $plink = Find-Plink
    if ($plink) {
        try {
            $tmpErr = [IO.Path]::GetTempFileName()
            $tmpOut = [IO.Path]::GetTempFileName()
            & $plink -batch -ssh -P $port $hostName "exit" 2> $tmpErr 1> $tmpOut | Out-Null
            $text = ""
            if (Test-Path $tmpErr) { $text = Get-Content -LiteralPath $tmpErr -Raw }
            if (Test-Path $tmpOut) { $text += "`n" + (Get-Content -LiteralPath $tmpOut -Raw) }
            Remove-Item -LiteralPath $tmpErr, $tmpOut -Force -ErrorAction SilentlyContinue
            $fpMatch = [regex]::Match($text, 'SHA256:[A-Za-z0-9+/=]+')
            if ($fpMatch.Success) {
                $fingerprint = $fpMatch.Value
                $alg = ""
                $algMatch = [regex]::Match($text, "The server's (\S+) key fingerprint is:")
                if ($algMatch.Success) {
                    $alg = $algMatch.Groups[1].Value
                } else {
                    $algMatch = [regex]::Match($text, '(?m)^\s*(\S+)\s+\d+\s+SHA256:')
                    if ($algMatch.Success) { $alg = $algMatch.Groups[1].Value }
                }
                if ($alg -eq "ssh-ed25519" -or $alg -eq "ssh-rsa" -or $alg -like "ecdsa-*") {
                    return [pscustomobject]@{ Host = $hostName; KeyType = $alg; PublicKey = ""; Line = ""; Fingerprint = $fingerprint }
                }
            }
        } catch { }
    }
    return $null
}
function Get-PuTTYHostKeyFingerprint([string]$hostName, [string]$port) {
    $names = @(Find-PuTTYHostKeyNames $hostName $port)
    if ($names.Count -eq 0) { return "" }
    try {
        $props = Get-ItemProperty -LiteralPath $script:PuTTYHostKeysPath
        $parts = $props.($names[0]).Split(",")
        if ($parts.Count -lt 2) { return "" }
        try {
            $x = [Numerics.BigInteger]::Parse("0" + $parts[0].TrimStart('0x'), [Globalization.NumberStyles]::AllowHexSpecifier)
            $y = [Numerics.BigInteger]::Parse("0" + $parts[1].TrimStart('0x'), [Globalization.NumberStyles]::AllowHexSpecifier)
        } catch { return "" }
        $yBytes = $y.ToByteArray()
        while ($yBytes.Length -lt 32) { $yBytes += [byte]0 }
        while ($yBytes.Length -gt 32) { $yBytes = $yBytes[0..($yBytes.Length - 2)] }
        $sign = if (($x % 2) -eq 1) { 0x80 } else { 0x00 }
        $yBytes[31] = ($yBytes[31] -band 0x7F) -bor $sign
        $pub = New-Object byte[] 32
        [Array]::Copy($yBytes, 0, $pub, 0, 32)
        $typeBytes = [Text.Encoding]::ASCII.GetBytes("ssh-ed25519")
        $blob = New-Object byte[] (4 + $typeBytes.Length + 4 + 32)
        $blob[3] = $typeBytes.Length
        [Array]::Copy($typeBytes, 0, $blob, 4, $typeBytes.Length)
        $blob[4 + $typeBytes.Length + 3] = 32
        [Array]::Copy($pub, 0, $blob, 4 + $typeBytes.Length + 4, 32)
        $publicKey = [Convert]::ToBase64String($blob)
        if ($publicKey) {
            $blob = [Convert]::FromBase64String($publicKey)
            $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($blob)
            return "SHA256:" + [Convert]::ToBase64String($hash).TrimEnd('=')
        }
    } catch { }
    return ""
}
function Test-AnyHostKeyCached([string]$hostName, [string]$port) {
    $khkey = if ($port -ne "22") { "[$hostName]:$port" } else { $hostName }
    $sk = Find-Exe "ssh-keygen"
    if ($sk -and (Test-Path -LiteralPath $script:KnownHosts)) {
        try {
            $scan = @(& $sk -F $khkey -f $script:KnownHosts 2>$null)
            if ($scan.Count -gt 0) { return $true }
        } catch { }
    }
    return (@(Find-PuTTYHostKeyNames $hostName $port).Count -gt 0)
}
function Add-FirstHostKey([string]$hostName, [string]$port, $newKey) {
    if (-not $newKey) { return }
    if (-not $newKey.PublicKey -and $newKey.Fingerprint) {
        $known = Get-PuTTYHostKeyFingerprint $hostName $port
        if ($known -eq $newKey.Fingerprint) {
            $newKey = Get-PublicKeyFromKnownHosts $hostName $port
            if ($newKey -and $newKey.Fingerprint -ne $known) { $newKey = $null }
        }
    }
    if ($newKey -and $newKey.PublicKey) { Save-NewHostKey $hostName $port $newKey }
}
function Get-PublicKeyFromKnownHosts([string]$hostName, [string]$port) {
    if (-not (Test-Path -LiteralPath $script:KnownHosts)) { return $null }
    $khkey = if ($port -ne "22") { "[$hostName]:$port" } else { $hostName }
    $lines = @()
    $sk = Find-Exe "ssh-keygen"
    if ($sk) {
        try { $lines = @(& $sk -F $khkey -f $script:KnownHosts 2>$null) } catch { }
    }
    if ($lines.Count -eq 0) {
        try { $lines = @(Get-Content -LiteralPath $script:KnownHosts) } catch { }
    }
    $found = @()
    foreach ($line in $lines) {
        if ($line -match '^\s*(\S+)\s+(ssh-ed25519|ecdsa-sha2-nistp\d+|ssh-rsa)\s+(\S+)') {
            $keyType = $matches[2]
            $publicKey = $matches[3]
            $blob = [Convert]::FromBase64String($publicKey)
            $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($blob)
            $found += [pscustomobject]@{
                Host = $hostName
                KeyType = $keyType
                PublicKey = $publicKey
                Fingerprint = "SHA256:" + [Convert]::ToBase64String($hash).TrimEnd('=')
            }
        }
    }
    if ($found.Count -eq 0) { return $null }
    return @($found | Sort-Object {
        if ($_.KeyType -eq "ssh-ed25519") { 0 }
        elseif ($_.KeyType -eq "ecdsa-sha2-nistp256") { 1 }
        elseif ($_.KeyType -eq "ssh-rsa") { 3 }
        else { 2 }
    } | Select-Object -First 1)[0]
}
function Get-HostPublicKeyViaSsh([string]$hostName, [string]$port, [string]$user) {
    $ssh = Find-Ssh
    if (-not $ssh) { return Get-PublicKeyFromKnownHosts $hostName $port }
    $target = if ($user) { "$user@$hostName" } else { $hostName }
    try {
        & $ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=10 -p $port $target "exit" 1>$null 2>$null
    } catch { }
    return Get-PublicKeyFromKnownHosts $hostName $port
}
function Remove-OldHostKeyEntries([string]$hostName, [string]$port) {
    $khkey = if ($port -ne "22") { "[$hostName]:$port" } else { $hostName }
    $sk = Find-Exe "ssh-keygen"
    $knownHostsRemoved = $false
    if ($sk) {
        if (-not (Test-Path -LiteralPath $script:KnownHosts)) { New-Item -ItemType File -Path $script:KnownHosts -Force | Out-Null }
        # 始终显式指定 -f，避免 ssh-keygen 默认操作真实 ~/.ssh/known_hosts。
        $scan = & $sk -F $khkey -f $script:KnownHosts 2>$null
        if ($scan) {
            & $sk -R $khkey -f $script:KnownHosts 2>$null | Out-Null
            $knownHostsRemoved = $true
        }
    }
    $removed = 0
    foreach ($keyName in (Find-PuTTYHostKeyNames $hostName $port)) {
        try {
            Remove-ItemProperty -LiteralPath $script:PuTTYHostKeysPath -Name $keyName -ErrorAction Stop
            $removed++
        } catch { }
    }
    return [pscustomobject]@{ KnownHostsRemoved = $knownHostsRemoved; PuttyRemoved = $removed }
}
function Confirm-HostKeyChange([string]$hostName, [string]$port, [string]$source) {
    $newKey = Get-NewHostKey $hostName $port
    if ($newKey -and -not $newKey.PublicKey) {
        $known = Get-PublicKeyFromKnownHosts $hostName $port
        if ($known -and $known.Fingerprint -eq $newKey.Fingerprint) {
            $newKey = $known
        }
    }
    if (-not $newKey) {
        Warn ("检测到 {0} 的主机密钥不一致，但未能获取新密钥指纹。" -f $hostName)
        Warn "可以使用「SSH 管理 → 清理 known_hosts 缓存」手动删除旧缓存后重试。"
        return $false
    }
    Warn ("检测到 {0} 的主机密钥已变化（来源: {1}）。" -f $hostName, $source)
    $fingerprint = $newKey.Fingerprint
    if (-not $fingerprint -and $newKey.PublicKey) {
        $blob = [Convert]::FromBase64String($newKey.PublicKey)
        $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($blob)
        $fingerprint = "SHA256:" + [Convert]::ToBase64String($hash).TrimEnd('=')
    }
    Write-Piece ("  新指纹: {0}" -f $fingerprint) "Yellow"; Write-Host ""
    Write-Piece ("  服务器地址: {0}:{1}" -f $hostName, $port) "DarkGray"; Write-Host ""
    if (-not (Confirm-Action "确认信任新密钥并重连？")) {
        Info "已取消，旧密钥缓存保留。"
        return $false
    }
    return $newKey
}
function Confirm-FirstHostKey([string]$hostName, [string]$port) {
    if ($script:SettingHostKeyPolicy -eq "strict") {
        Err "当前主机密钥策略为 strict：首次见到的密钥不会被自动接受。请先核对指纹并手动写入 known_hosts。"
        return $false
    }
    $newKey = Get-NewHostKey $hostName $port
    if (-not $newKey) {
        Warn ("无法获取 {0} 的主机密钥指纹。" -f $hostName)
        return $false
    }
    if ($script:SettingHostKeyPolicy -eq "ask") {
        $fp = $newKey.Fingerprint
        if (-not $fp -and $newKey.PublicKey) {
            try {
                $blob = [Convert]::FromBase64String($newKey.PublicKey)
                $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($blob)
                $fp = "SHA256:" + [Convert]::ToBase64String($hash).TrimEnd('=')
            } catch { }
        }
        Write-Host ("  新指纹: " + $(if ($fp) { $fp } else { "（无法计算）" })) -ForegroundColor Yellow
        if (-not (Confirm-Action "接受这台服务器的主机密钥？")) { Info "已取消。"; return $false }
    }
    Add-FirstHostKey $hostName $port $newKey
    return $true
}
function Get-Ed25519XY([string]$publicKeyB64) {
    $b = [Convert]::FromBase64String($publicKeyB64)
    $off = 4 + 11 + 4
    if ($b.Length -lt $off + 32) { return $null }
    $pt = New-Object byte[] 32
    [Array]::Copy($b, $off, $pt, 0, 32)
    $sign = ($pt[31] -shr 7) -band 1
    $pt[31] = $pt[31] -band 0x7F
    [Array]::Reverse($pt)
    $yHex = (($pt | ForEach-Object { $_.ToString("x2") }) -join "").TrimStart('0')
    if (-not $yHex) { $yHex = "0" }
    $y = [Numerics.BigInteger]::Parse($yHex, [Globalization.NumberStyles]::AllowHexSpecifier)
    $p = [Numerics.BigInteger]::Pow(2, 255) - 19
    $d = [Numerics.BigInteger]::Parse("52036cee2b6ffe738cc740797779e89800700a4d4141d8ab75eb4dca135978a3", [Globalization.NumberStyles]::AllowHexSpecifier)
    $yy = ($y * $y) % $p
    $num = ($yy - 1 + $p) % $p
    $den = ($d * $yy + 1) % $p
    $inv = [Numerics.BigInteger]::ModPow($den, $p - 2, $p)
    $a = ($num * $inv) % $p
    $x = [Numerics.BigInteger]::ModPow($a, [Numerics.BigInteger]::Divide($p + 3, 8), $p)
    if (($x * $x - $a) % $p -ne 0) {
        $x = ($x * [Numerics.BigInteger]::ModPow(2, [Numerics.BigInteger]::Divide($p - 1, 4), $p)) % $p
    }
    if (($x % 2) -ne $sign) { $x = $p - $x }
    return [pscustomobject]@{ X = $x; Y = $y }
}
function Save-NewHostKey([string]$hostName, [string]$port, $newKey) {
    if (-not $newKey -or -not $newKey.PublicKey) { return }
    $khkey = if ($port -ne "22") { "[$hostName]:$port" } else { $hostName }
    $khLine = "$khkey $($newKey.KeyType) $($newKey.PublicKey)"
    try {
        $existing = @()
        if (Test-Path -LiteralPath $script:KnownHosts) {
            $existing = @(Get-Content -LiteralPath $script:KnownHosts | Where-Object { $_ -notmatch ('^' + [regex]::Escape($khkey) + '\s') })
        }
        Ensure-SshDir
        $existing += $khLine
        [IO.File]::WriteAllLines($script:KnownHosts, $existing, (New-Object Text.ASCIIEncoding))
    } catch { }
    if ($newKey.KeyType -eq "ssh-ed25519" -and $newKey.PublicKey) {
        try {
            $point = Get-Ed25519XY $newKey.PublicKey
            if ($point) {
                $xHex = $point.X.ToString("x").TrimStart('0')
                $yHex = $point.Y.ToString("x").TrimStart('0')
                if (-not $xHex) { $xHex = "0" }
                if (-not $yHex) { $yHex = "0" }
                $regName = "ssh-ed25519@${port}:${hostName}"
                Set-ItemProperty -LiteralPath $script:PuTTYHostKeysPath -Name $regName -Value ("0x" + $xHex + ",0x" + $yHex) -Type String -Force
            }
        } catch { }
    }
}

# ============================================================
#  清理 known_hosts 菜单 / 查看
# ============================================================
function Show-CleanMenu {
    $filter = ""
    while ($true) {
        Clear-Host
        Write-Title "清理 known_hosts 缓存"
        $rows = @(Get-CleanCacheRows $filter)
        $allRows = @(Get-CleanCacheRows "")
        if ($allRows.Count -eq 0) {
            Info "known_hosts 和 PuTTY 缓存均为空或不存在，无需清理。"; Pause-UntilEnter; return
        }
        if ($filter) { Write-Piece ("当前筛选: " + $filter) "Cyan"; Write-Host "" }
        if ($rows.Count -eq 0) {
            Info "没有匹配的主机。"
        } else {
            $w = Get-Width
            Write-Piece ("共 {0} 台主机" -f $rows.Count) "White"; Write-Host ""
            Write-Host (Line-Text $w)
            for ($i = 0; $i -lt $rows.Count; $i++) {
                $row = $rows[$i]
                $title = if ($row.Alias) { $row.Alias } else { $row.Display }
                Write-Host ("  {0,2}  {1}" -f ($i + 1), $title)
                $detail = "{0} · {1} 条 · {2}" -f $row.Display, ($row.KnownCount + $row.PuttyCount), $row.Source
                Write-Host ("        {0}" -f $detail)
                Write-Host ("        {0}" -f $row.Types)
            }
            Write-Host (Line-Text $w)
        }
        Write-KeyLine @("[数字] 删除该主机", "[all] 全删", "[f] 筛选", "[c] 清除", "[0] 返回")
        $choice = Read-Host "请选择"
        if ($null -eq $choice) { return }
        if ($choice -eq "0") { return }
        elseif ($choice -eq "f" -or $choice -eq "F") { $filter = Read-Host "输入筛选关键词(IP/域名，可部分匹配)" }
        elseif ($choice -eq "c" -or $choice -eq "C") { $filter = "" }
        elseif ($choice -eq "all" -or $choice -eq "ALL" -or $choice -eq "99") {
            $msg = "确认清空全部缓存？不可恢复"
            if ($filter) { $msg = "注意: 将删除全部主机, 不止筛选结果。$msg" }
            if (Confirm-Action $msg) {
                $removed = 0
                foreach ($row in @(Get-CleanCacheRows "")) {
                    if (Remove-CleanCacheRow $row) { $removed++ }
                }
                Write-Log ("clean ALL cache rows=" + $removed)
                Ok ("已清空 known_hosts 和 PuTTY 缓存（{0} 台）。" -f $removed)
            } else { Info "已取消。" }
            Pause-UntilEnter
        }
        elseif ($choice -match '^\d+$') {
            $idx = [int]$choice - 1
            if ($idx -lt 0 -or $idx -ge $rows.Count) { Warn "编号超出范围"; Pause-UntilEnter; continue }
            $row = $rows[$idx]
            Write-Host ""
            if ($row.Alias) { Write-Host ("  将删除: {0}  ({1})" -f $row.Alias, $row.Display) }
            else { Write-Host ("  将删除: {0}" -f $row.Display) }
            Write-Host ("  条目: {0} 条 · 密钥: {1} · 来源: {2}" -f ($row.KnownCount + $row.PuttyCount), $row.Types, $row.Source)
            if ($row.Token -like "|1|*") { Warn "该记录为哈希主机名，无法还原真实 IP，但按编号删除仍精确有效。" }
            if (Confirm-Action "确认删除以上记录？") {
                if (Remove-CleanCacheRow $row) {
                    Write-Log ("clean cache {0}" -f $row.Display)
                    if ($row.Alias) { Ok ("已删除 {0}（{1}）的缓存记录。" -f $row.Alias, $row.Display) }
                    else { Ok ("已删除主机 {0} 的缓存记录。" -f $row.Display) }
                } else { Err "删除缓存失败。" }
            } else { Info "已取消。" }
            Pause-UntilEnter
        }
        else { Warn "无效输入：$choice"; Pause-UntilEnter }
    }
}
function Line-Text([int]$w) {
    $c = if (Test-Ascii) { "-" } else { "─" }
    return (Repeat-Char $c ([Math]::Max(20, $w)))
}
function Show-KnownHosts {
    Clear-Host
    Write-Title "known_hosts 内容"
    if ((Test-Path -LiteralPath $script:KnownHosts) -and (Get-Item -LiteralPath $script:KnownHosts).Length -gt 0) {
        $i = 0
        foreach ($line in Get-Content -LiteralPath $script:KnownHosts) { $i++; "{0,4}  {1}" -f $i, $line }
        Write-Host ("`n共 {0} 行。" -f $i)
    } else { Info "known_hosts 为空或不存在。" }
}

# ============================================================
#  连接 / 失败恢复
# ============================================================
function Classify-SshError([string]$text) {
    if ($text -match '(?i)REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed') { return "hostkey" }
    if ($text -match '(?i)Permission denied|Access denied|Authentication failed|Too many authentication failures|No more authentication methods|password, please try again') { return "auth" }
    if ($text -match '(?i)Connection refused') { return "refused" }
    if ($text -match '(?i)Could not resolve hostname|Name or service not known|Temporary failure in name resolution|No such host is known|nodename nor servname') { return "dns" }
    if ($text -match '(?i)Connection timed out|Operation timed out|No route to host|Network is unreachable|Connection reset|Connection closed|Connection attempt failed') { return "network" }
    if ($text -match '(?i)no matching host key type|no matching key exchange method|no matching cipher|no matching MAC|no matching') { return "algorithm" }
    return "other"
}
function Show-FailureHint([string]$kind, [string]$text) {
    switch ($kind) {
        "auth" { Warn "认证被拒绝：密码或密钥不正确。" }
        "refused" { Warn "端口拒绝连接：请检查端口与服务是否开启。" }
        "dns" { Warn "域名解析失败：请检查主机名是否正确。" }
        "network" { Warn "网络不可达或超时：请检查网络、防火墙或服务器状态。" }
        "algorithm" { Warn "服务器使用的 SSH 算法较旧，客户端默认已禁用。" }
        "hostkey" { Warn "主机密钥校验失败。" }
        default { Warn "连接失败。" }
    }
    if ($text) {
        $lines = @($text.Trim() -split "\r?\n" | Where-Object {
            $_.Trim() -ne "" -and
            $_ -notmatch '^\s*(所在位置|\+|CategoryInfo|FullyQualifiedErrorId|RemoteException)'
        } | Select-Object -First 8)
        foreach ($l in $lines) { Write-Piece ("  " + $l) "DarkYellow"; Write-Host "" }
    }
}
# Connect-Host 名称 主机 端口 用户 [用保存密码 1/0] [交互 1/0] [额外 ssh 参数]
function Connect-Host {
    param(
        [string]$Name,
        [string]$HostName,
        [string]$Port,
        [string]$User,
        [int]$UseStoredPassword = 1,
        [int]$Interactive = 1,
        [string[]]$Extra = @()
    )
    $script:LastFailKind = ""
    $script:LastFailText = ""
    if (-not $HostName) { Err "主机为空"; if ($Interactive -eq 1) { Pause-UntilEnter }; $global:LASTEXITCODE = 1; return }
    $ssh = Find-Ssh
    if (-not $ssh) {
        Err "未找到 ssh。可在「设置与关于 → 依赖检查/安装」安装，或手动安装 OpenSSH 客户端。"
        if ($Interactive -eq 1) { Pause-UntilEnter }
        $global:LASTEXITCODE = 1
        return
    }
    if (-not $Port) { $Port = [string]$script:SettingDefaultPort }
    $plainTarget = Format-Target $User $HostName $Port
    $sshTarget = Format-SshTarget $User $HostName
    $extraArgs = @($Extra)

    $pw = $null
    if ($UseStoredPassword -eq 1) { $pw = Get-StoredPassword $HostName $Port $User }
    $hasPw = [bool]$pw

    Record-Recent $HostName $Port $User
    Write-Log ("connect {0} -> {1}" -f $Name, $plainTarget)

    # 需要兼容算法等额外 -o 参数时强制走 ssh，保证参数生效
    $forceSsh = ($extraArgs.Count -gt 0)

    if ($hasPw -and -not $forceSsh) {
        $plink = Find-Plink
        if (-not $plink -and $script:IsWin) {
            Warn "保存的密码需要 PuTTY 的 plink 才能自动填充。"
            if (Confirm-Action "现在自动下载安装 plink.exe（约 1MB，PuTTY 官方）？") { $plink = Install-Plink }
        }
        if ($plink) {
            $luser = if ($User) { $User } else { $env:USERNAME }
            Info ("连接 {0} -> {1}（plink 密码）" -f $Name, $plainTarget)
            Write-Log ("connect {0} -> {1}:{2} (plink)" -f $Name, $HostName, $Port)
            $probeOut = [IO.Path]::GetTempFileName()
            $probeErr = [IO.Path]::GetTempFileName()
            & $plink -batch -ssh -P $Port -l $luser -pw $pw $HostName "exit" 2> $probeErr 1> $probeOut | Out-Null
            $rc = $LASTEXITCODE
            $probeText = ""
            if (Test-Path -LiteralPath $probeOut) { $probeText = Get-Content -LiteralPath $probeOut -Raw }
            if (Test-Path -LiteralPath $probeErr) { $probeText += "`n" + (Get-Content -LiteralPath $probeErr -Raw) }
            Remove-Item -LiteralPath $probeOut, $probeErr -ErrorAction SilentlyContinue
            if ($rc -ne 0 -and $probeText -match "host key|POTENTIAL SECURITY|identification has changed") {
                if ($script:SettingHostKeyPolicy -eq "strict") {
                    Err "当前主机密钥策略为 strict：不会自动清理。请核对服务器指纹后手动清理 known_hosts。"
                } elseif (-not (Test-AnyHostKeyCached $HostName $Port)) {
                    if (-not (Confirm-FirstHostKey $HostName $Port)) {
                        if ($Interactive -eq 1) { Pause-UntilEnter }
                        $global:LASTEXITCODE = 1
                        if ($Interactive -eq 1) { return } else { return 1 }
                    }
                    & $plink -ssh -P $Port -l $luser -pw $pw $HostName
                    $rc = $LASTEXITCODE
                } else {
                    $newKey = Confirm-HostKeyChange $HostName $Port "plink"
                    if (-not $newKey) {
                        if ($Interactive -eq 1) { Pause-UntilEnter }
                        $global:LASTEXITCODE = 1
                        return
                    }
                    $retryKey = if ($newKey.PublicKey) { $newKey.PublicKey } else { $newKey.Fingerprint }
                    & $plink -batch -ssh -P $Port -l $luser -pw $pw -hostkey $retryKey $HostName "exit" 2>$null 1>$null | Out-Null
                    $checkRc = $LASTEXITCODE
                    if (-not $newKey.PublicKey) {
                        $newKey = Get-HostPublicKeyViaSsh $HostName $Port $luser
                        if ($newKey) { $retryKey = $newKey.PublicKey }
                    }
                    Backup-KnownHosts
                    $removed = Remove-OldHostKeyEntries $HostName $Port
                    if ($newKey.PublicKey) { Save-NewHostKey $HostName $Port $newKey }
                    Write-Log ("clean stale hostkey {0}:{1}; PuTTY entries={2}" -f $HostName, $Port, $removed.PuttyRemoved)
                    if ($checkRc -ne 0) {
                        Err "新密钥验证连接失败，旧缓存已清除，请重新连接。"
                        if ($Interactive -eq 1) { Pause-UntilEnter }
                        $global:LASTEXITCODE = 1
                        return
                    }
                    Info "已确认新密钥，正在建立交互连接..."
                    & $plink -ssh -P $Port -l $luser -pw $pw -hostkey $retryKey $HostName
                    $rc = $LASTEXITCODE
                    if ($rc -eq 0) { Info "本次连接已使用新密钥，旧缓存已替换。" }
                }
            } elseif ($rc -eq 0) {
                # 探测已成功；进入正常交互会话。
                & $plink -ssh -P $Port -l $luser -pw $pw $HostName
                $rc = $LASTEXITCODE
            } else {
                # 失败详情由下面的 Show-FailureHint 统一输出
            }
            if ($rc -ne 0) {
                $script:LastFailKind = Classify-SshError $probeText
                $script:LastFailText = $probeText
                Show-FailureHint $script:LastFailKind $probeText
            }
            Info ("退出码: {0}" -f $rc)
            if ($Interactive -eq 1 -and $rc -ne 0) { Pause-UntilEnter }
            $global:LASTEXITCODE = $rc
            if ($Interactive -eq 1) { return } else { return $rc }
        } else {
            Warn "未安装 plink，改为普通连接（需手动输入密码）。也可在「设置与关于 → 依赖检查/安装」自动安装。"
        }
    }

    $errFile = [IO.Path]::GetTempFileName()
    $sshArgs = @()
    $sshArgs += (Get-SshOptions)
    if ($extraArgs.Count -gt 0) { $sshArgs += $extraArgs }
    $sshArgs += @("-p", $Port, $sshTarget)
    Info ("连接 {0} -> {1}" -f $Name, $plainTarget)
    & $ssh @sshArgs 2> $errFile
    $rc = $LASTEXITCODE
    $errText = ""
    if (Test-Path -LiteralPath $errFile) { $errText = (Get-Content -LiteralPath $errFile -Raw) }

    if ($rc -ne 0 -and $errText -match "REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed") {
        if ($script:SettingHostKeyPolicy -eq "strict") {
            Err "当前主机密钥策略为 strict：不会自动清理。请核对服务器指纹后手动清理 known_hosts。"
        } elseif (Test-AnyHostKeyCached $HostName $Port) {
            $newKey = Confirm-HostKeyChange $HostName $Port "ssh"
            if (-not $newKey) {
                Err "已保留 known_hosts，连接中止。"
            } else {
                Backup-KnownHosts
                $removed = Remove-OldHostKeyEntries $HostName $Port
                if ($newKey.PublicKey) { Save-NewHostKey $HostName $Port $newKey }
                Write-Log ("clean stale hostkey {0}:{1}; PuTTY entries={2}" -f $HostName, $Port, $removed.PuttyRemoved)
                & $ssh @sshArgs 2> $errFile
                $rc = $LASTEXITCODE
                if (Test-Path -LiteralPath $errFile) { $errText = (Get-Content -LiteralPath $errFile -Raw) }
            }
        } elseif ($script:SettingHostKeyPolicy -eq "accept-new") {
            if (Confirm-FirstHostKey $HostName $Port) {
                & $ssh @sshArgs 2> $errFile
                $rc = $LASTEXITCODE
                if (Test-Path -LiteralPath $errFile) { $errText = (Get-Content -LiteralPath $errFile -Raw) }
            }
        } else {
            Err "当前主机密钥策略不允许自动接受首次密钥。请核对指纹后手动处理，或切换为 accept-new。"
        }
    }
    Remove-Item -LiteralPath $errFile -ErrorAction SilentlyContinue

    if ($rc -ne 0) {
        $script:LastFailKind = Classify-SshError $errText
        $script:LastFailText = $errText
        Show-FailureHint $script:LastFailKind $errText
    }
    Info ("ssh 退出码: {0}" -f $rc)
    if ($Interactive -eq 1 -and $rc -ne 0) { Pause-UntilEnter }
    $global:LASTEXITCODE = $rc
    if ($Interactive -eq 1) { return } else { return $rc }
}

function Handle-ConnectFailure([string]$name, [string]$hostName, [string]$port, [string]$user) {
    $kind = $script:LastFailKind
    if (-not $kind) { return }
    if ($kind -eq "auth") {
        Write-Host ""
        Write-Host "  认证失败，下一步："
        Write-Host "   1  重试"
        Write-Host "   2  重新输入密码并保存"
        Write-Host "   3  本次手动输入（不保存密码）"
        Write-Host "   4  配置免密登录（推荐）"
        Write-Host "   5  编辑这台主机"
        Write-Host "   0  返回"
        Write-Prompt "1-5/0"
        $c = Read-MenuKey
        if ($c -eq "1") {
            Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1
            Handle-ConnectFailure $name $hostName $port $user
        } elseif ($c -eq "2") {
            $pw = Read-PlainPassword "新密码（不显示）"
            if ($pw) {
                Save-StoredPassword $hostName $port $user $pw
                Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1
                Handle-ConnectFailure $name $hostName $port $user
            }
        } elseif ($c -eq "3") {
            Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 0 -Interactive 1
            Handle-ConnectFailure $name $hostName $port $user
        } elseif ($c -eq "4") {
            Copy-IdForHost $name $hostName $port $user
            Pause-UntilEnter
        } elseif ($c -eq "5") {
            $idx = Get-SavedIndexByName $name
            if ($idx -ge 0) { Edit-HostByIndex $idx }
            else { Info "这台主机尚未保存，请先用 n 保存。"; Pause-UntilEnter }
        }
        return
    }
    if ($kind -eq "refused" -or $kind -eq "dns" -or $kind -eq "network") {
        Write-Host ""
        Write-Host "  连接未建立，下一步："
        Write-Host "   1  重试"
        Write-Host "   2  编辑主机地址 / 端口"
        Write-Host "   0  返回"
        Write-Prompt "1-2/0"
        $c = Read-MenuKey
        if ($c -eq "1") {
            Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1
            Handle-ConnectFailure $name $hostName $port $user
        } elseif ($c -eq "2") {
            $idx = Get-SavedIndexByName $name
            if ($idx -ge 0) { Edit-HostByIndex $idx }
            else { Info "这台主机尚未保存，请先用 n 保存。"; Pause-UntilEnter }
        }
        return
    }
    if ($kind -eq "algorithm") {
        Write-Host ""
        Write-Host "  服务器算法较旧，下一步："
        Write-Host "   1  重试"
        Write-Host "   2  使用兼容算法重试（仅确认服务器可信时）"
        Write-Host "   0  返回"
        Write-Prompt "1-2/0"
        $c = Read-MenuKey
        if ($c -eq "1") {
            Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1
            Handle-ConnectFailure $name $hostName $port $user
        } elseif ($c -eq "2") {
            Warn "本次临时启用 ssh-rsa 兼容算法。"
            Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1 -Extra @("-o", "HostKeyAlgorithms=+ssh-rsa", "-o", "PubkeyAcceptedAlgorithms=+ssh-rsa")
            Handle-ConnectFailure $name $hostName $port $user
        }
        return
    }
    if ($kind -eq "hostkey") {
        Info "可在「SSH 管理 → 清理 known_hosts 缓存」中手动处理。"
    }
}

# ============================================================
#  新增 / 手动 / 编辑 / 删除
# ============================================================
function Add-HostFlow {
    $name = Read-Host "别名(如 我的小鸡)"
    if (-not (Validate-Name $name)) { Pause-UntilEnter; return }
    $line = Read-Host "主机/IP（可粘贴 ssh 命令）"
    $parsed = Parse-SshCommand $line
    if (-not $parsed) { Err "无效的主机地址"; Pause-UntilEnter; return }
    $hostName = $parsed.Host
    $port = if ($parsed.Port) { $parsed.Port } else { [string]$script:SettingDefaultPort }
    $user = if ($parsed.User) { $parsed.User } else { [string]$script:SettingDefaultUser }
    if (-not (Validate-Host $hostName)) { Pause-UntilEnter; return }
    $v = Read-Host ("端口[{0}]" -f $port); if ($v) { $port = $v }
    $v = Read-Host ("用户名[{0}]" -f $user); if ($v) { $user = $v }
    if (-not (Validate-Port $port)) { Pause-UntilEnter; return }
    if (-not (Validate-User $user)) { Pause-UntilEnter; return }
    $plain = Read-PlainPassword "登录密码（回车跳过，不显示）"

    $list = Get-SavedHosts
    $idx = -1
    for ($i = 0; $i -lt $list.Count; $i++) { if ($list[$i].Name -eq $name) { $idx = $i; break } }
    if ($idx -ge 0) {
        Warn ("名称 '{0}' 已存在（{1}）" -f $name, (Format-Target $list[$idx].User $list[$idx].Host $list[$idx].Port))
        if (-not (Confirm-Action "覆盖这台主机？")) { Info "已取消。"; return }
        $old = $list[$idx]
        if ($old.Host -ne $hostName -or $old.Port -ne $port -or $old.User -ne $user) {
            if (-not (Test-EndpointUsedByOther $list $idx $old.Host $old.Port $old.User)) {
                Clear-StoredPassword $old.Host $old.Port $old.User
            }
        }
    }
    try { Save-HostEntry $name $hostName $port $user } catch { Err "保存失败"; Pause-UntilEnter; return }
    if ($plain) {
        Save-StoredPassword $hostName $port $user $plain
        Warn ("密码以 base64 明文存于 {0}（仅本机可读）；更安全的是密钥登录。" -f $script:PassDb)
        if ($script:IsWin -and -not (Find-Plink)) { Warn "尚未安装 plink，自动登录前请先安装（设置与关于 → 依赖检查/安装）。" }
    }
    Write-Log ("save host={0} ({1})" -f $name, (Format-Target $user $hostName $port))
    Ok ("已保存主机 {0}" -f $name)
    if (Confirm-ActionYes "现在连接这台主机？") {
        Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1
        Handle-ConnectFailure $name $hostName $port $user
    }
}
function ManualConnectFlow {
    $line = Read-Host "主机/IP（可粘贴 ssh 命令）"
    $parsed = Parse-SshCommand $line
    if (-not $parsed) { Err "无效的主机地址"; Pause-UntilEnter; return }
    $hostName = $parsed.Host
    $port = if ($parsed.Port) { $parsed.Port } else { [string]$script:SettingDefaultPort }
    $user = if ($parsed.User) { $parsed.User } else { [string]$script:SettingDefaultUser }
    if (-not (Validate-Host $hostName)) { Pause-UntilEnter; return }
    $v = Read-Host ("端口[{0}]" -f $port); if ($v) { $port = $v }
    $v = Read-Host ("用户名[{0}]" -f $user); if ($v) { $user = $v }
    if (-not (Validate-Port $port)) { Pause-UntilEnter; return }
    if (-not (Validate-User $user)) { Pause-UntilEnter; return }
    $name = "手动"
    if (Confirm-Action "保存为常用主机？") {
        $name = Read-Host ("别名(默认 {0})" -f $hostName)
        if (-not $name) { $name = $hostName }
        if (-not (Validate-Name $name)) { Pause-UntilEnter; return }
        $plain = Read-PlainPassword "登录密码（回车跳过）"
        $list = Get-SavedHosts
        $idx = -1
        for ($i = 0; $i -lt $list.Count; $i++) { if ($list[$i].Name -eq $name) { $idx = $i; break } }
        if ($idx -ge 0) {
            Warn ("名称 '{0}' 已存在，将覆盖。" -f $name)
            if (-not (Confirm-Action "继续覆盖？")) { Info "已取消。"; return }
            if (-not (Test-EndpointUsedByOther $list $idx $list[$idx].Host $list[$idx].Port $list[$idx].User)) {
                Clear-StoredPassword $list[$idx].Host $list[$idx].Port $list[$idx].User
            }
        }
        try { Save-HostEntry $name $hostName $port $user } catch { Err "保存失败"; Pause-UntilEnter; return }
        if ($plain) {
            Save-StoredPassword $hostName $port $user $plain
            Warn ("密码以 base64 明文存于 {0}（仅本机可读）。" -f $script:PassDb)
        }
        Ok ("已保存主机 {0}" -f $name)
    }
    Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1
    Handle-ConnectFailure $name $hostName $port $user
}
function Edit-HostByIndex([int]$idx) {
    $list = Get-SavedHosts
    if ($idx -lt 0 -or $idx -ge $list.Count) { Err "没有可编辑的主机"; Pause-UntilEnter; return }
    $cur = $list[$idx]
    $name = $cur.Name; $hostName = $cur.Host; $port = $cur.Port; $user = $cur.User
    $oldHost = $hostName; $oldPort = $port; $oldUser = $user
    $hasPw = Has-StoredPassword $hostName $port $user
    $pwAction = "keep"
    $newPw = ""

    :editloop while ($true) {
        Clear-Host
        Write-Title ("编辑主机 · " + (Truncate-Middle $name 24))
        Write-Host ("  1  名称   {0}" -f $name)
        Write-Host ("  2  主机   {0}" -f $hostName)
        Write-Host ("  3  端口   {0}" -f $port)
        Write-Host ("  4  用户   {0}" -f $user)
        if ($hasPw) {
            $curDiff = ($hostName -ne $oldHost -or $port -ne $oldPort -or $user -ne $oldUser)
            if ($curDiff) { Write-Host "  5  密码   [已保存 · 地址变更后清除]" }
            else { Write-Host "  5  密码   [已保存]" }
        } else { Write-Host "  5  密码   [未设置]" }
        Write-Host "  0  保存并返回"
        $w = Get-Width
        Write-Hr $w
        Write-KeyLine @("[1-5] 修改", "[0] 保存", "[?] 帮助")
        Write-Prompt "1-5/0"
        $c = Read-MenuKey
        if ($c -eq "0" -or $c -eq "q") { break editloop }
        elseif ($c -eq "1") { $v = Read-Host ("名称[{0}]" -f $name); if ($v) { $name = $v } }
        elseif ($c -eq "2") { $v = Read-Host ("主机[{0}]" -f $hostName); if ($v) { $hostName = $v } }
        elseif ($c -eq "3") { $v = Read-Host ("端口[{0}]" -f $port); if ($v) { $port = $v } }
        elseif ($c -eq "4") { $v = Read-Host ("用户[{0}]" -f $user); if ($v) { $user = $v } }
        elseif ($c -eq "5") {
            $v = Read-PlainPassword "新密码（回车=保持，输入 - =清除）"
            if ($v -eq "-") { $pwAction = "clear"; $hasPw = $false }
            elseif ($v) { $pwAction = "set"; $newPw = $v; $hasPw = $true }
        }
        elseif ($c -eq "?") { Show-HelpScreen }
        elseif ($c -eq "enter" -or -not $c) { }
        else { Err ("无效输入: " + $c) }
    }

    if (-not (Validate-Name $name)) { Pause-UntilEnter; return }
    if (-not (Validate-Host $hostName)) { Pause-UntilEnter; return }
    if (-not (Validate-Port $port)) { Pause-UntilEnter; return }
    if (-not (Validate-User $user)) { Pause-UntilEnter; return }
    for ($i = 0; $i -lt $list.Count; $i++) {
        if ($i -ne $idx -and $list[$i].Name -eq $name) {
            Err ("名称 '{0}' 已被其它主机使用" -f $name); Pause-UntilEnter; return
        }
    }
    $list[$idx].Name = $name
    $list[$idx].Host = $hostName
    $list[$idx].Port = $port
    $list[$idx].User = $user
    try { Save-SavedHosts $list } catch { Err "保存失败"; Pause-UntilEnter; return }

    $endpointDiff = ($hostName -ne $oldHost -or $port -ne $oldPort -or $user -ne $oldUser)
    if ($endpointDiff) {
        $sharedEndpoint = Test-EndpointUsedByOther $list $idx $oldHost $oldPort $oldUser
        if (-not $sharedEndpoint) {
            Clear-StoredPassword $oldHost $oldPort $oldUser
            Remove-RecentEndpoint $oldHost $oldPort $oldUser
        }
        if ($pwAction -eq "keep") {
            if ($sharedEndpoint) { Warn "地址已变；旧地址仍被其它别名使用，密码保留。" }
            else { Warn "地址已变，旧密码已清除。" }
            if (Confirm-Action "现在设置新地址的密码？") {
                $newPw = Read-PlainPassword "新密码（不显示）"
                if ($newPw) { $pwAction = "set" }
            }
        }
    }
    if ($pwAction -eq "set") {
        if ($newPw) { Save-StoredPassword $hostName $port $user $newPw; Warn ("密码以 base64 明文存于 {0}（仅本机可读）。" -f $script:PassDb) }
    } elseif ($pwAction -eq "clear") {
        Clear-StoredPassword $hostName $port $user
    }
    Write-Log ("edit host={0} ({1})" -f $name, (Format-Target $user $hostName $port))
    Ok ("已保存 {0}" -f $name)
    if (Confirm-ActionYes "现在连接？") {
        Connect-Host -Name $name -HostName $hostName -Port $port -User $user -UseStoredPassword 1 -Interactive 1
        Handle-ConnectFailure $name $hostName $port $user
    }
}
function Edit-HostFlow($view) {
    if (@($view).Count -le 0) { Err "没有可编辑的主机"; return }
    $num = Read-Host "要编辑的编号"
    if ($num -notmatch '^\d+$' -or [int]$num -lt 1 -or [int]$num -gt @($view).Count) { Err "编号无效"; return }
    $n = [int]$num
    Edit-HostByIndex ([int]$view[$n - 1].Index)
}
function Delete-HostFlow($view) {
    if (@($view).Count -le 0) { Err "没有可删除的主机"; return }
    $num = Read-Host "要删除的编号"
    if ($num -notmatch '^\d+$' -or [int]$num -lt 1 -or [int]$num -gt @($view).Count) { Err "编号无效"; return }
    $n = [int]$num
    $idx = [int]$view[$n - 1].Index
    $list = Get-SavedHosts
    if ($idx -lt 0 -or $idx -ge $list.Count) { Err "编号无效"; return }
    $h = $list[$idx]
    if (-not (Confirm-Action ("删除主机 {0}（{1}）？此操作不可恢复" -f $h.Name, (Format-Target $h.User $h.Host $h.Port)))) {
        Info "已取消。"; return
    }
    $sharedEndpoint = Test-EndpointUsedByOther $list $idx $h.Host $h.Port $h.User
    $newList = @()
    for ($i = 0; $i -lt $list.Count; $i++) { if ($i -ne $idx) { $newList += $list[$i] } }
    try { Save-SavedHosts $newList } catch { Err "保存失败"; return }
    if (-not $sharedEndpoint) {
        Clear-StoredPassword $h.Host $h.Port $h.User
        Remove-RecentEndpoint $h.Host $h.Port $h.User
    }
    Write-Log ("delete host {0}" -f $h.Name)
    Ok ("已删除 {0}" -f $h.Name)
}

# ============================================================
#  连接菜单 / 常用主机
# ============================================================
function Show-ConnectMenu {
    $filter = ""
    $sortMode = "recent"
    while ($true) {
        Clear-Host
        $hosts = Get-SavedHosts
        $view = Get-SavedView $filter $sortMode
        $total = $hosts.Count
        $shown = $view.Count
        $w = Get-Width
        if ($w -lt 60) {
            $summary = "共 $total 台"
            if ($filter) { $summary += " · " + $filter }
        } else {
            $summary = "共 $total 台 · 排序: " + (Get-SortLabel $sortMode)
            if ($filter) { $summary += " · 筛选: " + $filter }
        }
        Write-Title "连接服务器" $summary
        if ($total -eq 0) {
            Write-Host "  还没有保存的主机"
            Write-Host ""
            Write-Piece "   n" "Cyan"; Write-Host "  新增第一台"
            Write-Piece "   m" "Cyan"; Write-Host "  临时连接（不保存）"
        } elseif ($shown -eq 0) {
            Write-Host ("  没有匹配的主机（筛选: {0}）" -f $filter)
        } else {
            Render-SavedTable $view
        }
        Write-Hr $w
        if ($total -eq 0) {
            Write-KeyLine @("[n] 新增", "[m] 临时", "[f] 筛选", "[?] 帮助", "[0] 返回")
            Write-Prompt "n/m/f/0"
        } elseif ($shown -eq 0) {
            Write-KeyLine @("[n] 新增", "[f] 筛选", "[c] 清除", "[?] 帮助", "[0] 返回")
            Write-Prompt "n/f/c/0"
        } else {
            Write-KeyLine @("[数字] 连接", "[n] 新增", "[m] 临时", "[e] 编辑", "[d] 删除", "[f] 筛选", "[s] 排序", "[?] 帮助", "[0] 返回")
            if ($filter) { Write-Host "  [c] 清除筛选" }
            Write-Prompt ("1-" + $shown + "/n/m/e/d/f/s/0")
        }
        $c = Read-MenuKey
        if ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "n") { Add-HostFlow }
        elseif ($c -eq "m") { ManualConnectFlow }
        elseif ($c -eq "e") { Edit-HostFlow $view }
        elseif ($c -eq "d") { Delete-HostFlow $view }
        elseif ($c -eq "f") { $filter = Read-Host "筛选关键词（回车清除）" }
        elseif ($c -eq "c") { $filter = "" }
        elseif ($c -eq "s") { $sortMode = Get-NextSort $sortMode }
        elseif ($c -eq "?") { Show-HelpScreen }
        elseif ($c -eq "enter" -or -not $c) { }
        elseif ($c -match '^\d+$') {
            $n = [int]$c
            if ($n -ge 1 -and $n -le $shown) {
                $row = $view[$n - 1]
                Connect-Host -Name $row.Name -HostName $row.Host -Port $row.Port -User $row.User -UseStoredPassword 1 -Interactive 1
                Handle-ConnectFailure $row.Name $row.Host $row.Port $row.User
            } else { Err ("无效输入: " + $c) }
        }
        else { Err ("无效输入: " + $c) }
    }
}
function Show-RecentMenu {
    while ($true) {
        $recent = Get-Recent
        Clear-Host
        Write-Title "常用主机" "最近使用"
        $n = @($recent).Count
        if ($n -gt 10) { $n = 10 }
        if ($n -eq 0) {
            Write-Host "  还没有最近连接记录。"
            Write-Hr (Get-Width)
            Pause-UntilEnter
            return
        }
        for ($i = 0; $i -lt $n; $i++) {
            $r = $recent[$i]
            $nm = Get-SavedNameForEndpoint $r.Host $r.Port $r.User
            $pw = Has-StoredPassword $r.Host $r.Port $r.User
            Render-RecentRow ($i + 1) $nm $r.Host $r.Port $r.User $pw
        }
        $w = Get-Width
        Write-Hr $w
        Write-KeyLine @("[数字] 连接", "[c] 清空记录", "[?] 帮助", "[0] 返回")
        Write-Prompt ("1-" + $n + "/c/0")
        $c = Read-MenuKey
        if ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "c") {
            if (Confirm-Action "清空最近连接记录？") {
                try { Write-Utf8NoBom $script:RecentFile @() } catch {}
                Ok "已清空最近记录。"
            }
        }
        elseif ($c -eq "?") { Show-HelpScreen }
        elseif ($c -eq "enter" -or -not $c) { }
        elseif ($c -match '^\d+$') {
            $k = [int]$c
            if ($k -ge 1 -and $k -le $n) {
                $r = $recent[$k - 1]
                $nm = Get-SavedNameForEndpoint $r.Host $r.Port $r.User
                $cn = if ($nm) { $nm } else { "手动" }
                Connect-Host -Name $cn -HostName $r.Host -Port $r.Port -User $r.User -UseStoredPassword 1 -Interactive 1
                Handle-ConnectFailure $cn $r.Host $r.Port $r.User
                return
            } else { Err ("无效输入: " + $c) }
        }
        else { Err ("无效输入: " + $c) }
    }
}

# ============================================================
#  公钥 / 免密登录
# ============================================================
function Select-PublicKey {
    $keys = @()
    $dir = $script:SshDir
    if (Test-Path -LiteralPath $dir) {
        $keys = @(Get-ChildItem -Path (Join-Path $dir "*.pub") -ErrorAction SilentlyContinue)
    }
    if ($keys.Count -eq 0) {
        Warn "未找到公钥，请先在「SSH 管理 → 生成 SSH 密钥」生成。"
        return $null
    }
    if ($keys.Count -eq 1) {
        Info ("使用公钥: " + $keys[0].FullName)
        return $keys[0].FullName
    }
    Clear-Host
    Write-Title "选择公钥"
    $sk = Find-Exe "ssh-keygen"
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $fp = ""
        if ($sk) { try { $fp = (& $sk -lf $keys[$i].FullName 2>$null | Select-Object -First 1) } catch {} }
        Write-Host ("  {0,2}  {1}{2}" -f ($i + 1), $keys[$i].FullName, $(if ($fp) { "  (" + $fp.Trim() + ")" } else { "" }))
    }
    $n = Read-Host "选择编号[1]"
    if (-not $n) { $n = "1" }
    if ($n -notmatch '^\d+$' -or [int]$n -lt 1 -or [int]$n -gt $keys.Count) { Err "编号无效"; return $null }
    $sel = [int]$n - 1
    return $keys[$sel].FullName
}
function Copy-IdForHost([string]$name, [string]$hostName, [string]$port, [string]$user) {
    $ssh = Find-Ssh
    if (-not $ssh) { Err "未找到 ssh。"; return }
    $pub = Select-PublicKey
    if (-not $pub) { return }
    $priv = $pub -replace '\.pub$', ''
    $port = if ($port) { $port } else { [string]$script:SettingDefaultPort }
    $target = Format-SshTarget $user $hostName
    Write-Log ("copy-id {0} -> {1}" -f $pub, (Format-Target $user $hostName $port))
    Info ("将公钥复制到 {0}" -f (Format-Target $user $hostName $port))
    $pw = Get-StoredPassword $hostName $port $user
    $remote = 'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys'
    $keyText = ""
    try { $keyText = Get-Content -LiteralPath $pub -Raw } catch { $keyText = "" }
    if (-not $keyText) { Err "无法读取公钥文件。"; return }

    $pushOk = $false
    $plink = Find-Plink
    if ($plink) {
        $luser = if ($user) { $user } else { $env:USERNAME }
        try {
            if ($pw) { $keyText | & $plink -batch -ssh -P $port -l $luser -pw $pw $hostName $remote }
            else { $keyText | & $plink -batch -ssh -P $port -l $luser $hostName $remote }
            if ($LASTEXITCODE -eq 0) { $pushOk = $true }
        } catch { }
    }
    if (-not $pushOk) {
        $copyId = Find-Exe "ssh-copy-id"
        if ($copyId) {
            try { & $copyId -i $pub -p $port $target; if ($LASTEXITCODE -eq 0) { $pushOk = $true } } catch { }
        } else {
            Info "未找到 ssh-copy-id / plink 推送失败，改用 authorized_keys 追加方式。"
            try {
                $pushOpts = Get-SshOptions
                $keyText | & $ssh @pushOpts -p $port $target $remote
                if ($LASTEXITCODE -eq 0) { $pushOk = $true }
            } catch { }
        }
    }
    if (-not $pushOk) { Err "复制公钥命令失败。" }

    Info "正在验证免密登录..."
    $vargs = @("-i", $priv, "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes")
    if ([int]$script:SettingConnectTimeout -gt 0) { $vargs += @("-o", ("ConnectTimeout=" + $script:SettingConnectTimeout)) }
    $vargs += @("-o", ("StrictHostKeyChecking=" + (Get-HostKeySshValue)), "-p", $port, $target, "true")
    try {
        & $ssh @vargs 2>$null 1>$null
        if ($LASTEXITCODE -eq 0) {
            Ok "免密登录验证成功。"
            Write-Log ("copy-id verified {0}" -f $name)
        } else {
            Warn "命令已执行，但免密验证未通过：可能是密钥有口令、服务器未接受该密钥，或权限不足。"
        }
    } catch {
        Warn "免密验证执行失败。"
    }
}
function Show-CopyIdMenu {
    while ($true) {
        $hosts = Get-SavedHosts
        Clear-Host
        Write-Title "配置免密登录" "选择主机"
        if ($hosts.Count -eq 0) {
            Write-Host "  还没有保存的主机。"
            Write-Host "  可以先输入主机信息，或回到连接列表新增主机。"
        } else {
            for ($i = 0; $i -lt $hosts.Count; $i++) {
                $h = $hosts[$i]
                Render-RecentRow ($i + 1) $h.Name $h.Host $h.Port $h.User (Has-StoredPassword $h.Host $h.Port $h.User)
            }
        }
        $w = Get-Width
        Write-Hr $w
        if ($hosts.Count -eq 0) {
            Write-KeyLine @("[m] 手动输入", "[0] 返回")
            Write-Prompt "m/0"
        } else {
            Write-KeyLine @("[数字] 选择主机", "[m] 手动输入", "[0] 返回")
            Write-Prompt ("1-" + $hosts.Count + "/m/0")
        }
        $c = Read-MenuKey
        if ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "m") {
            $hn = Read-Host "目标主机/IP"
            $p = Read-Host ("端口[{0}]" -f $script:SettingDefaultPort)
            $u = Read-Host ("用户名[{0}]" -f $script:SettingDefaultUser)
            if (-not $hn) { continue }
            $pp = if ($p) { $p } else { [string]$script:SettingDefaultPort }
            $uu = if ($u) { $u } else { [string]$script:SettingDefaultUser }
            Copy-IdForHost "手动" $hn $pp $uu
            Pause-UntilEnter
        }
        elseif ($c -eq "enter" -or -not $c) { }
        elseif ($c -match '^\d+$') {
            $k = [int]$c
            if ($k -ge 1 -and $k -le $hosts.Count) {
                $h = $hosts[$k - 1]
                Copy-IdForHost $h.Name $h.Host $h.Port $h.User
                Pause-UntilEnter
            } else { Err ("无效输入: " + $c) }
        }
        else { Err ("无效输入: " + $c) }
    }
}

# ============================================================
#  生成密钥
# ============================================================
function Generate-Key {
    Clear-Host
    Write-Title "生成 SSH 密钥" "ed25519 推荐"
    $sk = Find-Exe "ssh-keygen"
    if (-not $sk) { Err "未找到 ssh-keygen（设置与关于 → 依赖检查/安装）。"; Pause-UntilEnter; return }
    if (-not (Test-Tty)) { return }
    $type = Read-Host "密钥类型 (ed25519/rsa) [ed25519]"; if (-not $type) { $type = "ed25519" }
    $comment = Read-Host "注释/邮箱（可留空）"
    $defOut = Join-Path $script:SshDir ("id_" + $type)
    $out = Read-Host ("输出文件 [" + $defOut + "]")
    if (-not $out) { $out = $defOut }
    if ($out.StartsWith("~")) { $out = $script:UserHome + $out.Substring(1) }
    if (Test-Path -LiteralPath $out) {
        Warn "文件已存在: $out"
        if (-not (Confirm-Action "覆盖现有密钥？")) { Info "已取消。"; Pause-UntilEnter; return }
    }
    Ensure-SshDir
    if ($comment) { & $sk -t $type -C $comment -f $out } else { & $sk -t $type -f $out }
    if ($LASTEXITCODE -eq 0) {
        Ok "密钥已生成。公钥内容："
        Get-Content -LiteralPath ($out + ".pub") -ErrorAction SilentlyContinue
        Write-Log ("generate key {0} {1}" -f $type, $out)
        if (Confirm-ActionYes "现在配置免密登录？") { Show-CopyIdMenu }
    } else {
        Err "密钥生成失败。"
    }
    Pause-UntilEnter
}

# ============================================================
#  SSH 配置管理
# ============================================================
function Show-Config {
    Clear-Host
    Write-Title "SSH 配置文件"
    if ((Test-Path -LiteralPath $script:Config) -and (Get-Item -LiteralPath $script:Config).Length -gt 0) {
        $i = 0; foreach ($line in Get-Content -LiteralPath $script:Config) { $i++; "{0,4}  {1}" -f $i, $line }
    } else { Info ("配置文件为空或不存在: " + $script:Config) }
}
function Test-ConfigSyntax {
    if (-not (Test-Path -LiteralPath $script:Config)) { Info "配置不存在，视为通过。"; return $true }
    $ssh = Find-Ssh
    if (-not $ssh) { Warn "未找到 ssh，跳过语法校验。"; return $true }
    $errFile = [IO.Path]::GetTempFileName()
    & $ssh -G -F $script:Config "ssht-validate" 2> $errFile | Out-Null
    $rc = $LASTEXITCODE
    if ($rc -ne 0) {
        Err "配置语法可能有误:"
        Get-Content -LiteralPath $errFile | ForEach-Object { Write-Host $_ }
        Remove-Item $errFile -ErrorAction SilentlyContinue
        return $false
    }
    Remove-Item $errFile -ErrorAction SilentlyContinue; Ok "配置语法校验通过。"; return $true
}
function Add-HostBlock {
    Clear-Host
    Write-Title "新增 Host 配置块"
    if (-not (Test-Tty)) { return }
    $alias = Read-Host "Host 别名 (如 myserver)"; if (-not $alias) { Warn "别名不能为空"; Pause-UntilEnter; return }
    $hn = Read-Host "HostName (IP/域名)"; $u = Read-Host ("User[{0}]" -f $script:SettingDefaultUser)
    $p = Read-Host ("Port[{0}]" -f $script:SettingDefaultPort); $idf = Read-Host "IdentityFile [~/.ssh/id_ed25519]"
    if (-not $u) { $u = [string]$script:SettingDefaultUser }
    if (-not $p) { $p = [string]$script:SettingDefaultPort }
    if (-not $idf) { $idf = "~/.ssh/id_ed25519" }
    Ensure-SshDir
    $block = @("", ("Host {0}" -f $alias))
    if ($hn) { $block += ("    HostName {0}" -f $hn) }
    $block += ("    User {0}" -f $u); $block += ("    Port {0}" -f $p); $block += ("    IdentityFile {0}" -f $idf)
    Add-Content -LiteralPath $script:Config -Value $block -Encoding UTF8
    Write-Log ("add config Host {0}" -f $alias)
    Ok ("已追加 Host {0} 配置块。" -f $alias); Test-ConfigSyntax | Out-Null; Pause-UntilEnter
}
function Remove-HostBlock {
    Clear-Host
    Write-Title "删除 Host 配置块"
    if (-not (Test-Path -LiteralPath $script:Config)) { Info "配置不存在。"; Pause-UntilEnter; return }
    $lines = Get-Content -LiteralPath $script:Config
    $blocks = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*Host\s+(\S+)') { $blocks += [pscustomobject]@{ Line = $i; Alias = $matches[1] } }
    }
    if ($blocks.Count -eq 0) { Info "未找到 Host 配置块。"; Pause-UntilEnter; return }
    for ($i = 0; $i -lt $blocks.Count; $i++) { Write-Host ("  {0,2})  {1}  (第 {2} 行)" -f ($i + 1), $blocks[$i].Alias, ($blocks[$i].Line + 1)) }
    if (-not (Test-Tty)) { return }
    $num = Read-Host "要删除的编号 (0 取消)"
    if ($num -eq "0" -or -not $num) { return }
    if ($num -notmatch '^\d+$' -or [int]$num -lt 1 -or [int]$num -gt $blocks.Count) { Warn "编号无效"; Pause-UntilEnter; return }
    $bi = [int]$num - 1
    $start = $blocks[$bi].Line
    $alias = $blocks[$bi].Alias
    if (-not (Confirm-Action ("删除 Host {0} 配置块？" -f $alias))) { Info "已取消。"; Pause-UntilEnter; return }
    $end = $lines.Count
    for ($i = $start + 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*Host\s+') { $end = $i; break } }
    $newLines = @()
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($i -lt $start -or $i -ge $end) { $newLines += $lines[$i] } }
    Set-Content -LiteralPath $script:Config -Value $newLines -Encoding UTF8
    Write-Log ("delete config Host {0}" -f $alias)
    Ok ("已删除 Host {0}。" -f $alias); Test-ConfigSyntax | Out-Null; Pause-UntilEnter
}
function Edit-Config {
    Ensure-SshDir
    if (-not (Test-Path -LiteralPath $script:Config)) { New-Item -ItemType File -Path $script:Config -Force | Out-Null }
    $editor = $env:EDITOR
    if ($editor) { & $editor $script:Config }
    else { Start-Process notepad.exe -ArgumentList $script:Config -Wait }
    Write-Log "edit config"
    Test-ConfigSyntax | Out-Null; Pause-UntilEnter
}
function Show-ConfigMenu {
    while ($true) {
        Clear-Host
        Write-Title "SSH 配置管理"
        Write-Host " 1) 查看配置"; Write-Host " 2) 编辑配置"; Write-Host " 3) 新增 Host 配置块"
        Write-Host " 4) 删除 Host 配置块"; Write-Host " 5) 校验配置语法"; Write-Host " 0) 返回"
        Write-Prompt "1-5/0"
        $c = Read-MenuKey
        if ($c -eq "1") { Show-Config; Pause-UntilEnter }
        elseif ($c -eq "2") { Edit-Config }
        elseif ($c -eq "3") { Add-HostBlock }
        elseif ($c -eq "4") { Remove-HostBlock }
        elseif ($c -eq "5") { Clear-Host; Test-ConfigSyntax | Out-Null; Pause-UntilEnter }
        elseif ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "enter" -or -not $c) { }
        else { Err ("无效输入: " + $c) }
    }
}
function Show-Log {
    Clear-Host
    Write-Title "操作日志 (最近 50 条)"
    if ((Test-Path -LiteralPath $script:LogFile) -and (Get-Item -LiteralPath $script:LogFile).Length -gt 0) { Get-Content -LiteralPath $script:LogFile -Encoding UTF8 -Tail 50 }
    else { Info "暂无日志。" }
}

# ============================================================
#  设置菜单
# ============================================================
function Show-SettingsDefaultsMenu {
    Clear-Host
    Write-Title "默认端口 / 用户名"
    $p = Read-Host ("默认端口[{0}]" -f $script:SettingDefaultPort)
    if ($p) {
        if (-not (Validate-Port $p)) { Pause-UntilEnter; return }
        $script:SettingDefaultPort = [int]$p
    }
    $u = Read-Host ("默认用户名[{0}]" -f $script:SettingDefaultUser)
    if ($u) {
        if ($u.Contains("|")) { Err "用户名不能包含 |"; Pause-UntilEnter; return }
        $script:SettingDefaultUser = $u
    }
    if (Save-Settings) { Ok "已保存设置。" } else { Err "保存失败。" }
    Pause-UntilEnter
}
function Show-SettingsTimeoutMenu {
    Clear-Host
    Write-Title "连接超时与保活" "0 = 关闭"
    $v = Read-Host ("连接超时 ConnectTimeout 秒[{0}]" -f $script:SettingConnectTimeout)
    if ($v) {
        if ($v -notmatch '^\d+$') { Err "请输入整数"; Pause-UntilEnter; return }
        $script:SettingConnectTimeout = [int]$v
    }
    $v = Read-Host ("保活间隔 ServerAliveInterval 秒[{0}]" -f $script:SettingServerAliveInterval)
    if ($v) {
        if ($v -notmatch '^\d+$') { Err "请输入整数"; Pause-UntilEnter; return }
        $script:SettingServerAliveInterval = [int]$v
    }
    $v = Read-Host ("保活次数 ServerAliveCountMax[{0}]" -f $script:SettingServerAliveCountMax)
    if ($v) {
        if ($v -notmatch '^\d+$') { Err "请输入整数"; Pause-UntilEnter; return }
        $script:SettingServerAliveCountMax = [int]$v
    }
    if (Save-Settings) { Ok "已保存连接参数。" } else { Err "保存失败。" }
    Pause-UntilEnter
}
function Show-SettingsHostKeyMenu {
    while ($true) {
        Clear-Host
        Write-Title "主机密钥策略" ("当前: " + $script:SettingHostKeyPolicy)
        Write-Host "  1  accept-new  首次自动接受，密钥变化时询问（推荐）"
        Write-Host "  2  ask         未知或变化时询问（更严格）"
        Write-Host "  3  strict      只接受已缓存密钥，变化时拒绝"
        Write-Host "  0  返回"
        Write-Hr (Get-Width)
        Write-Prompt "1-3/0"
        $c = Read-MenuKey
        if ($c -eq "1") { $script:SettingHostKeyPolicy = "accept-new"; Save-Settings | Out-Null; Ok "已切换为 accept-new"; Pause-UntilEnter }
        elseif ($c -eq "2") { $script:SettingHostKeyPolicy = "ask"; Save-Settings | Out-Null; Ok "已切换为 ask"; Pause-UntilEnter }
        elseif ($c -eq "3") { $script:SettingHostKeyPolicy = "strict"; Save-Settings | Out-Null; Ok "已切换为 strict"; Pause-UntilEnter }
        elseif ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "enter" -or -not $c) { }
        else { Err ("无效输入: " + $c) }
    }
}
function Show-SettingsAppearanceMenu {
    while ($true) {
        Clear-Host
        Write-Title "外观" ("颜色: " + $script:SettingColor + " · ASCII: " + $script:SettingAscii)
        Write-Host "  1  颜色 auto（跟随终端）"
        Write-Host "  2  颜色 on"
        Write-Host "  3  颜色 off"
        Write-Host "  4  ASCII 分隔符 auto"
        Write-Host "  5  ASCII 分隔符 on（旧终端兼容）"
        Write-Host "  6  ASCII 分隔符 off"
        Write-Host "  0  返回"
        Write-Hr (Get-Width)
        Write-Prompt "1-6/0"
        $c = Read-MenuKey
        if ($c -eq "1") { $script:SettingColor = "auto"; Save-Settings | Out-Null; Set-Colors }
        elseif ($c -eq "2") { $script:SettingColor = "on"; Save-Settings | Out-Null; Set-Colors }
        elseif ($c -eq "3") { $script:SettingColor = "off"; Save-Settings | Out-Null; Set-Colors }
        elseif ($c -eq "4") { $script:SettingAscii = "auto"; Save-Settings | Out-Null }
        elseif ($c -eq "5") { $script:SettingAscii = "on"; Save-Settings | Out-Null }
        elseif ($c -eq "6") { $script:SettingAscii = "off"; Save-Settings | Out-Null }
        elseif ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "enter" -or -not $c) { }
        else { Err ("无效输入: " + $c) }
    }
}
function Show-About {
    Clear-Host
    Write-Title "关于 ssht" ("v" + $script:Version)
    Write-Host "  仓库: https://github.com/Hui40/ssh-tool"
    Write-Host ("  平台: Windows / PowerShell " + $PSVersionTable.PSVersion.ToString())
    Write-Host ("  数据目录: " + $script:SshDir)
    Write-Host ("  主机库: " + $script:HostsDb)
    Write-Host ("  密码库: " + $script:PassDb)
    Write-Host ("  设置: " + $script:SettingsFile)
    Write-Host ("  最近记录: " + $script:RecentFile)
    Write-Host ("  日志: " + $script:LogFile)
    Write-Host ("  默认端口 / 用户: {0} / {1}" -f $script:SettingDefaultPort, $script:SettingDefaultUser)
    Write-Host ("  主机密钥策略: " + $script:SettingHostKeyPolicy)
    Write-Host "  提示: plink 密码模式不使用 ssh -o 参数（超时/保活/主机密钥策略由 PuTTY 自身管理）。"
}
function Show-PermsNotSupported {
    Clear-Host
    Write-Title "~/.ssh 权限检查"
    if ($script:IsWin) {
        Info "Windows 下 ~/.ssh 权限由系统 ACL 管理，暂不支持在此检查/修复。"
        Info ("可手动检查: icacls `"" + $script:SshDir + "`"")
    } else {
        Info "当前脚本面向 Windows，权限检查请使用系统工具。"
    }
    Pause-UntilEnter
}
function Show-SettingsMenu {
    while ($true) {
        Clear-Host
        Write-Title "设置与关于" ("v" + $script:Version)
        Write-Host "  1  默认端口 / 用户名"
        Write-Host "  2  连接超时与保活"
        Write-Host ("  3  主机密钥策略          " + $script:SettingHostKeyPolicy)
        Write-Host "  4  外观（颜色 / ASCII）"
        Write-Host "  5  依赖检查 / 安装"
        Write-Host "  6  检查更新"
        Write-Host "  7  操作日志"
        Write-Host "  8  关于 ssht"
        Write-Host "  9  卸载 ssht"
        Write-Host "  0  返回"
        Write-Hr (Get-Width)
        Write-KeyLine @("[1-9] 进入", "[0] 返回", "[?] 帮助")
        Write-Prompt "1-9/0"
        $c = Read-MenuKey
        if ($c -eq "1") { Show-SettingsDefaultsMenu }
        elseif ($c -eq "2") { Show-SettingsTimeoutMenu }
        elseif ($c -eq "3") { Show-SettingsHostKeyMenu }
        elseif ($c -eq "4") { Show-SettingsAppearanceMenu }
        elseif ($c -eq "5") { Show-DepsMenu }
        elseif ($c -eq "6") { Update-Ssht "" }
        elseif ($c -eq "7") { Show-Log; Pause-UntilEnter }
        elseif ($c -eq "8") { Show-About; Pause-UntilEnter }
        elseif ($c -eq "9") { Uninstall-Ssht }
        elseif ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "?") { Show-HelpScreen }
        elseif ($c -eq "enter" -or -not $c) { }
        else { Err ("无效输入: " + $c) }
    }
}
function Show-SshMenu {
    while ($true) {
        Clear-Host
        Write-Title "SSH 管理" "密钥 · 缓存 · 配置"
        Write-Host "  密钥与凭据"
        Write-Host "   1  生成 SSH 密钥"
        Write-Host "   2  配置免密登录"
        Write-Host "  主机与缓存"
        Write-Host "   3  清理 known_hosts 缓存"
        Write-Host "   4  查看 known_hosts"
        Write-Host "   5  管理 SSH 配置"
        Write-Host "  维护"
        Write-Host "   6  ~/.ssh 权限检查"
        Write-Host "   7  操作日志"
        Write-Host "   0  返回"
        Write-Hr (Get-Width)
        Write-KeyLine @("[1-7] 进入", "[0] 返回", "[?] 帮助")
        Write-Prompt "1-7/0"
        $c = Read-MenuKey
        if ($c -eq "1") { Generate-Key }
        elseif ($c -eq "2") { Show-CopyIdMenu }
        elseif ($c -eq "3") { Show-CleanMenu }
        elseif ($c -eq "4") { Show-KnownHosts; Pause-UntilEnter }
        elseif ($c -eq "5") { Show-ConfigMenu }
        elseif ($c -eq "6") { Show-PermsNotSupported }
        elseif ($c -eq "7") { Show-Log; Pause-UntilEnter }
        elseif ($c -eq "0" -or $c -eq "q") { return }
        elseif ($c -eq "?") { Show-HelpScreen }
        elseif ($c -eq "enter" -or -not $c) { }
        else { Err ("无效输入: " + $c) }
    }
}

# ============================================================
#  帮助
# ============================================================
function Show-HelpScreen {
    Clear-Host
    Write-Title "帮助"
    Write-Host "通用按键"
    Write-Host "  0      返回 / 退出当前菜单"
    Write-Host "  ?      显示本帮助"
    Write-Host "  回车   确认 / 使用默认值"
    Write-Host ""
    Write-Host "连接列表"
    Write-Host "  数字   连接该主机"
    Write-Host "  n      新增主机（主机栏可粘贴整条 ssh 命令）"
    Write-Host "  m      临时连接（不保存，可连接前选择保存）"
    Write-Host "  e      编辑主机（名称 / 地址 / 端口 / 用户 / 密码）"
    Write-Host "  d      删除主机"
    Write-Host "  f      按关键词筛选（别名 / 主机 / 用户）"
    Write-Host "  c      清除筛选"
    Write-Host "  s      切换排序：最近 / 名称 / 原始"
    Write-Host ""
    Write-Host "编辑主机"
    Write-Host "  1-5    修改对应字段；直接回车保留原值"
    Write-Host "  5      密码：回车保持，输入 - 清除，输入其它则覆盖"
    Write-Host "  0      保存并返回（保存后会询问是否立即连接）"
    Write-Hr (Get-Width)
    Pause-UntilEnter
}

# ============================================================
#  自更新
# ============================================================
function Set-Utf8Bom([string]$Path) {
    try {
        $bytes = [IO.File]::ReadAllBytes($Path)
        $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        if (-not $hasBom) {
            $txt = [Text.Encoding]::UTF8.GetString($bytes)
            [IO.File]::WriteAllText($Path, $txt, (New-Object Text.UTF8Encoding($true)))
        }
    } catch { }
}
function Update-Ssht([string]$Mode = "") {
    $url = "$script:RepoRaw/ssht.ps1"
    $self = $script:SelfPath
    $checkOnly = ($Mode -eq "--check")
    $assumeYes = ($Mode -eq "--yes" -or $Mode -eq "-y")
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("ssht-update-" + [Guid]::NewGuid().ToString("N") + ".ps1")
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Info ("从 {0} 获取最新版本..." -f $url)
        Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
    } catch {
        Err ("下载失败: " + $_.Exception.Message)
        Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
        Pause-UntilEnter
        return
    }
    $tok = $null; $errs = $null
    try { [void][System.Management.Automation.Language.Parser]::ParseFile($tmp, [ref]$tok, [ref]$errs) } catch { $errs = @($_) }
    if ($errs -and @($errs).Count -gt 0) {
        Err "下载文件语法校验失败，未修改现有版本。"
        Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
        Pause-UntilEnter
        return
    }
    $remoteVer = ""
    try {
        foreach ($l in [IO.File]::ReadAllLines($tmp, [Text.Encoding]::UTF8)) {
            $m = [regex]::Match($l, '\$script:Version\s*=\s*"([^"]+)"')
            if ($m.Success) { $remoteVer = $m.Groups[1].Value; break }
        }
    } catch { }
    if ($remoteVer -and (Test-VersionGe $script:Version $remoteVer)) {
        Ok ("已是最新版本 v" + $script:Version + "。")
        Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
        Pause-UntilEnter
        return
    }
    if ($remoteVer) { Info ("发现新版本 v{0}（当前 v{1}）。" -f $remoteVer, $script:Version) }
    else { Info "已下载最新脚本（无法读取远端版本号）。" }
    if ($checkOnly) {
        Info "仅检查，未安装。运行 ssht update 安装。"
        Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
        return
    }
    if (-not $assumeYes) {
        if (-not (Confirm-Action "现在更新？")) {
            Info "已取消。"
            Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
            Pause-UntilEnter
            return
        }
    }
    if (-not $self) { Err "无法确定当前脚本路径。"; Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue; return }
    try { Copy-Item -LiteralPath $self -Destination ($self + ".bak") -Force } catch {}
    try {
        Copy-Item -LiteralPath $tmp -Destination $self -Force
        Set-Utf8Bom $self
        Ok ("更新完成（{0}），请重新运行 ssht。备份: {1}.bak" -f $(if ($remoteVer) { "v" + $remoteVer } else { "最新" }), $self)
        Write-Log ("self-update to " + $(if ($remoteVer) { $remoteVer } else { "latest" }))
    } catch {
        Err ("写入失败，请检查权限: " + $_.Exception.Message)
    }
    Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
    Pause-UntilEnter
}

# ============================================================
#  卸载
# ============================================================
function Uninstall-Ssht {
    Clear-Host
    Write-Title "卸载 ssht"
    $self = $script:SelfPath
    $dir = if ($self) { Split-Path -Parent $self } else { "" }
    $marker = Join-Path $script:SshDir "ssht_plink_owner"
    $plinkPath = $null
    if (Test-Path -LiteralPath $marker) {
        try { $plinkPath = (Get-Content -LiteralPath $marker -Raw).Trim() } catch {}
    }
    $plinkOwned = $false
    if ($plinkPath -and (Test-Path -LiteralPath $plinkPath)) {
        $ownedA = Join-Path $script:UserHome "bin\plink.exe"
        $ownedB = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "ssht\plink.exe" } else { "" }
        if (($plinkPath -eq $ownedA) -or ($ownedB -and ($plinkPath -eq $ownedB))) { $plinkOwned = $true }
    }
    Write-Host "将删除以下内容："
    Write-Host ("  - 脚本本体 : " + $self)
    Write-Host ("  - 主机库   : " + $script:HostsDb)
    Write-Host ("  - 密码库   : " + $script:PassDb)
    Write-Host ("  - 设置     : " + $script:SettingsFile)
    Write-Host ("  - 最近记录 : " + $script:RecentFile)
    Write-Host ("  - 操作日志 : " + $script:LogFile)
    if ($plinkOwned) { Write-Host ("  - 自装 plink: " + $plinkPath) }
    Write-Host ""
    Write-Host "以下内容会保留：known_hosts、~/.ssh 下的 SSH 密钥、config；你自己装的 PuTTY/plink 也不会动"
    if (-not (Confirm-Action "确认卸载 ssht？")) { Info "已取消。"; Pause-UntilEnter; return }
    $a = Read-Host "再次确认，输入 yes 执行卸载"
    if ($a -ne "yes") { Info "已取消。"; Pause-UntilEnter; return }
    foreach ($f in @($script:HostsDb, $script:PassDb, $script:SettingsFile, $script:RecentFile, $script:LogFile)) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
    if ($plinkOwned) {
        Remove-Item -LiteralPath $plinkPath -Force -ErrorAction SilentlyContinue
        Write-Host ("已删除脚本自装的 plink: " + $plinkPath)
    }
    if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue }
    $stdDirs = New-Object System.Collections.Generic.List[string]
    $stdDirs.Add((Join-Path $script:UserHome "bin"))
    if ($env:LOCALAPPDATA) { $stdDirs.Add((Join-Path $env:LOCALAPPDATA "ssht")) }
    $inStd = $false
    foreach ($sd in $stdDirs) { if ($dir -and ($dir -ieq $sd)) { $inStd = $true } }
    if ($inStd) {
        Remove-Item -LiteralPath $self -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $dir "ssht.cmd") -Force -ErrorAction SilentlyContinue
        Write-Host ("已删除脚本目录内容: " + $dir)
    } else {
        Warn ("脚本不在标准安装目录，未自动删除: " + $self + "（请手动删除）")
    }
    Write-Host "卸载完成。"
    exit 0
}

# ============================================================
#  CLI
# ============================================================
function Clean-Cli([string]$target, [string]$force) {
    if (-not $target) { Err "用法: ssht clean <host> | ssht clean all --yes"; return 1 }
    if ($target -eq "all") {
        if ($force -ne "--yes" -and $force -ne "-y") { Err "清空全部缓存需 --yes: ssht clean all --yes"; return 1 }
        if (Test-Path -LiteralPath $script:KnownHosts) { [IO.File]::WriteAllText($script:KnownHosts, "", [Text.Encoding]::ASCII) }
        Write-Log "CLI clean ALL"; Ok "已清空全部 known_hosts。"; return 0
    }
    $c = Get-HostTokenCount $target -withPortForms $true
    if ($c -eq 0) { Info ("known_hosts 中没有主机 {0} 的记录。" -f $target); return 0 }
    if (Remove-KnownHostToken $target -withPortForms $true) {
        Write-Log ("CLI clean {0} count={1}" -f $target, $c); Ok ("已删除 {0} 的 {1} 条记录。" -f $target, $c); return 0
    }
    Err "删除失败。"; return 1
}
function List-SavedCli {
    $hosts = Get-SavedHosts
    if ($hosts.Count -eq 0) { Write-Host "(没有已保存的主机)"; return }
    $w = Get-Width
    Write-Host ("已保存主机（{0} 台）" -f $hosts.Count)
    Write-Hr $w
    for ($i = 0; $i -lt $hosts.Count; $i++) {
        $h = $hosts[$i]
        Render-RecentRow ($i + 1) $h.Name $h.Host $h.Port $h.User (Has-StoredPassword $h.Host $h.Port $h.User)
    }
}
function List-KnownCli {
    $arr = Build-HostArrays ""
    if ($arr.Order.Count -eq 0) { Write-Host "(known_hosts 为空)"; return }
    $w = Get-Width
    $hosts = Get-SavedHosts
    for ($i = 0; $i -lt $arr.Order.Count; $i++) {
        $token = $arr.Order[$i]
        $nm = Resolve-HostName $token
        $shown = Format-HostDisplay $token
        if ($nm) {
            Write-Host ("  {0,2}  {1}" -f ($i + 1), $nm)
            Write-Host ("       {0} · {1} 条" -f $shown, $arr.Counts[$token])
            Write-Host ("       {0}" -f ($arr.Types[$token] -join ", "))
        } else {
            Write-Host ("  {0,2}  {1}" -f ($i + 1), $shown)
            Write-Host ("       {0} 条 · {1}" -f $arr.Counts[$token], ($arr.Types[$token] -join ", "))
        }
    }
}
function List-AllCli {
    List-SavedCli
    Write-Host ""
    Write-Host "known_hosts 主机"
    List-KnownCli
}
function Connect-Cli([string]$name) {
    if (-not $name) { Err "用法: ssht connect <已保存名称>"; return 1 }
    $idx = Get-SavedIndexByName $name
    if ($idx -lt 0) {
        Err ("未找到名为 {0} 的已保存主机。" -f $name)
        Info "用 ssht list 查看可用名称。"
        return 1
    }
    $h = (Get-SavedHosts)[$idx]
    $rc = Connect-Host -Name $h.Name -HostName $h.Host -Port $h.Port -User $h.User -UseStoredPassword 1 -Interactive 0
    return $rc
}
function Show-Usage {
    Write-Host ("ssht v" + $script:Version + " - SSH 工具箱 (PowerShell / Windows)")
    Write-Host ""
    Write-Host "用法:"
    Write-Host "  ssht                     进入交互式菜单"
    Write-Host "  ssht <别名>              连接已保存的主机（等同 connect）"
    Write-Host "  ssht connect <名称>      连接已保存的主机"
    Write-Host "  ssht list                列出已保存的主机"
    Write-Host "  ssht list --known        列出 known_hosts 中的主机"
    Write-Host "  ssht list --all          同时列出两者"
    Write-Host "  ssht clean <host>        删除某主机的 known_hosts 缓存"
    Write-Host "  ssht clean all --yes     清空全部 known_hosts 缓存"
    Write-Host "  ssht deps [--yes]        检查/安装依赖"
    Write-Host "  ssht update [--check|--yes]  检查/安装更新"
    Write-Host "  ssht uninstall           卸载（只删本工具自有数据）"
    Write-Host "  ssht version | help      版本 / 帮助"
    Write-Host ""
    Write-Host "菜单:"
    Write-Host "  1) 连接服务器   2) SSH 管理   3) 设置与关于   h) 常用主机   0) 退出"
    Write-Host ""
    Write-Host "设置:"
    Write-Host "  ~/.ssh/ssht.conf 保存默认端口、用户名、连接超时、保活、"
    Write-Host "  主机密钥策略和外观；可在「设置与关于」里修改。"
    Write-Host ""
    Write-Host "密码保存:"
    Write-Host "  新增/编辑主机时可保存登录密码，Windows 下连接时由 plink 自动填充。"
    Write-Host "  密码以 base64 明文存于 ~/.ssh/ssht_pass（仅本机可读）。"
    Write-Host "  更安全的方式是密钥登录（SSH 管理 → 生成密钥 → 配置免密登录）。"
}

# ============================================================
#  主菜单 / 入口
# ============================================================
function Show-MainMenu {
    Clear-Host
    $w = Get-Width
    $hosts = Get-SavedHosts
    $n = $hosts.Count
    $right = "v$($script:Version)"
    if ($w -ge 60) { $right = "v$($script:Version) · $n 台主机 · 密钥策略: $($script:SettingHostKeyPolicy)" }
    Write-Title "ssht" $right
    Write-Host "  1  连接服务器"
    Write-Host "  2  SSH 管理"
    Write-Host "  3  设置与关于"
    Write-Host "  h  常用主机"
    Write-Host "  0  退出"
    Write-Hr $w
    Write-KeyLine @("[1-3] 进入", "[h] 常用主机", "[0] 退出", "[?] 帮助")
}
function Main-Menu {
    Ensure-Data
    $miss = Get-MissingDeps
    if ($miss.Count -gt 0) {
        Warn ("缺少依赖: " + ($miss -join ", "))
        if (Confirm-Action "是否现在自动安装依赖？") { Install-Deps "--yes" | Out-Null }
    }
    while ($true) {
        Show-MainMenu
        Write-Prompt "1-3/h/0"
        $c = Read-MenuKey
        if ($c -eq "1") { Show-ConnectMenu }
        elseif ($c -eq "2") { Show-SshMenu }
        elseif ($c -eq "3") { Show-SettingsMenu }
        elseif ($c -eq "h") { Show-RecentMenu }
        elseif ($c -eq "?") { Show-HelpScreen }
        elseif ($c -eq "0" -or $c -eq "q") { Clear-Host; Ok "再见！"; return }
        elseif ($c -eq "enter" -or -not $c) { }
        else { Err ("无效输入: " + $c) }
    }
}

Load-Settings
Set-Colors
Ensure-SshDir

$effectiveCommand = $Command
if (-not $effectiveCommand -and $script:CliArgs.Count -ge 1 -and ([string]$script:CliArgs[0]).StartsWith("-")) {
    $effectiveCommand = [string]$script:CliArgs[0]
}

if ($effectiveCommand) {
    # PowerShell 会把 --flag 放进 $args，这里统一推导出位置参数
    $cliUnbound = @($script:CliArgs)
    $a1 = $Arg1
    $a2 = $Arg2
    if (-not $a1) {
        $nf = @($cliUnbound | Where-Object { -not ([string]$_).StartsWith("-") } | Select-Object -First 1)
        if ($nf.Count -gt 0) { $a1 = [string]$nf[0] }
    }
    if (-not $a2) {
        $fl = @($cliUnbound | Where-Object { ([string]$_).StartsWith("-") } | Select-Object -First 1)
        if ($fl.Count -gt 0) { $a2 = [string]$fl[0] }
    }
    $mode = $Arg1
    if (-not $mode -and $cliUnbound.Count -ge 1) { $mode = [string]$cliUnbound[0] }

    switch -Regex ($effectiveCommand.ToLower()) {
        "^(version|--version|-v)$" { Write-Host ("ssht v" + $script:Version); return }
        "^(help|--help|-h)$" { Show-Usage; return }
        "^list$" {
            Ensure-Data
            if ($mode -eq "--known") { List-KnownCli }
            elseif ($mode -eq "--all") { List-AllCli }
            else { List-SavedCli }
            return
        }
        "^clean$" { Ensure-Data; exit (Clean-Cli $a1 $a2) }
        "^connect$" { Ensure-Data; exit (Connect-Cli $a1) }
        "^deps$" { Install-Deps $mode | Out-Null; return }
        "^update$" { Update-Ssht $mode; return }
        "^uninstall$" { Uninstall-Ssht }
    }
    if ($effectiveCommand.StartsWith("-")) {
        Err ("未知参数: " + $effectiveCommand); Show-Usage; exit 2
    }
    # 直接以别名为命令：ssht <别名>
    Ensure-Data
    $aliasIdx = Get-SavedIndexByName $effectiveCommand
    if ($aliasIdx -ge 0) { exit (Connect-Cli $effectiveCommand) }
    Err ("未找到已保存主机: " + $effectiveCommand)
    Info "用 ssht list 查看可用名称。"
    exit 1
}

Main-Menu
