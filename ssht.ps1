#requires -version 5.1
<#
  ssht.ps1 - SSH 工具箱 (Windows / PowerShell 版)  v1.0.3
  仓库: https://github.com/Hui40/ssh-tool

  支持 Windows PowerShell 5.1 与 PowerShell 7+。
  依赖 Windows 自带的 OpenSSH 客户端（ssh.exe / ssh-keygen.exe）。
  密码自动填充需要 PuTTY 的 plink.exe（可选）；更推荐使用密钥登录。

  用法:
    ssht                    进入交互菜单
    ssht connect <名称>     直连已保存的主机
    ssht clean <host>       删除某主机的 known_hosts 缓存
    ssht clean all --yes    清空全部 known_hosts 缓存
    ssht list               列出 known_hosts 中的主机
    ssht deps               检查/安装依赖
    ssht update             从 GitHub 更新
    ssht uninstall          卸载（只删自豪数据）
    ssht version | help
#>
param(
    [string]$Command = "",
    [string]$Arg1 = "",
    [string]$Arg2 = ""
)

$ErrorActionPreference = "Continue"
# 尽量让中文在 Windows 控制台正确显示
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$script:Version = "1.0.3"
$script:RepoRaw = "https://raw.githubusercontent.com/Hui40/ssh-tool/main"
$script:PlinkUrl64 = "https://the.earth.li/~sgtatham/putty/latest/w64/plink.exe"
$script:PlinkUrl32 = "https://the.earth.li/~sgtatham/putty/latest/w32/plink.exe"

$script:UserHome = if ($HOME) { $HOME } elseif ($env:USERPROFILE) { $env:USERPROFILE } else { $env:HOME }
$script:SshDir    = Join-Path $script:UserHome ".ssh"
$script:KnownHosts = Join-Path $script:SshDir "known_hosts"
$script:Config     = Join-Path $script:SshDir "config"
$script:HostsDb    = Join-Path $script:SshDir "ssht_hosts"
$script:PassDb     = Join-Path $script:SshDir "ssht_pass"
$script:LogFile    = Join-Path $script:SshDir "ssht.log"
$script:PuTTYHostKeysPath = "HKCU:\Software\SimonTatham\PuTTY\SshHostKeys"

$script:IsWin = ($PSVersionTable.PSEdition -eq "Desktop") -or ($PSVersionTable.OS -like "*Windows*")

# ---------------- 输出 / 交互 ----------------
function Info([string]$m) { Write-Host "[信息] $m" -ForegroundColor Cyan }
function Ok([string]$m)   { Write-Host "[成功] $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "[警告] $m" -ForegroundColor Yellow }
function Err([string]$m)  { Write-Host "[错误] $m" -ForegroundColor Red }

function Test-Tty { return (-not [Console]::IsInputRedirected) }
function Pause-UntilEnter { if (Test-Tty) { [void](Read-Host "按回车键继续...") } }
function Confirm-Action([string]$prompt) {
    $a = $null
    try { $a = Read-Host "$prompt [y/N]" } catch { }
    if ($null -eq $a) { return $false }
    return ($a -match '^(?i)y(es)?$')
}
function Get-Width {
    try { $w = $Host.UI.RawUI.WindowSize.Width; if ($w -and $w -ge 40) { return $w } } catch {}
    return 80
}
function Line([int]$w) { "-" * ([Math]::Max(20, $w)) }

function Ensure-SshDir {
    if (-not (Test-Path -LiteralPath $script:SshDir)) {
        New-Item -ItemType Directory -Path $script:SshDir -Force | Out-Null
    }
}
function Write-Log([string]$m) {
    try {
        Ensure-SshDir
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Add-Content -LiteralPath $script:LogFile -Value ("{0}`t{1}" -f $ts, $m) -Encoding UTF8
    } catch {}
}
function Ensure-Data {
    Ensure-SshDir
    $oldHosts = Join-Path $script:SshDir "sshlist_hosts"
    $oldPass  = Join-Path $script:SshDir "sshlist_pass"
    if (-not (Test-Path $script:HostsDb) -and (Test-Path $oldHosts)) {
        Copy-Item -LiteralPath $oldHosts -Destination $script:HostsDb -Force
        Info "已迁移旧主机库 sshlist_hosts -> ssht_hosts"
    }
    if (-not (Test-Path $script:PassDb) -and (Test-Path $oldPass)) {
        Copy-Item -LiteralPath $oldPass -Destination $script:PassDb -Force
        Info "已迁移旧密码库 sshlist_pass -> ssht_pass"
    }
}

# ---------------- 依赖 / 可执行文件 ----------------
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
            try { Ensure-SshDir; Set-Content -LiteralPath (Join-Path $script:SshDir "ssht_plink_owner") -Value $dest -Encoding UTF8 } catch {}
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
    Write-Host "===== 依赖检查 / 安装 =====" -ForegroundColor White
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

# ---------------- 主机库 ----------------
function Get-SavedHosts {
    $list = @()
    if (-not (Test-Path -LiteralPath $script:HostsDb)) { return ,$list }
    foreach ($line in Get-Content -LiteralPath $script:HostsDb) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line.StartsWith("#")) { continue }
        $p = $line.Split("|")
        if ($p.Count -lt 2) { continue }
        $port = if ($p.Count -ge 3 -and $p[2]) { $p[2] } else { "22" }
        $user = if ($p.Count -ge 4) { $p[3] } else { "" }
        $list += [pscustomobject]@{ Name = $p[0]; Host = $p[1]; Port = $port; User = $user }
    }
    return ,$list
}
function Save-SavedHosts($list) {
    Ensure-SshDir
    $lines = @()
    foreach ($h in $list) { $lines += ("{0}|{1}|{2}|{3}" -f $h.Name, $h.Host, $h.Port, $h.User) }
    Set-Content -LiteralPath $script:HostsDb -Value $lines -Encoding UTF8
}
function Resolve-HostName([string]$token, [bool]$exactOnly = $false) {
    if ($token -like "|1|*") { return "" }
    $hHost = $token; $hPort = "22"
    if ($token -match '^\[(.+)\]:(\d+)$') { $hHost = $matches[1]; $hPort = $matches[2] }
    $list = Get-SavedHosts
    $exact = @($list | Where-Object { $_.Host -eq $hHost -and $_.Port -eq $hPort })
    if ($exact.Count -ge 1) { return $exact[0].Name }
    if ($exactOnly) { return "" }
    $byHost = @($list | Where-Object { $_.Host -eq $hHost })
    if ($byHost.Count -eq 1) { return $byHost[0].Name }
    return ""
}

