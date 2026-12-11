#!/usr/bin/env bash
# ============================================================
#  ssht 安装脚本
#  仓库: https://github.com/Hui40/ssh-tool
#
#  用法（任选其一）:
#    curl -fsSL https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
#    wget -qO- https://raw.githubusercontent.com/Hui40/ssh-tool/main/install.sh | bash
#    bash install.sh          # 在仓库目录里执行
#    bash install.sh --deps   # 安装完成后自动检查/安装依赖
# ============================================================

set -u
REPO_RAW="https://raw.githubusercontent.com/Hui40/ssh-tool/main"
SSHT_URL="${REPO_RAW}/ssht"

info() { printf '[安装] %s\n' "$*"; }
err()  { printf '[错误] %s\n' "$*" >&2; }

is_termux() {
    [[ -n "${PREFIX:-}" && "${PREFIX}" == *com.termux* ]]
}

pick_bin_dir() {
    if is_termux && [[ -d "${PREFIX}/bin" ]]; then
        echo "${PREFIX}/bin"
    elif [[ "${EUID:-1}" -eq 0 && -d /usr/local/bin ]]; then
        echo /usr/local/bin
    else
        echo "${HOME}/.local/bin"
    fi
}

dl() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO- "$1"
    else
        return 1
    fi
}

main() {
    local want_deps=0
    [[ "${1:-}" == "--deps" ]] && want_deps=1

    local src=""
    local here=""
    here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
    if [[ -n "$here" && -f "${here}/ssht" ]]; then
        src="${here}/ssht"
        info "使用本地文件: $src"
    fi

    local tmp=""
    if [[ -z "$src" ]]; then
        if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
            err "需要 curl 或 wget 才能下载。请先安装：pkg install curl / apk add curl / apt install curl"
            exit 1
        fi
        tmp="$(mktemp 2>/dev/null)" || { err "创建临时文件失败"; exit 1; }
        info "下载 ssht ..."
        if ! dl "$SSHT_URL" > "$tmp"; then
            err "下载失败：$SSHT_URL"
            rm -f "$tmp"; exit 1
        fi
        src="$tmp"
    fi

    if ! bash -n "$src" 2>/dev/null; then
        err "脚本语法校验失败，已中止。"
        [[ -n "$tmp" ]] && rm -f "$tmp"
        exit 1
    fi

    # Termux 下把 shebang 修正为 Termux 的 bash 路径，保证直接可执行
    local fixed=""
    if is_termux; then
        fixed="$(mktemp 2>/dev/null)"
        if [[ -n "$fixed" ]] && sed "1s|.*|#!${PREFIX}/bin/bash|" "$src" > "$fixed"; then
            src="$fixed"
        fi
    fi

    local bindir; bindir="$(pick_bin_dir)"
    mkdir -p "$bindir" 2>/dev/null || true
    local target="${bindir}/ssht"
    if ! cp -f "$src" "$target"; then
        err "写入失败: $target （权限不足？）"
        [[ -n "$tmp" ]] && rm -f "$tmp"
        [[ -n "$fixed" ]] && rm -f "$fixed"
        exit 1
    fi
    chmod 755 "$target" 2>/dev/null || true

    [[ -n "$tmp" ]] && rm -f "$tmp"
    [[ -n "$fixed" ]] && rm -f "$fixed"

    info "已安装到: $target"

    case ":$PATH:" in
        *":${bindir}:"*) : ;;
        *) info "提示: ${bindir} 不在 PATH 中，请把它加入 PATH 后重开终端。" ;;
    esac

    if [[ "$want_deps" -eq 1 ]]; then
        info "检查依赖..."
        "$target" deps --yes || true
    fi

    info "安装完成！运行 'ssht' 打开工具箱（首次使用可在「设置与关于 → 依赖检查/安装」检查依赖）。"
}

main "$@"
