# ssht · SSH 工具箱

[![Version](https://img.shields.io/badge/version-v1.1.1-2f81f7?style=flat-square)](https://github.com/Hui40/ssh-tool)
[![Platform](https://img.shields.io/badge/platform-Termux%20%7C%20Linux%20%7C%20Windows-3fb950?style=flat-square)](#支持平台)
[![License](https://img.shields.io/badge/license-MIT-blue?style=flat-square)](LICENSE)

**一句话：把 SSH 连接变成“选编号”的工具箱。** 保存常用服务器，输入编号就能连；自动处理主机密钥变化，支持密码保存、密钥登录、`known_hosts` 和 `config` 管理。Termux（手机）、Linux、Windows 三端使用同一套思路，数据格式也互通。

> 适合第一次用 SSH 的小白：不用记一长串参数，也不用每次翻笔记找 IP、端口和用户名。
>
> 仅建议连接**你自己的服务器**。保存的密码是 base64 编码（不是加密），更安全的方式始终是 SSH 密钥。

## 支持平台

| 平台 | 环境 | 运行方式 | 安装脚本 |
|------|------|----------|----------|
| Termux（Android） | 建议 F-Droid / GitHub 版 | Bash | `install.sh` |
| Linux（Debian / Ubuntu / Alpine 等） | 常见发行版 | Bash | `install.sh` |
| Windows 10 / 11 | 系统自带 OpenSSH 客户端 | PowerShell 5.1+ / 7+ | `install.ps1` |

## 快速开始

**Termux / Linux**（Termux 先执行 `pkg install -y curl`）：

```bash
curl -fsSL https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
source ~/.bashrc   # 或关掉终端重新打开
ssht
```

**Windows**（PowerShell）：

```powershell
powershell -ExecutionPolicy Bypass -Command "iwr -UseBasicParsing https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.ps1 -OutFile $env:TEMP\ssht_install.ps1; & $env:TEMP\ssht_install.ps1"
ssht
```

装好后直接看「3. 第一次使用」，跟着做即可；详细安装步骤在「2. 安装」。

---

## 1. 认识 ssht

### 1.1 v1.1.1 功能一览

**主机管理**

- 保存主机：别名、主机/IP、端口、用户名，写入本地主机库。
- 编号直连：连接列表里输入数字即可连接。
- 别名直连：`ssht <别名>`，不用进菜单。
- 新增后立即连接：保存完成会问“现在连接这台主机？”。
- 手动连接：临时输入地址连接，连接前可选择保存为常用主机。
- 粘贴整条命令：新增/手动连接时可以直接粘贴 `ssh -p 2222 root@1.2.3.4` 这类命令，自动拆出主机、端口、用户。
- 编辑主机：名称、主机、端口、用户、密码在同一页修改。
- 筛选、排序、最近使用：按关键词筛选；按“最近 / 名称 / 原始”排序。
- 常用主机 `h`：直接看最近连过的服务器，输入编号再连。

**连接体验**

- 连接失败分类恢复：认证失败、端口拒绝、域名解析、网络超时、算法过旧、主机密钥变化，分别给出下一步操作。
- 主机密钥变化：显示服务器新指纹，确认后才清理旧缓存并重连；取消则保留旧缓存。
- 主机密钥策略：`accept-new`（默认）/ `ask` / `strict` 三档。
- 连接超时与保活：可设置 `ConnectTimeout`、`ServerAliveInterval`、`ServerAliveCountMax`。

**SSH 管理**

- 生成 SSH 密钥（ed25519 推荐，也支持 rsa）。
- 配置免密登录（复制公钥到服务器，并尝试验证）。
- 清理 / 查看 `known_hosts` 缓存。
- 管理 `~/.ssh/config`：查看、编辑、新增 Host 块、删除 Host 块、语法校验。
- `~/.ssh` 权限检查与修复（Linux / Termux）。
- 操作日志查看。

**设置与维护**

- 默认端口、默认用户名。
- 连接超时、保活间隔、保活次数。
- 主机密钥策略、颜色 / ASCII 外观。
- 依赖检查与安装。
- 自更新：版本比较、`--check` 只检查、更新前保留 `.bak` 备份。
- 关于、卸载。

**密码保存**

- Linux / Termux：保存密码后用 `sshpass` 自动填充。
- Windows：保存密码后用 PuTTY 的 `plink.exe` 自动填充。
- Linux / Termux 的密码库权限为 600；Windows 依赖用户目录 ACL。仍然建议优先使用密钥登录。

### 1.2 这个版本还没有什么

v1.1.1 专注于“连接与管理”，以下功能**尚未实现**，计划在 **v1.2** 提供：

- `run`（远程执行命令）
- SSH 隧道 / 端口转发
- `scp` / `sftp` 文件传输
- `test`（连接测试）
- `tmux` / `mosh` 会话保持

所以当前不要期待 `ssht run`、`ssht tunnel`、`ssht scp` 之类的命令；这些在 v1.1.1 里不存在。手机切后台断线的问题，v1.1.1 也还没有内置的 tmux/mosh 方案（见 FAQ）。

---

## 2. 安装

安装前准备：能联网、有 `curl` 或 `wget`。Linux / Termux 需要 Bash（Termux 自带，Alpine 需另装）。

### 2.1 Termux（Android）分步安装

**第 1 步：安装 Termux**

建议从 **F-Droid** 或 Termux 官方 GitHub Releases 安装。应用商店里的旧版 Termux 可能无法正常使用软件源。

**第 2 步：更新软件源**

```bash
pkg update -y && pkg upgrade -y
```

**第 3 步：安装 curl**

```bash
pkg install -y curl
```

**第 4 步：运行安装脚本**

```bash
curl -fsSL https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
```

如果网络访问 GitHub 困难，也可以把仓库下载到手机后，在仓库目录执行：

```bash
bash install.sh
```

**第 5 步：让 `ssht` 命令生效**

```bash
source ~/.bashrc
```

或者直接关掉 Termux 再重新打开。

**第 6 步：启动**

```bash
ssht
```

安装脚本会把 `ssht` 放到 Termux 的 `$PREFIX/bin`，这个目录通常已经在 PATH 里。若提示 `ssht: command not found`，执行：

```bash
export PATH="$PREFIX/bin:$PATH"
```

再运行 `ssht`；想永久生效可把上面这行加入 `~/.bashrc`。

**可选：安装时顺带装依赖**

```bash
curl -fsSL https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash -s -- --deps
```

> `-s -- --deps` 的意思是把 `--deps` 传给安装脚本。依赖包括 `openssh`、`sshpass`、`curl`、`coreutils` 等；也可以在装好后进入「设置与关于 → 依赖检查/安装」。

### 2.2 Linux（Debian / Ubuntu）

**第 1 步：安装 curl（如已安装可跳过）**

```bash
sudo apt update
sudo apt install -y curl
```

**第 2 步：运行安装脚本**

```bash
curl -fsSL https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
```

**第 3 步：让命令生效**

```bash
source ~/.bashrc
```

或者重新登录 / 重开终端。

**第 4 步：启动**

```bash
ssht
```

### 2.3 Linux（Alpine）

Alpine 默认没有 Bash，需要先装：

```bash
apk update
apk add bash curl
curl -fsSL https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
source ~/.bashrc
ssht
```

### 2.4 Linux 安装到哪里？root 与普通用户的区别

安装脚本按下面的顺序选择目录：

| 运行身份 / 环境 | 安装路径 |
|-----------------|----------|
| Termux | `$PREFIX/bin/ssht` |
| root | `/usr/local/bin/ssht` |
| 普通用户 | `~/.local/bin/ssht` |

普通用户安装到 `~/.local/bin` 时，如果这个目录不在 PATH 中，安装脚本会提示。可执行：

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
```

在仓库目录里也可以直接安装：

```bash
bash install.sh
# 或安装完成后自动检查依赖
bash install.sh --deps
```

### 2.5 Windows（PowerShell 版）

Windows 10/11 自带 OpenSSH 客户端，**不需要 WSL，也不需要 Git Bash**。

**第 1 步：确认 OpenSSH 客户端存在**

在 PowerShell 中执行：

```powershell
ssh -V
```

能显示版本即可。若提示找不到命令，进入「设置 → 应用 → 可选功能 → 添加功能」，安装 **OpenSSH 客户端**；也可以在管理员 PowerShell 中执行：

```powershell
Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0
```

**第 2 步：下载并执行安装器（推荐）**

```powershell
powershell -ExecutionPolicy Bypass -Command "iwr -UseBasicParsing https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.ps1 -OutFile $env:TEMP\ssht_install.ps1; & $env:TEMP\ssht_install.ps1"
```

这种“先保存文件、再执行”的方式在 PowerShell 5.1 和 7 下都最稳。

也可以下载仓库后，在仓库目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

**第 3 步：重开终端**

安装器会把文件放到 `%USERPROFILE%\bin`（例如 `C:\Users\你的用户名\bin`），并把该目录加入**当前用户**的 PATH。请关闭当前 PowerShell，重新打开一个终端。

**第 4 步：启动**

```powershell
ssht
```

安装器会生成两个文件：

- `ssht.ps1`：主程序。
- `ssht.cmd`：启动包装器，自动选择 `pwsh`（PowerShell 7）或 `powershell`（5.1）。PowerShell 脚本不能像 `.exe` 一样直接在 cmd 里执行，所以需要这个 `.cmd` 入口；在 PowerShell 里直接输入 `ssht` 也可以。

**关于密码自动填充（plink）**

Windows 下保存密码后，需要 PuTTY 的 `plink.exe` 才能自动填入密码：

- 第一次用密码连接时，脚本会提示自动下载安装（PuTTY 官方，约 1MB）。
- 也可以进入「设置与关于 → 依赖检查/安装」安装。
- 或者手动执行：`winget install PuTTY.PuTTY`。
- 脚本自动下载的 `plink.exe` 会放在 `%USERPROFILE%\bin`，并记录归属，卸载时只删这一份，不动你自己安装的 PuTTY。

> 更推荐使用密钥登录。`plink -pw` 会把密码放在进程命令行里，本机其他有权限的进程可能看到（详见“数据与安全”）。

**安装器可选参数**

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Deps
powershell -ExecutionPolicy Bypass -File .\install.ps1 -NoPath
```

- `-Deps`：安装完成后检查依赖。
- `-NoPath`：不修改用户 PATH（需要自己把 `%USERPROFILE%\bin` 加进去）。

### 2.6 升级与重装

**只检查有没有新版本**

```bash
ssht update --check
```

**检查并安装**

```bash
ssht update
```

脚本会下载最新版本、做语法校验、比较版本号，确认后更新，并在原脚本旁保留备份：

```text
/usr/local/bin/ssht.bak
# 或
~/.local/bin/ssht.bak
```

**跳过确认直接更新**

```bash
ssht update --yes
```

**Windows**

```powershell
ssht update --check
ssht update
```

v1.1.1 的 Windows 版与 Bash 版对齐：更新前比较版本、校验脚本，并保留 `ssht.ps1.bak`。

**重装**

重新执行对应平台的安装命令即可。重装不会删除 `~/.ssh` 下的主机库、密码库和设置；但如果安装位置变化，请用 `ssht list` 确认数据仍在。

---

## 3. 第一次使用（小白教程）

这一节假设你刚刚装好 `ssht`，还没有保存过任何服务器。

### 3.1 打开主菜单

在终端输入：

```bash
ssht
```

会看到类似下面的界面（具体宽度随终端变化）：

```text
 ssht ─────────────────────────────── v1.1.1 · 0 台主机 · 密钥策略: accept-new
  1  连接服务器
  2  SSH 管理
  3  设置与关于
  h  常用主机
  0  退出
 ────────────────────────────────────────────────────────────
 [1-3] 进入  [h] 常用主机  [0] 退出  [?] 帮助
 请选择 [1-3/h/0]:
```

主菜单常用按键如下：

- `1` 连接服务器：进入主机列表。
- `2` SSH 管理：密钥、免密登录、`known_hosts`、`config`、权限、日志。
- `3` 设置与关于：默认值、超时、策略、外观、依赖、更新、卸载。
- `h` 常用主机：最近连接过的服务器。
- `0` 退出。

先按 `1`，进入连接列表。

### 3.2 新增第一台主机

第一次进入时列表是空的，会提示：

```text
  还没有保存的主机

   n  新增第一台
   m  临时连接（不保存）
```

按 `n` 开始新增，按提示逐项填写：

```text
别名(如 我的小鸡): 我的服务器
主机/IP（可粘贴 ssh 命令）: 192.168.1.10
端口[22]:
用户名[root]:
登录密码（回车跳过，不显示）:
```

每个字段的含义：

| 字段 | 说明 | 示例 |
|------|------|------|
| 别名 | 只存在你本机，用来认人；不能包含 `\|` 或换行 | `我的小鸡`、`公司测试机` |
| 主机/IP | 域名或 IP；这里**可以直接粘贴整条 ssh 命令** | `example.com`、`192.168.1.10` |
| 端口 | SSH 端口，默认 22；直接回车用默认值 | `22`、`2222` |
| 用户名 | 登录用户，默认 `root`；直接回车用默认值 | `root`、`ubuntu` |
| 登录密码 | 可选；输入时不显示。不需要保存就按回车跳过 | 你的密码 |

**可以直接粘贴的形式：**

```text
ssh root@192.168.1.10
ssh -p 2222 root@192.168.1.10
root@192.168.1.10:2222
ssh://root@192.168.1.10:2222
```

脚本会自动拆出主机、端口和用户名。后面的“端口”“用户名”提示会带出解析结果，直接回车接受即可。

**别名重复时**：会提示已存在，并询问是否覆盖。若新地址/端口/用户和旧值不同，旧密码会被清除，避免把密码发到错误的主机。

保存成功后会看到：

```text
[成功] 已保存主机 我的服务器
现在连接这台主机？ [Y/n]:
```

直接回车即可连接；输入 `n` 再回车表示先不连接。

### 3.3 第一次连接会发生什么

1. 终端显示连接目标，例如 `root@192.168.1.10:22`。
2. OpenSSH 会处理主机密钥：默认策略 `accept-new` 会自动接受首次出现的新主机；`ask` 会询问；`strict` 只接受已缓存的密钥。
3. 然后要求输入密码（如果没保存密码），或由 `sshpass` / `plink` 自动填入。
4. 登录成功后，你就进入服务器的 Shell；输入 `exit` 或按 `Ctrl+D` 返回 ssht。

主机密钥是服务器的“身份证”。首次连接时接受它，之后如果它变了，ssht 会专门提示（见 3.4）。

### 3.4 连接失败怎么办

ssht 会把常见错误分成几类，并给出下一步菜单，不需要自己背 SSH 报错。

#### 权限拒绝（Permission denied）

看到类似：

```text
Permission denied (publickey,password).
```

说明用户名、密码或密钥不对。菜单会提供：

```text
  认证失败，下一步：
   1  重试
   2  重新输入密码并保存
   3  本次手动输入（不保存密码）
   4  配置免密登录（推荐）
   5  编辑这台主机
   0  返回
```

建议：

- 先确认用户名是否正确（`root` 还是 `ubuntu` 等）。
- 密码错就选 `2` 重新输入。
- 如果服务器只允许密钥登录，选 `4` 配置免密登录。

#### 端口拒绝（Connection refused）

```text
ssh: connect to host x.x.x.x port 22: Connection refused
```

说明网络能到主机，但该端口没有 SSH 服务，或服务没启动。菜单提供“重试 / 编辑主机地址或端口”。

检查：

- 端口是不是写错了（很多服务器改成 2222 等）。
- 服务器上 `sshd` 是否运行。
- 云服务器的安全组 / 防火墙是否放行该端口。

#### 连接超时 / 网络不可达

```text
Connection timed out
No route to host
Network is unreachable
```

说明请求没有到达服务器。检查：

- IP / 域名是否正确。
- 本机网络是否正常。
- 云服务器安全组、路由器防火墙是否放行。
- 服务器是否关机。

可以在「设置与关于 → 连接超时与保活」把 `ConnectTimeout` 调大一些（例如 30 秒）再试。

#### 域名解析失败

```text
Could not resolve hostname ...
```

说明域名找不到。检查拼写、DNS、以及是否需要先连 VPN。

#### 服务器算法较旧

```text
no matching host key type
no matching key exchange method
```

新版 OpenSSH 默认禁用了一些旧算法。菜单会问是否“使用兼容算法重试”。只有在**确认服务器可信**时才选：

```text
   1  重试
   2  使用兼容算法重试（仅确认服务器可信时）
   0  返回
```

兼容模式只是本次连接临时加上 `ssh-rsa` 相关选项，不会永久降低全局安全性。

#### 主机密钥变化

如果看到：

```text
REMOTE HOST IDENTIFICATION HAS CHANGED
Host key verification failed
```

说明服务器出示的密钥和本地缓存不一致。ssht 会显示新指纹，并询问是否信任：

```text
  新指纹: SHA256:xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
  服务器: root@192.168.1.10:22
确认信任新密钥并重连？ [y/N]:
```

**先通过可信渠道核对指纹**（云服务商控制台、服务器本机 `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`、机房面板等）。确认无误再输入 `y`；不确定就回车取消，旧缓存会保留。

若策略是 `strict`，ssht 不会自动清理，只会提示你手动处理。

### 3.5 强烈建议：改用密钥登录

密码保存方便，但 base64 不是加密。长期使用建议配置密钥：

1. 主菜单按 `2` 进入「SSH 管理」。
2. 按 `1`「生成 SSH 密钥」。
   - 类型直接回车用推荐的 `ed25519`。
   - 注释/邮箱可留空。
   - 输出文件默认 `~/.ssh/id_ed25519`。
   - `ssh-keygen` 会问口令（passphrase）：可以留空，也可以设置一个口令更安全。
3. 生成成功后会显示公钥内容，并询问是否现在配置免密登录。
4. 按 `2`「配置免密登录」，选择刚保存的主机（或按 `m` 手动输入地址）。
5. 脚本会复制公钥到服务器，并尝试验证免密登录。

之后连接同一台服务器就不再需要密码。Windows 版使用系统 `ssh.exe` 和 `authorized_keys` 方式完成同样的操作。

---

## 4. 日常使用

### 4.1 主菜单

```text
  1  连接服务器
  2  SSH 管理
  3  设置与关于
  h  常用主机
  0  退出
```

| 按键 | 作用 |
|------|------|
| `1` | 打开连接列表 |
| `2` | 打开 SSH 管理 |
| `3` | 打开设置与关于 |
| `h` | 查看常用主机（最近使用） |
| `0` | 退出 ssht |
| `?` | 显示帮助 |

> **输入方式**：所有菜单都是先输入编号或字母，再按回车确认。不会按一下就执行；输错了可以用退格键修改。

主菜单标题右侧会显示版本、主机数量和当前主机密钥策略。

### 4.2 连接列表

进入 `1` 后，会看到已保存的主机：

```text
 连接服务器 ──────────────────────────── 共 3 台 · 排序: 最近
  1  我的服务器       root@192.168.1.10:22    [密码]
  2  公司测试机       ubuntu@test.example.com:2222
  3  家里 NAS         admin@192.168.1.20:22
 ────────────────────────────────────────────────────────────
 [数字] 连接  [n] 新增  [m] 临时  [e] 编辑  [d] 删除  [f] 筛选  [s] 排序  [?] 帮助  [0] 返回
 请选择 [1-3/n/m/e/d/f/s/0]:
```

按键说明：

| 按键 | 作用 |
|------|------|
| 数字 | 连接对应编号的主机 |
| `n` | 新增主机；主机栏可以粘贴整条 `ssh` 命令 |
| `m` | 临时连接，不保存；连接前可以选择保存为常用主机 |
| `e` | 编辑主机（名称 / 地址 / 端口 / 用户 / 密码） |
| `d` | 删除主机（若该地址没有其它别名共用，会同时删除保存密码和最近记录） |
| `f` | 按关键词筛选：别名、主机、用户名都参与匹配 |
| `c` | 清除筛选（有筛选时出现） |
| `s` | 切换排序：最近 → 名称 → 原始 → 最近 |
| `?` | 帮助 |
| `0` | 返回主菜单 |

**排序含义：**

- **最近**：按最近连接时间从新到旧。
- **名称**：按别名排序。
- **原始**：按主机库中的保存顺序。

**筛选**：按 `f` 输入关键词，例如 `test`、`192.168`、`ubuntu`，列表只显示匹配项。再按 `f` 输入新的关键词，按 `c` 清除。

**`[密码]` 标记**：表示这台主机保存了密码。是否能用它自动登录，还取决于 `sshpass`（Windows 是 `plink`）是否安装。

### 4.3 编辑主机

在连接列表按 `e`，输入要编辑的编号，会进入字段页：

```text
 编辑主机 · 我的服务器 ────────────────────────────
  1  名称   我的服务器
  2  主机   192.168.1.10
  3  端口   22
  4  用户   root
  5  密码   [已保存]
  0  保存并返回
 ────────────────────────────────────────────────
 [1-5] 修改  [0] 保存  [?] 帮助
 请选择 [1-5/0]:
```

规则：

- 按 `1` 到 `5` 修改对应字段；提示里会显示当前值。
- **直接回车 = 保留原值**，不会清空。
- 密码字段特殊：
  - 直接回车：保持原密码不变。
  - 输入 `-`：清除已保存密码。
  - 输入其它内容：覆盖为新密码。
- 修改了**主机、端口或用户名**后，如果旧地址没有其它别名共用，旧密码会自动清除（防止把密码发到别的主机），保存时会问是否为新地址设置密码。
- 名称不能和其它主机重复，也不能包含 `|` 或换行。
- 按 `0` 保存并返回；保存后会问“现在连接？”，直接回车连接，输入 `n` 跳过。

### 4.4 常用主机 `h`

主菜单按 `h`，会显示最近连接过的服务器（最多 10 台）：

```text
 常用主机 ──────────────────────────── 最近使用
  1  我的服务器
      root@192.168.1.10:22  [密码]
  2  公司测试机
      ubuntu@test.example.com:2222
 ────────────────────────────────────────────────
 [数字] 连接  [c] 清空记录  [?] 帮助  [0] 返回
```

- 输入数字直接连接。
- `c` 清空最近记录（会先确认）。
- 每次发起连接都会记录；最近记录文件最多保留 20 条，菜单显示最近 10 条。
- 如果最近记录里的服务器已经被删除，仍然可以临时连接；列表里会显示“未命名”，连接时按“手动”处理。

### 4.5 设置与关于

主菜单按 `3`：

```text
 设置与关于 ──────────────────────────── v1.1.1
  1  默认端口 / 用户名
  2  连接超时与保活
  3  主机密钥策略          accept-new
  4  外观（颜色 / ASCII）
  5  依赖检查 / 安装
  6  检查更新
  7  操作日志
  8  关于 ssht
  9  卸载 ssht
  0  返回
```

#### 1）默认端口 / 用户名

新增主机、手动连接时使用的默认值：

- 默认端口：22。
- 默认用户名：root。

如果常用的是 `ubuntu@...` 或非 22 端口，可以在这里改掉，之后新增主机直接回车即可。

#### 2）连接超时与保活

| 项目 | 默认 | 含义 |
|------|------|------|
| `ConnectTimeout` | 10 秒 | 建立 TCP 连接最多等多久；`0` 表示不设置 |
| `ServerAliveInterval` | 30 秒 | 每隔多少秒向服务器发一次保活探测；`0` 表示关闭 |
| `ServerAliveCountMax` | 3 | 连续多少次探测无响应后断开 |

网络慢或跨国线路可以把超时调大；手机网络不稳可适当减小保活间隔。

#### 3）主机密钥策略

| 策略 | 行为 | 适合谁 |
|------|------|--------|
| `accept-new`（默认） | 首次连接自动接受新主机；密钥变化时仍然报错并询问 | 大多数用户 |
| `ask` | 首次连接也询问是否接受 | 想每次遇到新密钥都确认的人 |
| `strict` | 只接受已缓存的密钥；变化时拒绝，不自动清理 | 安全要求高的环境 |

注意：`strict` 下即使你确认“信任新密钥”，ssht 也不会自动删除旧缓存，需要到「SSH 管理 → 清理 known_hosts 缓存」手动处理。

#### 4）外观

- 颜色：`auto`（跟随终端）/ `on` / `off`。
- ASCII 分隔符：`auto` / `on` / `off`。旧终端或中文对齐异常时，可以切到 `on`，用 `-` 代替 `─`。

#### 5）依赖检查 / 安装

检测并安装缺失命令：

- Linux / Termux：`ssh`、`ssh-keygen`、`sshpass`、`ssh-copy-id`、`curl`、`base64`。
- Windows：`ssh`、`ssh-keygen`、`plink`（PuTTY）。

脚本会自动识别包管理器（Termux `pkg`、Alpine `apk`、Debian/Ubuntu `apt`、Fedora `dnf/yum`、Arch `pacman`），确认后安装。

#### 6）检查更新

等同于命令行 `ssht update`：下载最新脚本、校验语法、比较版本，确认后更新并保留 `.bak`。

#### 7）操作日志

查看最近 50 条操作记录，包括连接、保存主机、删除主机、清理缓存、更新等。日志只记录动作，不记录密码。

#### 8）关于 ssht

显示版本、平台、数据目录、各个数据文件路径、默认端口/用户、当前主机密钥策略。排查问题时先来这里看路径。

#### 9）卸载 ssht

删除脚本本体和本工具自己的数据文件。会二次确认，需要输入 `yes`。详见 FAQ。

### 4.6 SSH 管理

主菜单按 `2`：

```text
 SSH 管理 ──────────────────────────── 密钥 · 缓存 · 配置
  密钥与凭据
   1  生成 SSH 密钥
   2  配置免密登录
  主机与缓存
   3  清理 known_hosts 缓存
   4  查看 known_hosts
   5  管理 SSH 配置
  维护
   6  ~/.ssh 权限检查
   7  操作日志
   0  返回
```

#### 1）生成 SSH 密钥

- 类型：`ed25519`（推荐）或 `rsa`。
- 注释/邮箱：可留空。
- 输出文件：默认 `~/.ssh/id_ed25519`（rsa 则为 `~/.ssh/id_rsa`）。
- 文件已存在时会询问是否覆盖。
- 生成后会显示公钥内容，并可直接进入“配置免密登录”。

#### 2）配置免密登录

- 选择一台已保存主机，或按 `m` 手动输入主机/IP、端口、用户名。
- 自动选择 `~/.ssh/*.pub` 公钥；有多个时会让你选。
- 优先使用 `ssh-copy-id`；系统没有该命令时，自动改用向 `authorized_keys` 追加的方式。
- 如果保存了密码并且装了 `sshpass`，会用它完成复制。
- 最后会尝试用该密钥做一次免密验证，并告诉你是否成功。
- Windows 版使用 `ssh.exe` 完成复制和验证，不使用 `ssh-copy-id`。

#### 3）清理 known_hosts 缓存

列出 `known_hosts` 中的主机，同一主机的多条记录合并显示：

```text
  1  我的服务器
        192.168.1.10 · 2 条
        ssh-ed25519, ssh-rsa
  2  公司测试机
        test.example.com · 1 条
        ssh-ed25519
```

按键：

- 数字：删除该主机的缓存。
- `all`：清空全部缓存（会再次确认）。
- `f`：按关键词筛选。
- `c`：清除筛选。
- `0`：返回。

说明：

- 带端口的记录会按 `[主机]:端口` 形式合并识别。
- 哈希主机名（`|1|...`）无法还原真实 IP，但仍可按编号精确删除。
- Windows 版会把 OpenSSH `known_hosts` 和 PuTTY 注册表中的主机密钥缓存合并成一行；删除时两种缓存一起清理。

#### 4）查看 known_hosts

带行号显示 `known_hosts` 的全部内容，并统计行数。适合排查“某台主机到底缓存了什么”。

#### 5）管理 SSH 配置

子菜单：

```text
 1) 查看配置
 2) 编辑配置
 3) 新增 Host 配置块
 4) 删除 Host 配置块
 5) 校验配置语法
 0) 返回
```

- 查看：带行号显示 `~/.ssh/config`。
- 编辑：Linux/Termux 使用 `$EDITOR`，否则依次尝试 `nano`、`vi`、`vim`；Windows 使用 `$EDITOR` 或记事本。
- 新增 Host 块：输入别名、HostName、User、Port、IdentityFile，自动追加到 `config`。
- 删除 Host 块：列出所有 `Host` 别名，按编号删除整个块。
- 校验：执行 `ssh -G -F ~/.ssh/config` 检查语法。

#### 6）~/.ssh 权限检查

- **Linux / Termux**：检查 `~/.ssh` 是否为 700，`known_hosts`、`config`、`ssht_hosts`、`ssht_pass` 是否为 600；不符合会尝试自动修复并提示。
- **Windows**：Windows 没有 POSIX 的 `chmod 600` 概念，ssht 不会修改权限，只显示提示：文件位于当前用户目录，能否被其他账户读取取决于 Windows 用户目录的访问控制（ACL）。请确保只有你本人能访问 `%USERPROFILE%\.ssh`。

#### 7）操作日志

与「设置与关于 → 操作日志」相同，查看最近 50 条。

---

## 5. 命令行用法

ssht 既可以进菜单，也可以直接在命令行执行。Windows 下通过 `ssht.cmd` 使用同样的命令。

| 命令 | 作用 | 示例 |
|------|------|------|
| `ssht` | 进入交互菜单 | `ssht` |
| `ssht <别名>` | 直接连接已保存主机（等同 `connect`） | `ssht 我的服务器` |
| `ssht connect <名称>` | 连接已保存主机 | `ssht connect 我的服务器` |
| `ssht list` | 列出已保存的主机 | `ssht list` |
| `ssht list --known` | 列出 `known_hosts` 中的主机 | `ssht list --known` |
| `ssht list --all` | 同时列出已保存主机和 `known_hosts` | `ssht list --all` |
| `ssht clean <host>` | 删除某主机的 `known_hosts` 缓存 | `ssht clean 192.168.1.10` |
| `ssht clean all --yes` | 清空全部 `known_hosts` 缓存 | `ssht clean all --yes` |
| `ssht deps` | 检查依赖 | `ssht deps` |
| `ssht deps --yes` | 检查并直接安装缺失依赖 | `ssht deps --yes` |
| `ssht update --check` | 只检查更新，不安装 | `ssht update --check` |
| `ssht update` | 检查并安装更新（会确认） | `ssht update` |
| `ssht update --yes` | 跳过确认直接更新 | `ssht update --yes` |
| `ssht uninstall` | 卸载 ssht | `ssht uninstall` |
| `ssht version` | 显示版本 | `ssht version` |
| `ssht help` | 显示帮助 | `ssht help` |

**常用示例**

```bash
# 日常最常用：直接连别名
ssht 我的服务器

# 看看本机保存了哪些服务器
ssht list

# 服务器重装后，清掉旧的主机密钥缓存
ssht clean 192.168.1.10

# 新机器装好后，一次性补齐依赖
ssht deps --yes

# 先看有没有新版本，再决定是否更新
ssht update --check
ssht update
```

说明：

- `ssht list` 默认列出**已保存的主机**；`--known` 才列 `known_hosts`，`--all` 两者都列。
- `ssht clean <host>` 里的 `<host>` 是主机名/IP（`known_hosts` 中的主机），不是别名。
- `ssht clean all --yes` 必须带 `--yes`，防止误清空。
- 别名不要和内置子命令同名（`list`、`connect`、`clean`、`deps`、`update`、`uninstall`、`version`、`help`），否则会按内置命令处理。
- 交互菜单里的动作会记录日志；命令行连接也会记录。
- Windows 下 `ssht <别名>`、`list --known`、`list --all` 等与 Bash 版保持一致。

---

## 6. 数据与安全

### 6.1 数据放在哪里

| 平台 | 数据目录 |
|------|----------|
| Termux | `~/.ssh/`（即 `$HOME/.ssh`） |
| Linux | `~/.ssh/` |
| Windows | `%USERPROFILE%\.ssh\`（如 `C:\Users\你的用户名\.ssh`） |

### 6.2 文件说明

| 文件 | 内容 | 格式 |
|------|------|------|
| `ssht_hosts` | 保存的主机 | `别名\|主机\|端口\|用户` |
| `ssht_pass` | 保存的密码 | `主机\|端口\|用户\|base64(密码)` |
| `ssht.conf` | 设置 | `key=value` |
| `ssht_recent` | 最近使用 | `时间戳\|主机\|端口\|用户` |
| `ssht.log` | 操作日志 | `时间<TAB>操作`（只记动作，不记密码） |
| `ssht_plink_owner` | Windows 专用 | 脚本自动安装的 `plink.exe` 路径，用于卸载时精确清理 |

示例：

```text
# ssht_hosts
我的服务器|192.168.1.10|22|root
公司测试机|test.example.com|2222|ubuntu

# ssht_pass
192.168.1.10|22|root|cGFzc3dvcmQ=

# ssht_recent
1765500000|192.168.1.10|22|root

# ssht.conf
# ssht settings v1
default_port=22
default_user=root
connect_timeout=10
server_alive_interval=30
server_alive_count_max=3
hostkey_policy=accept-new
color=auto
ascii=auto
```

### 6.3 权限

- Linux / Termux：`~/.ssh` 为 `700`；`ssht_hosts`、`ssht_pass`、`ssht.conf`、`ssht_recent` 会设为 `600`。`ssht.log` 的实际权限取决于系统 umask（通常为 644），但 `~/.ssh` 的 700 权限仍限制其他用户进入。
- Windows：没有 POSIX 权限位，文件继承当前用户目录的 ACL；ssht 不执行 `chmod`。请确保 `%USERPROFILE%\.ssh` 只有你本人可访问。
- 菜单「SSH 管理 → `~/.ssh` 权限检查」可以检查和修复 Linux/Termux 的权限。

### 6.4 密码是 base64，不是加密

`ssht_pass` 里的密码只做了 base64 编码：

```text
cGFzc3dvcmQ=  ->  password
```

任何能读取该文件的人都可以还原。因此：

- 不要把 `ssht_pass` 发到聊天工具、网盘、代码仓库。
- 不要在共享账号、多人共用的机器上保存密码。
- **优先使用 SSH 密钥**。密钥可以设置口令，私钥文件也能单独保护。
- 如果怀疑密码泄露，先在服务器上改密码，再在 ssht 里更新或清除。

### 6.5 Windows 上 plink 的额外注意

Windows 版保存密码后，会用 `plink.exe -pw <密码>` 启动连接。`-pw` 会把密码放在进程命令行中，本机有权限查看进程列表的用户可能看到。因此：

- 个人电脑、单人使用问题不大。
- 多人共用电脑、服务器跳板机环境，建议改用密钥。
- 脚本自动下载的 plink 只用于 ssht，不会修改系统全局配置。

### 6.6 主机密钥策略

- 首次连接一台新服务器时，客户端会记住它的主机密钥。
- 以后密钥变化，可能意味着服务器重装、换 IP、换密钥，也可能是中间人攻击。
- ssht 默认 `accept-new`：新主机自动接受，**变化时一定提示**并显示新指纹。
- 确认前请通过可信渠道核对指纹；不确定就取消。
- 主机密钥变化、ssht 自动清理旧缓存前，会在 `known_hosts` 同目录留一份备份，例如：

```text
~/.ssh/known_hosts.ssht.20261211235959.bak
```

### 6.7 跨平台迁移数据

v1.1.1 **没有** `export` / `import` 命令。需要换设备时，手动复制这几个文件：

- `ssht_hosts`
- `ssht_pass`
- `ssht.conf`
- `ssht_recent`（可选，只是最近记录）
- `ssht.log`（可选）

步骤：

1. 在旧设备找到 `~/.ssh`（Windows 是 `%USERPROFILE%\.ssh`）。
2. 复制上面几个 `ssht_*` 文件到新设备的 `~/.ssh`。
3. 确认文件权限：Linux/Termux 执行 `chmod 600 ~/.ssh/ssht_*`。
4. 运行 `ssht list` 检查主机是否出现。

注意：

- `known_hosts` 可以不迁移。它记录的是“这台客户端信任哪些服务器密钥”，换设备后让新设备重新确认一次更稳妥。
- SSH 私钥（`id_ed25519` 等）是否迁移取决于你；迁移时要格外小心，私钥泄露风险更高。
- 数据文件建议保持 **UTF-8 无 BOM、LF 换行**。Bash 版对 BOM 和 CRLF 做了兼容，但统一格式最省事。
- 从更早的 `sshlist` 版本升级时，首次运行会自动把 `sshlist_hosts`、`sshlist_pass` 复制为 `ssht_hosts`、`ssht_pass`。

---

## 7. 平台差异

| 项目 | Linux / Termux | Windows |
|------|----------------|---------|
| 主程序 | `ssht`（Bash） | `ssht.ps1` + `ssht.cmd`（PowerShell） |
| 安装目录 | Termux `$PREFIX/bin`；root `/usr/local/bin`；普通用户 `~/.local/bin` | `%USERPROFILE%\bin` |
| 依赖 | `ssh`、`ssh-keygen`、`base64`；`sshpass` 可选 | 系统 OpenSSH（`ssh.exe`、`ssh-keygen.exe`）；`plink.exe` 可选 |
| 密码自动填充 | `sshpass` | PuTTY `plink.exe` |
| 密码缺失时 | 提示安装 `sshpass`，本次改为手动输入 | 提示自动下载 plink；也可 `winget install PuTTY.PuTTY` |
| `known_hosts` | `~/.ssh/known_hosts` | `%USERPROFILE%\.ssh\known_hosts` |
| 主机密钥缓存清理 | 只处理 OpenSSH `known_hosts` | 合并 OpenSSH `known_hosts` 与 PuTTY 注册表 `HKCU\Software\SimonTatham\PuTTY\SshHostKeys`，一次删除两种 |
| 权限检查 | 检查并修复 `700/600` | 不适用；显示提示，依赖用户目录 ACL |
| 配置编辑 | `$EDITOR` / `nano` / `vi` / `vim` | `$EDITOR` / 记事本 |
| 密码命令行可见性 | `sshpass -e` 通过环境变量传递，不在参数里 | `plink -pw` 在进程命令行中可见 |
| 数据目录 | `~/.ssh` | `%USERPROFILE%\.ssh` |
| 卸载 | 删除脚本和 `ssht_*` 数据；保留密钥、`config`、`known_hosts` | 同上；另外只删除脚本自己下载的 plink，不动你安装的 PuTTY |
| 编码要求 | UTF-8 无 BOM，LF | `ssht.ps1` 必须 UTF-8 with BOM；`install.ps1` 必须纯 ASCII 无 BOM |

---

## 8. 常见问题 FAQ

### 8.1 保存了密码，为什么连接时还要手输？

先看连接列表里这台主机是否有 `[密码]` 标记。

**Linux / Termux**

```bash
command -v sshpass
```

没有输出就是没装。安装：

```bash
# Debian / Ubuntu
sudo apt install -y sshpass

# Termux
pkg install -y sshpass

# 或者让 ssht 自动处理
ssht deps --yes
```

**Windows**

需要 `plink.exe`：

- 菜单「设置与关于 → 依赖检查/安装」会自动检测并提示下载。
- 或 `winget install PuTTY.PuTTY`。
- 检查 `%USERPROFILE%\bin\plink.exe` 是否存在，并重开终端让 PATH 生效。
- 如果之前改过主机地址/端口/用户名，旧密码会被清除，需要重新保存。

如果 `sshpass` / `plink` 已安装但仍不自动填：

- 确认密码库里的主机、端口、用户名与当前主机完全一致。
- 确认服务器允许密码登录（有些服务器只允许密钥）。
- 密码本身可能已过期，编辑主机重新输入。

### 8.2 Windows 下中文乱码怎么办？

原因通常是编码不匹配。按顺序检查：

1. **`ssht.ps1` 必须是 UTF-8 with BOM**。Windows PowerShell 5.1 读取无 BOM 的 UTF-8 时可能按 ANSI/GBK 解释，导致中文乱码甚至语法错误。用官方 `install.ps1` 安装会自动补 BOM。
2. **`install.ps1` 必须是纯 ASCII、无 BOM**。它是安装入口，必须在任何编码环境下都能运行。
3. 终端编码设为 UTF-8：

```powershell
chcp 65001
```

4. 优先使用 Windows Terminal + PowerShell 7（`pwsh`）；旧版控制台对 UTF-8 和中文宽度支持较差。
5. 换一个支持中文的等宽字体（如 Cascadia Mono、Sarasa Mono SC）。
6. 不要把 `ssht.ps1` 用记事本另存为 ANSI/GBK；需要编辑时选择“UTF-8 with BOM”。

### 8.3 提示主机密钥变化，能不能直接删缓存？

先别急。主机密钥变化有三种常见原因：

- 服务器重装了系统。
- 服务器换了 IP 或 SSH 主机密钥。
- 有人中间人攻击。

正确做法：

1. 通过云服务商控制台、机房面板、服务器本机等可信渠道获取新指纹。
2. 和 ssht 显示的新指纹对比。
3. 一致：输入 `y` 信任并重连。
4. 不一致或无法确认：取消，先排查网络和服务器。

也可以手动清理：

```bash
ssht clean 192.168.1.10
# 或清空全部（谨慎）
ssht clean all --yes
```

或在菜单「SSH 管理 → 清理 known_hosts 缓存」按编号删除。Linux / Termux 版清理前会保留 `known_hosts.ssht.*.bak` 备份。

### 8.4 连接总是超时怎么办？

1. 在「设置与关于 → 连接超时与保活」把 `ConnectTimeout` 调大，例如 30 秒。
2. 确认端口正确，云服务器安全组 / 防火墙已放行。
3. 确认服务器没有关机、IP 没变。
4. 在本机直接试：

```bash
ssh -v -p 22 root@你的服务器
```

`-v` 会打印详细过程，能看到卡在“解析域名”“TCP 连接”还是“认证”阶段。

5. 如果是手机网络，尝试切换 Wi-Fi / 移动数据，排除运营商限制。

### 8.5 手机切到后台就断线？

这是 Android 的网络与进程管理导致的，不一定是 ssht 的问题。

v1.1.1 **没有内置 tmux / mosh**，计划在 v1.2 提供会话保持能力。当前可以：

- 在 Termux 中执行 `termux-wake-lock`，减少后台被挂起。
- 尽量让 Termux 保持前台，或关闭电池优化。
- 在服务器上手动运行 `tmux` 或 `screen`，断线后重新连接再 `tmux attach`。这需要服务器已安装 tmux，ssht 只是帮你连上去，不负责管理会话。
- 网络切换（Wi-Fi ↔ 移动数据）时 SSH 通常会断，重新连接即可。

### 8.6 如何卸载？会保留什么？

菜单：「设置与关于 → `9` 卸载 ssht」，或命令行：

```bash
ssht uninstall
```

会删除：

- 脚本本体（在标准安装目录时）。
- `ssht_hosts`、`ssht_pass`、`ssht.conf`、`ssht_recent`、`ssht.log`。
- Windows 上，如果 `plink.exe` 是脚本自动下载的，也会删除（通过 `ssht_plink_owner` 标记识别）。

会保留：

- `known_hosts`。
- `~/.ssh` 下的 SSH 密钥。
- `~/.ssh/config`。
- 你自己安装的 PuTTY / plink。

如果脚本不在标准安装目录，ssht 不会自动删除脚本文件，只提示你手动删除。卸载需要二次确认，输入 `yes` 才会执行。

### 8.7 如何更新？更新坏了怎么回滚？

检查：

```bash
ssht update --check
```

更新：

```bash
ssht update
```

更新前会下载到临时文件并做语法校验，校验失败不会覆盖现有版本。成功更新前会把旧脚本备份为同目录的 `.bak`：

```text
/usr/local/bin/ssht.bak
~/.local/bin/ssht.bak
```

回滚：

```bash
cp ~/.local/bin/ssht.bak ~/.local/bin/ssht
chmod +x ~/.local/bin/ssht
```

Windows：

```powershell
Copy-Item "$env:USERPROFILE\bin\ssht.ps1.bak" "$env:USERPROFILE\bin\ssht.ps1" -Force
```

更新只替换脚本，不动 `ssht_hosts`、`ssht_pass`、`ssht.conf` 等数据文件。

### 8.8 为什么 `ssht run` / `ssht scp` 不能用？

因为 v1.1.1 还没有这些功能。当前版本只有连接、主机库、密钥、`known_hosts`、`config`、设置和更新。`run`、隧道、`scp`、`sftp`、`test`、`tmux`、`mosh` 计划在 v1.2 提供。现在需要传文件时，请直接使用系统的 `scp` / `sftp` 命令。

### 8.9 能连接 Windows 服务器吗？

可以。ssht 只是调用 OpenSSH 客户端，目标服务器是 Linux、Unix 还是 Windows OpenSSH 都可以，只要对方开启了 SSH 服务。密码保存和密钥登录的逻辑与目标系统无关。

---

## 9. 更新日志

### v1.1.1

- **菜单输入改为回车确认**：所有菜单、子菜单、故障恢复菜单不再“按一下键立即执行”。输入编号或字母后按回车才继续，输错可以直接退格修改。Termux / Linux 与 Windows 版同步。

### v1.1.0

#### 新增

- **全新主菜单**：`1 连接服务器` / `2 SSH 管理` / `3 设置与关于` / `h 常用主机` / `0 退出`。
- **主机库增强**
  - `ssht <别名>` 直接连接。
  - 新增主机后可立即连接。
  - 手动连接后可选择保存为常用主机。
  - 新增/手动连接支持粘贴整条 `ssh` 命令。
  - 编辑主机合并为单页：名称、主机、端口、用户、密码。
  - 连接列表支持关键词筛选、三种排序（最近 / 名称 / 原始）。
  - 新增最近使用记录 `ssht_recent`。
  - 新增常用主机菜单 `h`。
- **连接失败分类恢复**：认证、端口拒绝、域名解析、网络超时、算法过旧、主机密钥变化，分别提供恢复菜单。
- **主机密钥变化处理**：显示新指纹、确认后清理旧缓存并重连；取消保留旧缓存；自动清理前备份 `known_hosts`（Bash 与 Windows 版都会）。
- **主机密钥策略**：`accept-new` / `ask` / `strict`。
- **设置与关于**
  - 默认端口 / 用户名。
  - `ConnectTimeout`、`ServerAliveInterval`、`ServerAliveCountMax`。
  - 外观（颜色、ASCII 分隔符）。
  - 依赖检查/安装、检查更新、操作日志、关于、卸载集中到一个菜单。
- **SSH 管理重组**：生成密钥、配置免密登录、清理/查看 `known_hosts`、管理 `config`、权限检查、日志。
- **自更新增强**：版本号比较、`--check` 只检查、更新保留 `.bak` 备份。
- **Windows v1.1.0 对齐**：菜单、设置、主机筛选/排序/最近使用、更新检查等与 Bash 版保持一致；保留并增强 PuTTY 主机密钥缓存管理。

#### 调整

- `ssht list` 默认列出**已保存的主机**；`--known` 列 `known_hosts`，`--all` 两者都列。
- 主菜单标题显示版本、主机数量、当前主机密钥策略。
- 主机密钥变化时不再静默处理，必须先确认新指纹。
- 编辑主机修改地址后自动清除旧密码（若该地址没有其它别名共用），避免密码错发。
- 密码保存提示更明确：base64 不是加密，建议使用密钥。
- 依赖检查覆盖 `sshpass`、`ssh-copy-id`、`curl`、`base64`，并按发行版选择包名。
- 卸载时同时清理 `ssht.conf`、`ssht_recent`；Windows 仅删除脚本自己安装的 plink。

---

## 10. 开发者注意

如果你要修改或发布这个项目，请遵守下面几条，避免 Windows 中文乱码和跨平台数据损坏。

### 10.1 编码要求

| 文件 | 编码 | 换行 | 说明 |
|------|------|------|------|
| `ssht.ps1` | **UTF-8 with BOM** | CRLF | Windows PowerShell 5.1 需要 BOM 才能正确读取中文；无 BOM 可能乱码或解析失败 |
| `install.ps1` | **纯 ASCII，无 BOM** | CRLF | 安装入口必须最稳；任何编码环境下都能执行 |
| `ssht` | UTF-8 无 BOM | LF | Bash 脚本 |
| `install.sh` | UTF-8 无 BOM | LF | Bash 安装器 |
| `README.md` | UTF-8 无 BOM | LF / CRLF 均可 | 文档 |
| 数据文件（`ssht_hosts`、`ssht_pass`、`ssht.conf`、`ssht_recent`、`ssht.log`） | UTF-8 无 BOM | LF | 字段用 `\|` 分隔；不要写入 BOM 或 CRLF |

说明：

- `install.ps1` 如果带 BOM，在某些 PowerShell/下载组合下会出现解析问题，所以必须纯 ASCII。
- `ssht.ps1` 如果无 BOM，PowerShell 5.1 可能按本地 ANSI 代码页读取中文，表现为乱码或语法错误。
- Bash 版对数据文件中的 BOM 和 `\r` 做了兼容处理，但新写入的数据应保持干净格式。

### 10.2 版本号同步

发布新版本时，至少同步以下位置：

1. `ssht` 顶部的 `VERSION="x.y.z"`。
2. `ssht.ps1` 中的 `$script:Version = "x.y.z"`。
3. 文件头注释里的版本说明。
4. `README.md` 的版本徽章、标题和更新日志。
5. `ssht version`、`ssht help` 输出（自动读取变量，但要实际运行确认）。

### 10.3 修改后的自检

Bash：

```bash
bash -n ssht
./ssht version
./ssht help
```

PowerShell：

```powershell
$tok = $null; $errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(".\ssht.ps1", [ref]$tok, [ref]$errs)
$errs
.\ssht.ps1 version
```

安装器：

```bash
bash -n install.sh
```

```powershell
[void][System.Management.Automation.Language.Parser]::ParseFile(".\install.ps1", [ref]$null, [ref]$null)
```

### 10.4 兼容性约定

- Bash 版需要 Bash 4+；Termux、Debian/Ubuntu、Alpine 的 Bash 均可。
- Windows 版支持 Windows PowerShell 5.1 与 PowerShell 7+。
- 不要依赖 `chmod` 在 Windows 上生效；权限相关逻辑要按平台分支。
- Windows 清理 `known_hosts` 时要同时考虑 OpenSSH 文件和 PuTTY 注册表。
- 数据文件字段分隔符是 `|`；别名、主机、用户名中禁止出现 `|`，写入前要校验。
- 密码只做 base64 编码，不要把它误称为“加密”。
- 新增功能时同步更新 `ssht help` 与 README，避免文档与实现不一致。
- v1.1.1 不要提前宣传 `run`、隧道、`scp`、`sftp`、`test`、`tmux`、`mosh`；这些属于 v1.2 计划。

---

## License

[MIT](LICENSE) © 2026 Hui40