# ---------------- 密码库 ----------------
function ConvertTo-B64([string]$s) { return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
function ConvertFrom-B64([string]$s) { try { return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s)) } catch { return "" } }
function Get-StoredPassword([string]$hostName, [string]$port, [string]$user) {
    if (-not (Test-Path -LiteralPath $script:PassDb)) { return $null }
    foreach ($line in Get-Content -LiteralPath $script:PassDb) {
        $p = $line.Split("|")
        if ($p.Count -lt 4) { continue }
        if ($p[0] -eq $hostName -and $p[1] -eq $port -and $p[2] -eq $user) { return (ConvertFrom-B64 $p[3]) }
    }
    return $null
}
function Save-StoredPassword([string]$hostName, [string]$port, [string]$user, [string]$pw) {
    Ensure-SshDir
    $kept = @()
    if (Test-Path -LiteralPath $script:PassDb) {
        foreach ($line in Get-Content -LiteralPath $script:PassDb) {
            $p = $line.Split("|")
            if ($p.Count -lt 4) { continue }
            if ($p[0] -eq $hostName -and $p[1] -eq $port -and $p[2] -eq $user) { continue }
            $kept += $line
        }
    }
    if ($pw) { $kept += ("{0}|{1}|{2}|{3}" -f $hostName, $port, $user, (ConvertTo-B64 $pw)) }
    Set-Content -LiteralPath $script:PassDb -Value $kept -Encoding UTF8
}
function Clear-StoredPassword([string]$hostName, [string]$port, [string]$user) { Save-StoredPassword $hostName $port $user "" }
function Has-StoredPassword([string]$hostName, [string]$port, [string]$user) { return [bool](Get-StoredPassword $hostName $port $user) }

# ---------------- known_hosts ----------------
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
    Set-Content -LiteralPath $script:KnownHosts -Value $out -Encoding ASCII
    return $true
}

# ---------------- PuTTY / plink 主机密钥缓存 ----------------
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
        Warn "可以使用菜单「清理 known_hosts 缓存」手动删除旧缓存后重试。"
        return $false
    }
    Warn ("检测到 {0} 的主机密钥已变化（来源: {1}）。" -f $hostName, $source)
    $fingerprint = $newKey.Fingerprint
    if (-not $fingerprint -and $newKey.PublicKey) {
        $blob = [Convert]::FromBase64String($newKey.PublicKey)
        $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($blob)
        $fingerprint = "SHA256:" + [Convert]::ToBase64String($hash).TrimEnd('=')
    }
    Write-Host ("  新指纹: {0}" -f $fingerprint) -ForegroundColor Yellow
    Write-Host ("  服务器地址: {0}:{1}" -f $hostName, $port) -ForegroundColor DarkGray
    if (-not (Confirm-Action "确认信任新密钥并重连？")) {
        Info "已取消，旧密钥缓存保留。"
        return $false
    }
    return $newKey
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

# ---------------- 清理 known_hosts 菜单 ----------------
function Show-CleanMenu {
    $filter = ""
    while ($true) {
        Clear-Host
        Write-Host "===== 清理 known_hosts 缓存 =====" -ForegroundColor White
        $rows = @(Get-CleanCacheRows $filter)
        $allRows = @(Get-CleanCacheRows "")
        if ($allRows.Count -eq 0) {
            Info "known_hosts 和 PuTTY 缓存均为空或不存在，无需清理。"; Pause-UntilEnter; return
        }
        if ($filter) { Write-Host ("当前筛选: " + $filter) -ForegroundColor Cyan }
        if ($rows.Count -eq 0) {
            Info "没有匹配的主机。"
        } else {
            $w = Get-Width
            Write-Host ("共 {0} 台主机" -f $rows.Count) -ForegroundColor White
            Write-Host (Line $w)
            for ($i = 0; $i -lt $rows.Count; $i++) {
                $row = $rows[$i]
                $title = if ($row.Alias) { $row.Alias } else { $row.Display }
                Write-Host ("  {0,2}  {1}" -f ($i + 1), $title)
                $detail = "{0} · {1} 条 · {2}" -f $row.Display, ($row.KnownCount + $row.PuttyCount), $row.Source
                Write-Host ("        {0}" -f $detail)
                Write-Host ("        {0}" -f $row.Types)
            }
            Write-Host (Line $w)
        }
        Write-Host "数字=删该主机  all=全删  f=筛选  c=清除  0=返回"
        $choice = Read-Host "请选择"
        switch -Regex ($choice) {
            "^0$" { return }
            "^(f|F)$" { $filter = Read-Host "输入筛选关键词(IP/域名，可部分匹配)"; break }
            "^(c|C)$" { $filter = ""; break }
            "^(all|ALL|99)$" {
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
                break
            }
            "^\d+$" {
                $idx = [int]$choice - 1
                if ($idx -lt 0 -or $idx -ge $rows.Count) { Warn "编号超出范围"; Pause-UntilEnter; break }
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
                break
            }
            default { Warn "无效输入：$choice"; Pause-UntilEnter; break }
        }
    }
}

