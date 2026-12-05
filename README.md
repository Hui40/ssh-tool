# ssht · SSH 工具箱

一个轻量的 SSH 连接与管理脚本：Linux/Termux 用 **Bash** 版，Windows 用 **PowerShell** 版。兼容 **Termux / Alpine / Debian / Ubuntu** 及 Windows 10/11。

日常只需要 `ssht` 一个命令：保存常用主机 → 编号直连，自动处理 `known_hosts` 主机密钥变化，支持密码自动填充、密钥登录、配置管理等。

> 仅建议在**自己的服务器**上使用。密码保存为 base64 明文（权限 600），更安全的方式是使用 SSH 密钥。

---

## 一键安装

**curl：**
```bash
curl -fsSL https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
```

**wget：**
```bash
wget -qO- https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
```

安装完成后运行：
```bash
ssht
```

> 安装脚本会把 `ssht` 放到 `$PREFIX/bin`（Termux）、`/usr/local/bin`（root）或 `~/.local/bin`（普通用户）。
> 想在安装时顺带装依赖：`curl -fsSL .../install.sh | bash -s -- --deps`

---

## Windows（PowerShell 版）

Windows 10/11 自带 OpenSSH 客户端，直接用 PowerShell 安装即可（无需 WSL / Git Bash）：

```powershell
powershell -ExecutionPolicy Bypass -Command "iwr -UseBasicParsing https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.ps1 -OutFile $env:TEMP\ssht_install.ps1; & $env:TEMP\ssht_install.ps1"
```

> 也可用 `... | iex` 直接执行（安装器为纯 ASCII，不会再有 BOM 报错）；但上面的「先存文件再执行」在各版本 PowerShell 下最稳。

或在仓库目录里执行：
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

安装后新开一个终端，运行 `ssht` 即可（安装器会生成 `ssht.cmd` 并把 `%USERPROFILE%\bin` 加入 PATH）。

> Windows 说明：
> - 依赖系统自带 `ssh.exe` / `ssh-keygen.exe`；缺失时可在「设置 → 应用 → 可选功能」安装 OpenSSH 客户端。
> - **密码自动填充在 Windows 需要 PuTTY 的 `plink.exe`**：脚本会在「菜单 3 依赖检查」或首次用密码连接时**自动帮你下载安装**（PuTTY 官方，约 1MB）；也可手动 `winget install PuTTY.PuTTY`。更推荐用**密钥登录**（生成密钥 + 复制公钥）。

---

## 功能

- **连接服务器**：保存常用主机（名称 / 主机 / 端口 / 用户），输入编号即可连接；支持手动连接、改名、删改、保存密码。
- **处理主机密钥变化**：连接时若发现主机密钥与缓存不一致，会显示新指纹并询问；确认后清除该主机旧缓存（OpenSSH `known_hosts` 和 Windows PuTTY/plink）并重连一次，取消则保留旧缓存。
- **密码自动填充**：新增主机时可选择保存登录密码。Linux/Termux 用 `sshpass`，Windows 用 PuTTY `plink` 自动填入。
- **更多 SSH 操作**：
  - 清理 / 查看主机密钥缓存（OpenSSH `known_hosts`，Windows 版同时显示 PuTTY/plink 缓存；按编号精确删除，支持 `[ip]:端口`、哈希主机、逗号多主机）
  - 管理 `~/.ssh/config`（查看 / 编辑 / 新增 / 删除 Host 块 / 语法校验）
  - 生成 SSH 密钥、复制公钥到服务器（`ssh-copy-id`）
  - `~/.ssh` 权限检查修复、操作日志
- **依赖自动检查/安装**：自动识别包管理器（`pkg` / `apk` / `apt` / `dnf` / `yum` / `pacman`），确认后一键安装缺失依赖。
- **一键卸载**：删除本工具自身（脚本 + 主机库 + 密码库 + 日志），以及脚本自动安装的 `plink.exe`（若有）；保留你的 `known_hosts`、SSH 密钥和 `config`。

---

## 使用

```bash
ssht                     # 交互菜单
ssht connect <名称>      # 直连已保存的主机
ssht list                # 列出 known_hosts 中的主机
ssht clean <host>        # 删除某主机的 known_hosts 缓存
ssht clean all --yes     # 清空全部 known_hosts 缓存
ssht deps [--yes]        # 检查 / 安装依赖
ssht update              # 从 GitHub 更新到最新版
ssht uninstall           # 卸载
ssht version | help
```

**主菜单：**
```
 1) 连接服务器       2) 更多 SSH 操作
 3) 依赖检查/安装    4) 卸载 ssht
 0) 退出
```

**连接菜单：** 输入编号=连接，`n` 新增，`m` 手动，`p` 设置/清除密码，`r` 改名，`d` 删除，`0` 返回。

---

## 依赖

| 命令 | 作用 | 是否必需 |
|------|------|----------|
| `ssh` / `ssh-keygen` | 连接、生成密钥 | 必需 |
| `base64` | 密码库编码 | 必需 |
| `sshpass` | 保存密码后自动登录 | 可选 |
| `ssh-copy-id` | 一键复制公钥（缺失时脚本自动改用 authorized_keys 方式） | 可选 |
| `curl` / `wget` | 自更新 / 安装 | 可选 |

首次运行或菜单 **3) 依赖检查/安装** 会检测并在你确认后自动安装。

---

## 数据与安全

- 配置目录：`~/.ssh/`
  - `ssht_hosts`：主机库（名称|主机|端口|用户）
  - `ssht_pass`：密码库（base64 明文，权限 600）
  - `ssht.log`：操作日志
- 所有文件权限为 `600`，`~/.ssh` 为 `700`。
- **密码是 base64 编码而非加密**，能读取该文件即可还原。建议优先使用**密钥登录**：
  - 菜单 `2) 更多 SSH 操作 → 4) 生成 SSH 密钥`，再用 `5) 复制公钥到服务器`。
- 主机密钥变化时，请先通过可信渠道核对新指纹再确认；取消不会删除旧缓存。

---

## 卸载

```bash
ssht uninstall
```
或进入菜单 `4) 卸载 ssht`。会删除脚本本体与 `ssht_*` 数据文件；若 `plink.exe` 是由本脚本自动安装的，也会一并删除（通过归属标记识别，不会动你自己安装的 PuTTY）。**不会**删除 `known_hosts`、SSH 密钥、`config`。

---

## 目录结构

```
ssht          # Linux/Termux 主脚本 (Bash)
install.sh    # Linux/Termux 一键安装器
ssht.ps1      # Windows 主脚本 (PowerShell)
install.ps1   # Windows 一键安装器
README.md
LICENSE
```

## License

[MIT](LICENSE) © 2026 Hui40