function Show-KnownHosts {
    Clear-Host
    Write-Host "===== known_hosts 内容 =====" -ForegroundColor White
    if ((Test-Path -LiteralPath $script:KnownHosts) -and (Get-Item -LiteralPath $script:KnownHosts).Length -gt 0) {
        $i = 0
        foreach ($line in Get-Content -LiteralPath $script:KnownHosts) { $i++; "{0,4}  {1}" -f $i, $line }
        Write-Host ("`n共 {0} 行。" -f $i)
    } else { Info "known_hosts 为空或不存在。" }
}

# ---------------- 连接 ----------------
function Connect-Host([string]$name, [string]$hostName, [string]$port, [string]$user) {
    if (-not $hostName) { Err "主机为空"; return }
    $port = if ($port) { $port } else { "22" }
    $ssh = Find-Ssh
    if (-not $ssh) { Err "未找到 ssh。请到菜单 3 检查/安装依赖。"; Pause-UntilEnter; return }

    $target = if ($user) { "$user@$hostName" } else { $hostName }
    $pw = Get-StoredPassword $hostName $port $user

    if ($pw) {
        $plink = Find-Plink
        if (-not $plink -and $script:IsWin) {
            Warn "保存的密码需要 PuTTY 的 plink 才能自动填充。"
            if (Confirm-Action "现在自动下载安装 plink.exe（约 1MB，PuTTY 官方）？") { $plink = Install-Plink }
        }
        if ($plink) {
            $luser = if ($user) { $user } else { $env:USERNAME }
            Info ("连接 {0} -> {1}:{2}（plink 密码）" -f $name, $target, $port)
            Write-Log ("connect {0} -> {1}:{2} (plink)" -f $name, $target, $port)
            $probeOut = [IO.Path]::GetTempFileName()
            $probeErr = [IO.Path]::GetTempFileName()
            & $plink -batch -ssh -P $port -l $luser -pw $pw $hostName "exit" 2> $probeErr 1> $probeOut | Out-Null
            $rc = $LASTEXITCODE
            $probeText = ""
            if (Test-Path -LiteralPath $probeOut) { $probeText = Get-Content -LiteralPath $probeOut -Raw }
            if (Test-Path -LiteralPath $probeErr) { $probeText += "`n" + (Get-Content -LiteralPath $probeErr -Raw) }
            Remove-Item -LiteralPath $probeOut, $probeErr -ErrorAction SilentlyContinue
            if ($rc -ne 0 -and $probeText -match "host key|POTENTIAL SECURITY|identification has changed") {
                if (-not (Test-AnyHostKeyCached $hostName $port)) {
                    $newKey = Get-NewHostKey $hostName $port
                    Add-FirstHostKey $hostName $port $newKey
                    & $plink -ssh -P $port -l $luser -pw $pw $hostName
                    $rc = $LASTEXITCODE
                    Info ("退出码: {0}" -f $rc); Pause-UntilEnter; return
                }
                $newKey = Confirm-HostKeyChange $hostName $port "plink"
                if (-not $newKey) { Pause-UntilEnter; return }
                $retryKey = if ($newKey.PublicKey) { $newKey.PublicKey } else { $newKey.Fingerprint }
                & $plink -batch -ssh -P $port -l $luser -pw $pw -hostkey $retryKey $hostName "exit" 2>$null 1>$null | Out-Null
                $checkRc = $LASTEXITCODE
                if (-not $newKey.PublicKey) {
                    $newKey = Get-HostPublicKeyViaSsh $hostName $port $luser
                    if ($newKey) { $retryKey = $newKey.PublicKey }
                }
                $removed = Remove-OldHostKeyEntries $hostName $port
                if ($newKey.PublicKey) { Save-NewHostKey $hostName $port $newKey }
                Write-Log ("clean stale hostkey {0}:{1}; PuTTY entries={2}" -f $hostName, $port, $removed.PuttyRemoved)
                if ($checkRc -ne 0) {
                    Err "新密钥验证连接失败，旧缓存已清除，请重新连接。"
                    Pause-UntilEnter
                    return
                }
                Info "已确认新密钥，正在建立交互连接..."
                & $plink -ssh -P $port -l $luser -pw $pw -hostkey $retryKey $hostName
                $rc = $LASTEXITCODE
                if ($rc -eq 0) { Info "本次连接已使用新密钥，旧缓存已替换。" }
            } elseif ($rc -eq 0) {
                # 探测已成功；进入正常交互会话。
                & $plink -ssh -P $port -l $luser -pw $pw $hostName
                $rc = $LASTEXITCODE
            } else {
                if ($probeText) { Write-Host $probeText.Trim() -ForegroundColor DarkYellow }
            }
            Info ("退出码: {0}" -f $rc); Pause-UntilEnter; return
        } else {
            Warn "未安装 plink，改为普通连接（需手动输入密码）。也可在 菜单3 自动安装。"
        }
    }

    $errFile = [IO.Path]::GetTempFileName()
    $sshArgs = @("-o", "StrictHostKeyChecking=accept-new", "-p", $port, $target)
    Info ("连接 {0} -> {1}:{2}" -f $name, $target, $port)
    Write-Log ("connect {0} -> {1}:{2}" -f $name, $target, $port)
    & $ssh @sshArgs 2> $errFile
    $rc = $LASTEXITCODE
    $errText = ""
    if (Test-Path -LiteralPath $errFile) { $errText = (Get-Content -LiteralPath $errFile -Raw) }
    if ($rc -ne 0 -and $errText -match "REMOTE HOST IDENTIFICATION HAS CHANGED") {
        $newKey = Confirm-HostKeyChange $hostName $port "ssh"
        if (-not $newKey) {
            Err "已保留 known_hosts，连接中止。"
            Remove-Item -LiteralPath $errFile -ErrorAction SilentlyContinue
            Pause-UntilEnter
            return
        }
        $removed = Remove-OldHostKeyEntries $hostName $port
        if ($newKey.PublicKey) { Save-NewHostKey $hostName $port $newKey }
        Write-Log ("clean stale hostkey {0}:{1}; PuTTY entries={2}" -f $hostName, $port, $removed.PuttyRemoved)
        & $ssh @sshArgs 2> $errFile
        $rc = $LASTEXITCODE
    } elseif ($rc -ne 0 -and $errText -match "Host key verification failed") {
        if (Test-AnyHostKeyCached $hostName $port) {
            $newKey = Confirm-HostKeyChange $hostName $port "ssh"
            if (-not $newKey) {
                Err "已保留 known_hosts，连接中止。"
                Remove-Item -LiteralPath $errFile -ErrorAction SilentlyContinue
                Pause-UntilEnter
                return
            }
            $removed = Remove-OldHostKeyEntries $hostName $port
            if ($newKey.PublicKey) { Save-NewHostKey $hostName $port $newKey }
            Write-Log ("clean stale hostkey {0}:{1}; PuTTY entries={2}" -f $hostName, $port, $removed.PuttyRemoved)
        } else {
            $newKey = Get-NewHostKey $hostName $port
            Add-FirstHostKey $hostName $port $newKey
        }
        & $ssh @sshArgs 2> $errFile
        $rc = $LASTEXITCODE
    } elseif ($rc -ne 0 -and $errText) {
        Write-Host ("[ssh] " + $errText.Trim()) -ForegroundColor DarkYellow
    }
    Remove-Item -LiteralPath $errFile -ErrorAction SilentlyContinue
    Info ("ssh 退出码: {0}" -f $rc)
    Pause-UntilEnter
}

function Show-ConnectMenu {
    while ($true) {
        Clear-Host
        Write-Host "===== 连接服务器 =====" -ForegroundColor White
        $hosts = Get-SavedHosts
        if ($hosts.Count -eq 0) {
            Info "还没有保存的主机。"
        } else {
            $w = Get-Width
            Write-Host ("共 {0} 台已保存主机" -f $hosts.Count) -ForegroundColor White
            Write-Host (Line $w)
            for ($i = 0; $i -lt $hosts.Count; $i++) {
                $h = $hosts[$i]
                Write-Host ("  {0,2}  {1}" -f ($i + 1), $h.Name)
                $flag = ""
                if (Has-StoredPassword $h.Host $h.Port $h.User) { $flag = "  [已存密码]" }
                $userDisp = if ($h.User) { $h.User } else { "-" }
                Write-Host ("        {0}:{1}  {2}{3}" -f $h.Host, $h.Port, $userDisp, $flag)
            }
            Write-Host (Line $w)
        }
        Write-Host "数字=连接  n=新增  m=手动  p=密码"
        Write-Host "r=改名  d=删除  0=返回"
        $choice = Read-Host "请选择"
        switch -Regex ($choice) {
            "^0$" { return }
            "^(n|N)$" {
                $name = Read-Host "别名(如 我的小鸡)"
                $h = Read-Host "主机/IP"
                $p = Read-Host "端口[22]"
                $u = Read-Host "用户名[root]"
                $pw = Read-Host "登录密码(回车跳过，不显示)" -AsSecureString
                $plain = ""
                if ($pw.Length -gt 0) {
                    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($pw)
                    try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
                }
                if (-not $name -or -not $h) { Warn "别名和主机不能为空"; Pause-UntilEnter; continue }
                $port = if ($p) { $p } else { "22" }
                $user = if ($u) { $u } else { "root" }
                $list = Get-SavedHosts
                $existing = @($list | Where-Object { $_.Name -eq $name })
                if ($existing.Count -ge 1) {
                    Warn ("名称 '{0}' 已存在（{1}:{2}）" -f $name, $existing[0].Host, $existing[0].Port)
                    if (-not (Confirm-Action "用新信息覆盖这台主机？")) { Info "已取消。"; Pause-UntilEnter; continue }
                    $old = $existing[0]
                    if ($old.Host -ne $h -or $old.Port -ne $port -or $old.User -ne $user) { Clear-StoredPassword $old.Host $old.Port $old.User }
                    $newList = @($list | Where-Object { $_.Name -ne $name })
                    $newList += [pscustomobject]@{ Name = $name; Host = $h; Port = $port; User = $user }
                    Save-SavedHosts $newList
                } else {
                    $list += [pscustomobject]@{ Name = $name; Host = $h; Port = $port; User = $user }
                    Save-SavedHosts $list
                }
                if ($plain) {
                    Save-StoredPassword $h $port $user $plain
                    Warn "密码以 base64 明文存于 ssht_pass（仅本机可读）。Windows 上需 plink 才能自动填充，更安全的是密钥登录。"
                }
                Write-Log ("save host={0} {1}:{2}" -f $name, $h, $port)
                Ok ("已保存主机 {0}" -f $name); Pause-UntilEnter
            }
            "^(m|M)$" {
                $h = Read-Host "主机/IP"; $p = Read-Host "端口[22]"; $u = Read-Host "用户名[root]"
                if (-not $h) { continue }
                $port = if ($p) { $p } else { "22" }; $user = if ($u) { $u } else { "root" }
                Connect-Host "手动" $h $port $user
            }
            "^(p|P)$" {
                $list = Get-SavedHosts
                if ($list.Count -eq 0) { Warn "没有主机"; Pause-UntilEnter; continue }
                $num = Read-Host "要设置/清除密码的编号"
                if ($num -notmatch '^\d+$' -or [int]$num -lt 1 -or [int]$num -gt $list.Count) { Warn "编号无效"; Pause-UntilEnter; continue }
                $h = $list[[int]$num - 1]
                $pw = Read-Host "新密码（留空=清除）" -AsSecureString
                $plain = ""
                if ($pw.Length -gt 0) {
                    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($pw)
                    try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
                }
                if (-not $plain) { Clear-StoredPassword $h.Host $h.Port $h.User; Ok ("已清除 {0} 的密码" -f $h.Name) }
                else { Save-StoredPassword $h.Host $h.Port $h.User $plain; Ok ("已保存 {0} 的密码" -f $h.Name) }
                Pause-UntilEnter
            }
            "^(d|D)$" {
                $list = Get-SavedHosts
                if ($list.Count -eq 0) { Warn "没有可删除的主机"; Pause-UntilEnter; continue }
                $num = Read-Host "要删除的编号"
                if ($num -notmatch '^\d+$' -or [int]$num -lt 1 -or [int]$num -gt $list.Count) { Warn "编号无效"; Pause-UntilEnter; continue }
                $h = $list[[int]$num - 1]
                if (Confirm-Action ("删除主机 {0}（{1}:{2}）？" -f $h.Name, $h.Host, $h.Port)) {
                    $newList = @($list | Where-Object { $_.Name -ne $h.Name })
                    Save-SavedHosts $newList
                    Clear-StoredPassword $h.Host $h.Port $h.User
                    Write-Log ("delete host {0}" -f $h.Name); Ok ("已删除 {0}" -f $h.Name)
                }
                Pause-UntilEnter
            }
            "^(r|R)$" {
                $list = Get-SavedHosts
                if ($list.Count -eq 0) { Warn "没有可改名的主机"; Pause-UntilEnter; continue }
                $num = Read-Host "要改名的编号"
                if ($num -notmatch '^\d+$' -or [int]$num -lt 1 -or [int]$num -gt $list.Count) { Warn "编号无效"; Pause-UntilEnter; continue }
                $idx = [int]$num - 1
                $newName = Read-Host ("新名称（当前 {0}）" -f $list[$idx].Name)
                if (-not $newName) { Info "已取消。"; Pause-UntilEnter; continue }
                if (@($list | Where-Object { $_.Name -eq $newName }).Count -ge 1) { Warn "名称已被使用"; Pause-UntilEnter; continue }
                $old = $list[$idx].Name
                $list[$idx].Name = $newName
                Save-SavedHosts $list
                Write-Log ("rename {0} -> {1}" -f $old, $newName); Ok ("已重命名：{0} -> {1}" -f $old, $newName)
                Pause-UntilEnter
            }
            "^\d+$" {
                $list = Get-SavedHosts
                $idx = [int]$choice - 1
                if ($idx -ge 0 -and $idx -lt $list.Count) {
                    $h = $list[$idx]
                    Connect-Host $h.Name $h.Host $h.Port $h.User
                } else { Warn "编号超出范围"; Pause-UntilEnter }
            }
            default { Warn "无效输入"; Pause-UntilEnter }
        }
    }
}
# ---------------- 密钥 / 配置 / 其他 ----------------
function Copy-PublicKey {
    Clear-Host
    Write-Host "===== 复制公钥到服务器 =====" -ForegroundColor White
    $pub = Get-ChildItem -Path (Join-Path $script:SshDir "*.pub") -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $pub) { Warn "未找到公钥，请先生成 SSH 密钥。"; Pause-UntilEnter; return }
    Info ("使用公钥: " + $pub.FullName)
    $ssh = Find-Ssh
    if (-not $ssh) { Err "未找到 ssh"; Pause-UntilEnter; return }
    $h = Read-Host "目标主机/IP"; $p = Read-Host "端口[22]"; $u = Read-Host "用户名[root]"
    if (-not $h) { return }
    $port = if ($p) { $p } else { "22" }; $user = if ($u) { $u } else { "root" }
    $key = Get-Content -LiteralPath $pub.FullName -Raw
    $remote = 'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys'
    Write-Log ("copy-id {0} -> {1}@{2}:{3}" -f $pub.Name, $user, $h, $port)
    $key | & $ssh -p $port "$user@$h" $remote
    Info ("退出码: {0}" -f $LASTEXITCODE); Pause-UntilEnter
}

function Generate-Key {
    Clear-Host
    Write-Host "===== 生成 SSH 密钥 =====" -ForegroundColor White
    $sk = Find-Exe "ssh-keygen"
    if (-not $sk) { Err "未找到 ssh-keygen（菜单 3 安装依赖）。"; Pause-UntilEnter; return }
    $type = Read-Host "密钥类型 (ed25519/rsa) [ed25519]"; if (-not $type) { $type = "ed25519" }
    $comment = Read-Host "注释/邮箱"
    $out = Read-Host ("输出文件 [" + (Join-Path $script:SshDir ("id_" + $type)) + "]")
    if (-not $out) { $out = Join-Path $script:SshDir ("id_" + $type) }
    if (Test-Path -LiteralPath $out) { Warn "文件已存在: $out"; if (-not (Confirm-Action "覆盖现有密钥？")) { Info "已取消。"; Pause-UntilEnter; return } }
    Ensure-SshDir
    if ($comment) { & $sk -t $type -C $comment -f $out } else { & $sk -t $type -f $out }
    if ($LASTEXITCODE -eq 0) { Ok "密钥已生成。公钥内容："; Get-Content -LiteralPath ($out + ".pub") -ErrorAction SilentlyContinue; Write-Log ("generate key " + $type) }
    else { Err "密钥生成失败。" }
    Pause-UntilEnter
}

function Show-Config {
    Clear-Host
    Write-Host "===== SSH 配置文件 =====" -ForegroundColor White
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
    if ($rc -ne 0) { Err "配置语法可能有误:"; Get-Content -LiteralPath $errFile; Remove-Item $errFile -EA SilentlyContinue; return $false }
    Remove-Item $errFile -EA SilentlyContinue; Ok "配置语法校验通过。"; return $true
}
function Add-HostBlock {
    Clear-Host
    Write-Host "===== 新增 Host 配置块 =====" -ForegroundColor White
    $alias = Read-Host "Host 别名 (如 myserver)"; if (-not $alias) { Warn "别名不能为空"; Pause-UntilEnter; return }
    $hn = Read-Host "HostName (IP/域名)"; $u = Read-Host "User [root]"; $p = Read-Host "Port [22]"; $idf = Read-Host "IdentityFile [~/.ssh/id_ed25519]"
    if (-not $u) { $u = "root" }; if (-not $p) { $p = "22" }; if (-not $idf) { $idf = "~/.ssh/id_ed25519" }
    Ensure-SshDir
    $block = @("", ("Host {0}" -f $alias))
    if ($hn) { $block += ("    HostName {0}" -f $hn) }
    $block += ("    User {0}" -f $u); $block += ("    Port {0}" -f $p); $block += ("    IdentityFile {0}" -f $idf)
    Add-Content -LiteralPath $script:Config -Value $block -Encoding UTF8
    Ok ("已追加 Host {0} 配置块。" -f $alias); Test-ConfigSyntax | Out-Null; Pause-UntilEnter
}
function Remove-HostBlock {
    Clear-Host
    Write-Host "===== 删除 Host 配置块 =====" -ForegroundColor White
    if (-not (Test-Path -LiteralPath $script:Config)) { Info "配置不存在。"; Pause-UntilEnter; return }
    $lines = Get-Content -LiteralPath $script:Config
    $blocks = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*Host\s+(\S+)') { $blocks += [pscustomobject]@{ Line = $i; Alias = $matches[1] } }
    }
    if ($blocks.Count -eq 0) { Info "未找到 Host 配置块。"; Pause-UntilEnter; return }
    for ($i = 0; $i -lt $blocks.Count; $i++) { Write-Host ("  {0,2})  {1}  (第 {2} 行)" -f ($i + 1), $blocks[$i].Alias, ($blocks[$i].Line + 1)) }
    $num = Read-Host "要删除的编号 (0 取消)"
    if ($num -eq "0" -or -not $num) { return }
    if ($num -notmatch '^\d+$' -or [int]$num -lt 1 -or [int]$num -gt $blocks.Count) { Warn "编号无效"; Pause-UntilEnter; return }
    $start = $blocks[[int]$num - 1].Line
    $alias = $blocks[[int]$num - 1].Alias
    if (-not (Confirm-Action ("删除 Host {0} 配置块？" -f $alias))) { Info "已取消。"; Pause-UntilEnter; return }
    $end = $lines.Count
    for ($i = $start + 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*Host\s+') { $end = $i; break } }
    $newLines = @()
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($i -lt $start -or $i -ge $end) { $newLines += $lines[$i] } }
    Set-Content -LiteralPath $script:Config -Value $newLines -Encoding UTF8
    Ok ("已删除 Host {0}。" -f $alias); Test-ConfigSyntax | Out-Null; Pause-UntilEnter
}
function Edit-Config {
    Ensure-SshDir
    if (-not (Test-Path -LiteralPath $script:Config)) { New-Item -ItemType File -Path $script:Config -Force | Out-Null }
    $editor = $env:EDITOR
    if ($editor) { & $editor $script:Config }
    else { Start-Process notepad.exe -ArgumentList $script:Config -Wait }
    Test-ConfigSyntax | Out-Null; Pause-UntilEnter
}
function Show-ConfigMenu {
    while ($true) {
        Clear-Host
        Write-Host "===== SSH 配置管理 =====" -ForegroundColor White
        Write-Host " 1) 查看配置"; Write-Host " 2) 编辑配置"; Write-Host " 3) 新增 Host 配置块"
        Write-Host " 4) 删除 Host 配置块"; Write-Host " 5) 校验配置语法"; Write-Host " 0) 返回"
        $c = Read-Host "请选择"
        switch -Regex ($c) {
            "^1$" { Show-Config; Pause-UntilEnter }
            "^2$" { Edit-Config }
            "^3$" { Add-HostBlock }
            "^4$" { Remove-HostBlock }
            "^5$" { Clear-Host; Test-ConfigSyntax | Out-Null; Pause-UntilEnter }
            "^0$" { return }
            default { Warn "无效输入"; Pause-UntilEnter }
        }
    }
}
function Show-Log {
    Clear-Host
    Write-Host "===== 操作日志 (最近 50 条) =====" -ForegroundColor White
    if ((Test-Path -LiteralPath $script:LogFile) -and (Get-Item -LiteralPath $script:LogFile).Length -gt 0) { Get-Content -LiteralPath $script:LogFile -Tail 50 }
    else { Info "暂无日志。" }
}

function Update-Ssht {
    $url = "$script:RepoRaw/ssht.ps1"
    $self = $PSCommandPath
    $tmp = [IO.Path]::GetTempFileName() + ".ps1"
    try {
        Info ("从 {0} 获取最新版本..." -f $url)
        Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
        $null = [System.Management.Automation.Language.Parser]::ParseFile($tmp, [ref]$null, [ref]$null)
        Copy-Item -LiteralPath $tmp -Destination $self -Force
        Ok "更新完成，请重新运行 ssht。"; Write-Log "self-update"
    } catch { Err ("更新失败: " + $_.Exception.Message) }
    finally { Remove-Item -LiteralPath $tmp -EA SilentlyContinue }
    Pause-UntilEnter
}

function Uninstall-Ssht {
    Clear-Host
    Write-Host "===== 卸载 ssht =====" -ForegroundColor White
    $self = $PSCommandPath
    $dir = Split-Path -Parent $self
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
    Write-Host ("  - 操作日志 : " + $script:LogFile)
    if ($plinkOwned) { Write-Host ("  - 自装 plink: " + $plinkPath) }
    Write-Host ""
    Write-Host "以下内容会保留：known_hosts、~/.ssh 下的 SSH 密钥、config；你自己装的 PuTTY/plink 也不会动"
    if (-not (Confirm-Action "确认卸载 ssht？")) { Info "已取消。"; Pause-UntilEnter; return }
    $a = Read-Host "再次确认，输入 yes 执行卸载"
    if ($a -ne "yes") { Info "已取消。"; Pause-UntilEnter; return }
    foreach ($f in @($script:HostsDb, $script:PassDb, $script:LogFile)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -EA SilentlyContinue } }
    # 清理脚本自装的 plink（仅在确认属于本工具时）
    if ($plinkOwned) {
        Remove-Item -LiteralPath $plinkPath -Force -EA SilentlyContinue
        Write-Host ("已删除脚本自装的 plink: " + $plinkPath)
    }
    if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force -EA SilentlyContinue }
    # 删除脚本本体与 ssht.cmd（仅标准安装目录）
    $stdDirs = New-Object System.Collections.Generic.List[string]
    $stdDirs.Add((Join-Path $script:UserHome "bin"))
    if ($env:LOCALAPPDATA) { $stdDirs.Add((Join-Path $env:LOCALAPPDATA "ssht")) }
    $inStd = $false
    foreach ($sd in $stdDirs) { if ($dir -ieq $sd) { $inStd = $true } }
    if ($inStd) {
        Remove-Item -LiteralPath $self -Force -EA SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $dir "ssht.cmd") -Force -EA SilentlyContinue
        Write-Host ("已删除脚本目录内容: " + $dir)
    } else {
        Warn ("脚本不在标准安装目录，未自动删除: " + $self + "（请手动删除）")
    }
    Write-Host "卸载完成。"
    exit 0
}

# ---------------- CLI ----------------
function Clean-Cli([string]$target, [string]$force) {
    if (-not $target) { Err "用法: ssht clean <host> | ssht clean all --yes"; return }
    if ($target -eq "all") {
        if ($force -ne "--yes" -and $force -ne "-y") { Err "清空全部缓存需 --yes: ssht clean all --yes"; return }
        if (Test-Path -LiteralPath $script:KnownHosts) { Set-Content -LiteralPath $script:KnownHosts -Value @() -Encoding ASCII }
        Write-Log "CLI clean ALL"; Ok "已清空全部 known_hosts。"; return
    }
    $c = Get-HostTokenCount $target -withPortForms $true
    if ($c -eq 0) { Info ("known_hosts 中没有主机 {0} 的记录。" -f $target); return }
    Remove-KnownHostToken $target -withPortForms $true | Out-Null
    Write-Log ("CLI clean {0} count={1}" -f $target, $c); Ok ("已删除 {0} 的 {1} 条记录。" -f $target, $c)
}
function List-Cli {
    $arr = Build-HostArrays ""
    if ($arr.Order.Count -eq 0) { Write-Host "(known_hosts 为空)"; return }
    for ($i = 0; $i -lt $arr.Order.Count; $i++) {
        $h = $arr.Order[$i]; $nm = Resolve-HostName $h
        if ($nm) { Write-Host ("{0,3}  {1}" -f ($i + 1), $nm); Write-Host ("       {0} · {1} 条" -f (Format-HostDisplay $h), $arr.Counts[$h]); Write-Host ("       {0}" -f ($arr.Types[$h] -join ", ")) }
        else { Write-Host ("{0,3}  {1}" -f ($i + 1), (Format-HostDisplay $h)); Write-Host ("       {0} 条 · {1}" -f $arr.Counts[$h], ($arr.Types[$h] -join ", ")) }
    }
}
function Connect-Cli([string]$name) {
    if (-not $name) { Err "用法: ssht connect <已保存名称>"; return }
    $list = Get-SavedHosts
    $h = $list | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if (-not $h) { Err ("未找到名为 {0} 的已保存主机。" -f $name); return }
    Connect-Host $h.Name $h.Host $h.Port $h.User
}
function Show-Usage {
    @"
ssht v$($script:Version) - SSH 工具箱 (PowerShell / Windows)

用法:
  ssht                     进入交互式菜单
  ssht connect <名称>      连接已保存的主机
  ssht clean <host>        删除某主机的 known_hosts 缓存
  ssht clean all --yes     清空全部 known_hosts 缓存
  ssht list                列出 known_hosts 中的主机
  ssht deps                检查/安装依赖
  ssht update              从 GitHub 更新
  ssht uninstall           卸载（只删本工具自有数据）
  ssht version | help

说明:
  依赖 Windows 自带 OpenSSH（ssh.exe / ssh-keygen.exe）。
  自动登录密码需 PuTTY 的 plink.exe，可在「菜单 3 依赖检查」自动安装。
  更推荐使用 SSH 密钥。
"@
}

# ---------------- 菜单 ----------------
function Show-MainMenu {
    Clear-Host
    $w = Get-Width
    Write-Host (" ssht  v" + $script:Version) -ForegroundColor White
    Write-Host (Line $w)
    Write-Host "  1) 连接服务器"
    Write-Host "  2) 更多 SSH 操作"
    Write-Host "  3) 依赖检查/安装"
    Write-Host "  4) 卸载 ssht"
    Write-Host "  0) 退出"
    Write-Host (Line $w)
}
function Show-MoreMenu {
    while ($true) {
        Clear-Host
        $w = Get-Width
        Write-Host " 更多 SSH 操作" -ForegroundColor White
        Write-Host (Line $w)
        Write-Host "  1) 清理 known_hosts 缓存"
        Write-Host "  2) 查看 known_hosts"
        Write-Host "  3) 管理 SSH 配置"
        Write-Host "  4) 生成 SSH 密钥"
        Write-Host "  5) 复制公钥到服务器"
        Write-Host "  6) 查看操作日志"
        Write-Host "  7) 检查更新"
        Write-Host "  0) 返回"
        Write-Host (Line $w)
        $c = Read-Host "请选择"
        switch -Regex ($c) {
            "^1$" { Show-CleanMenu }
            "^2$" { Show-KnownHosts; Pause-UntilEnter }
            "^3$" { Show-ConfigMenu }
            "^4$" { Generate-Key }
            "^5$" { Copy-PublicKey }
            "^6$" { Show-Log; Pause-UntilEnter }
            "^7$" { Update-Ssht }
            "^0$" { return }
            default { Warn "无效输入"; Pause-UntilEnter }
        }
    }
}
function Main-Menu {
    Ensure-Data
    $miss = Get-MissingDeps
    if ($miss.Count -gt 0) {
        Warn ("缺少依赖: " + ($miss -join ", "))
        if (Confirm-Action "是否现在自动安装依赖？") { Install-Deps | Out-Null }
    }
    while ($true) {
        Show-MainMenu
        $c = Read-Host "请选择"
        switch -Regex ($c) {
            "^1$" { Show-ConnectMenu }
            "^2$" { Show-MoreMenu }
            "^3$" { Show-DepsMenu }
            "^4$" { Uninstall-Ssht }
            "^(0|q|Q)$" { Clear-Host; Ok "再见！"; return }
            default { Warn "无效输入：$c"; Pause-UntilEnter }
        }
    }
}

# ---------------- 入口 ----------------
switch -Regex ($Command) {
    "^$" { Main-Menu }
    "^(version|--version|-v)$" { Write-Host ("ssht v" + $script:Version) }
    "^(help|--help|-h)$" { Show-Usage }
    "^list$" { Ensure-Data; List-Cli }
    "^clean$" { Clean-Cli $Arg1 $Arg2 }
    "^connect$" { Ensure-Data; Connect-Cli $Arg1 }
    "^deps$" { Install-Deps $Arg1 | Out-Null }
    "^update$" { Update-Ssht }
    "^uninstall$" { Uninstall-Ssht }
    default { Err ("未知参数: " + $Command); Show-Usage }
}
