#!/bin/bash

author=HMA

# bash fonts colors
red='\e[31m'
yellow='\e[33m'
gray='\e[90m'
green='\e[92m'
blue='\e[94m'
magenta='\e[95m'
cyan='\e[96m'
none='\e[0m'
_red() { echo -e ${red}$@${none}; }
_blue() { echo -e ${blue}$@${none}; }
_cyan() { echo -e ${cyan}$@${none}; }
_green() { echo -e ${green}$@${none}; }
_yellow() { echo -e ${yellow}$@${none}; }
_magenta() { echo -e ${magenta}$@${none}; }
_red_bg() { echo -e "\e[41m$@${none}"; }

is_err=$(_red_bg 错误!)
is_warn=$(_red_bg 警告!)

err() {
    echo -e "\n$is_err $@\n" && exit 1
}

warn() {
    echo -e "\n$is_warn $@\n"
}

# root
[[ $EUID != 0 ]] && err "当前非 ${yellow}ROOT用户.${none}"

# apt-get, yum, zypper or apk
cmd=$(type -P apt-get || type -P yum || type -P zypper || type -P apk)
[[ ! $cmd ]] && err "此脚本仅支持 ${yellow}(Ubuntu or Debian or CentOS or SUSE or Alpine)${none}."

# systemd or openrc
is_systemd=$(type -P systemctl)
is_openrc=$(type -P rc-service)
[[ ! $is_systemd && ! $is_openrc ]] && {
    err "此系统缺少 ${yellow}(systemctl 或 rc-service)${none}, 请安装 systemd 或确认 OpenRC 已启用."
}

# wget installed or none
is_wget=$(type -P wget)

# x64 / arm64
case $(uname -m) in
amd64 | x86_64)
    is_arch=amd64
    ;;
*aarch64* | *armv8*)
    is_arch=arm64
    ;;
*)
    err "此脚本仅支持 64 位系统..."
    ;;
esac

# 自动定位当前 install.sh 所在的本地 Git 仓库根目录（无论从哪个路径执行都能准确找到仓库文件）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

is_core=sing-box
is_core_name=sing-box
is_core_dir=/etc/$is_core
is_core_bin=$is_core_dir/bin/$is_core
is_core_repo=SagerNet/$is_core
is_conf_dir=$is_core_dir/conf
is_log_dir=/var/log/$is_core
is_sh_bin=/usr/local/bin/$is_core
is_sh_dir=$is_core_dir/sh
# 仅用于报错反馈提示，不再从 GitHub Releases 下载脚本压缩包
is_sh_repo=gitworldfly/sing-box
# 强制启用纯本地安装模式，禁用远程拉取 code.tar.gz
local_install=1

is_pkg="wget tar bash openssl"
# Alpine: gcompat provides glibc compatibility for prebuilt binaries
[[ $cmd =~ apk ]] && is_pkg="$is_pkg gcompat jq ca-certificates"
is_config_json=$is_core_dir/config.json
tmp_var_lists=(
    tmpcore
    tmpsh
    tmpjq
    is_core_ok
    is_sh_ok
    is_jq_ok
    is_pkg_ok
)

# load local bash script from /etc/sing-box/sh/src/
load() {
    . "$is_sh_dir/src/$1"
}

# wget with optional proxy
_wget() {
    [[ $proxy ]] && export https_proxy="$proxy" http_proxy="$proxy"
    wget "$@"
}

# print a message
msg() {
    local color=""
    case $1 in
    warn)
        color=$yellow
        ;;
    err)
        color=$red
        ;;
    ok)
        color=$green
        ;;
    esac

    echo -e "${color}$(date +'%T')${none}) ${2}"
}

# show help msg
show_help() {
    echo -e "Usage: $0 [-f xxx | -p xxx | -v xxx | -h] (默认强制使用当前本地仓库目录安装)"
    echo -e "  -f, --core-file <path>          指定本地 $is_core_name 核心压缩包路径 (可跳过核心远程下载), e.g., -f /root/$is_core-linux-amd64.tar.gz"
    echo -e "  -p, --proxy <addr>              下载核心或 jq 时使用 HTTP/HTTPS 代理, e.g., -p http://127.0.0.1:2333"
    echo -e "  -v, --core-version <ver>        自定义下载的 $is_core_name 版本, e.g., -v v1.12.0"
    echo -e "  -h, --help                      显示此帮助界面\n"

    exit 0
}

# 【必须远程安装 1/4】：从系统软件源 (apt/yum/apk) 安装缺失的基础依赖包 (wget, tar, openssl, ca-certificates)
install_pkg() {
    local cmd_not_found="" i pkg
    for i in "$@"; do
        [[ ! $(type -P "$i") ]] && cmd_not_found="$cmd_not_found,$i"
    done
    [[ ! -f /etc/ssl/certs/ca-certificates.crt ]] && cmd_not_found="$cmd_not_found,ca-certificates"
    if [[ $cmd_not_found ]]; then
        pkg=$(echo "$cmd_not_found" | sed 's/^,//;s/,/ /g')
        msg warn "安装系统基础依赖包 > ${pkg}"
        if [[ $cmd =~ apk ]]; then
            apk update &>/dev/null
            apk add $pkg &>/dev/null
        else
            $cmd install -y $pkg &>/dev/null
            if [[ $? != 0 ]]; then
                [[ $cmd =~ yum ]] && yum install epel-release -y &>/dev/null
                if [[ $cmd =~ zypper ]]; then
                    $cmd --non-interactive refresh &>/dev/null
                else
                    $cmd update -y &>/dev/null
                fi
                $cmd install -y $pkg &>/dev/null
            fi
        fi
        [[ $? == 0 ]] && >"$is_pkg_ok"
    else
        >"$is_pkg_ok"
    fi
}

# download remote runtime binaries (core & jq)
download() {
    local link="" name="" tmpfile="" is_ok=""
    case $1 in
    core)
        # 【必须远程安装 2/4】：下载官方编译好的 sing-box 主程序二进制文件（除非通过 -f 指定了本地压缩包）
        [[ ! $is_core_ver ]] && is_core_ver=$(_wget -qO- "https://api.github.com/repos/${is_core_repo}/releases/latest?v=$RANDOM" | grep tag_name | grep -E -o 'v([0-9.]+)' | head -n1)
        [[ $is_core_ver ]] && link="https://github.com/${is_core_repo}/releases/download/${is_core_ver}/${is_core}-${is_core_ver:1}-linux-${is_arch}.tar.gz"
        name=$is_core_name
        tmpfile=$tmpcore
        is_ok=$is_core_ok
        ;;
    jq)
        # 【必须远程安装 3/4】：若系统未预装 jq，下载用于解析和修改 JSON 配置的 jq 二进制文件
        link="https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-$is_arch"
        name="jq"
        tmpfile=$tmpjq
        is_ok=$is_jq_ok
        ;;
    esac

    [[ $link ]] && {
        msg warn "下载 ${name} > ${link}"
        if _wget -t 3 -q -c "$link" -O "$tmpfile"; then
            mv -f "$tmpfile" "$is_ok"
        fi
    }
}

# 【必须远程获取 4/4】：通过 Cloudflare 接口探测当前 VPS 的公网出口 IP，用于生成节点导入链接
get_ip() {
    ip=$(_wget -4 -qO- https://one.one.one.one/cdn-cgi/trace | sed -n 's/^ip=//p' | head -n1)
    [[ -z $ip ]] && ip=$(_wget -6 -qO- https://one.one.one.one/cdn-cgi/trace | sed -n 's/^ip=//p' | head -n1)
}

# check background tasks status
check_status() {
    [[ ! -f $is_pkg_ok ]] && {
        msg err "安装依赖包失败"
        if [[ $cmd =~ apk ]]; then
            msg err "请尝试手动安装依赖包: apk update; apk add $is_pkg"
        else
            msg err "请尝试手动安装依赖包: $cmd update -y; $cmd install -y $is_pkg"
        fi
        is_fail=1
    }

    if [[ $is_wget ]]; then
        [[ ! -f $is_core_ok ]] && {
            msg err "下载 ${is_core_name} 核心失败"
            is_fail=1
        }
        [[ ! -f $is_sh_ok ]] && {
            msg err "本地脚本目录校验失败"
            is_fail=1
        }
        [[ ! -f $is_jq_ok ]] && {
            msg err "下载 jq 失败"
            is_fail=1
        }
    else
        [[ ! $is_fail ]] && {
            is_wget=1
            [[ ! $is_core_file ]] && download core &
            [[ $jq_not_found ]] && download jq &
            get_ip
            wait
            check_status
        }
    fi

    [[ $is_fail ]] && {
        exit_and_del_tmpdir
    }
}

# parameters check
pass_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
        -f | --core-file)
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 /root/$is_core-linux-amd64.tar.gz]"
            } || [[ ! -f $2 ]] && {
                err "($2) 不是一个常规的文件."
            }
            is_core_file=$2
            shift 2
            ;;
        -l | --local-install)
            # 保留参数兼容性，默认已是本地安装
            local_install=1
            shift 1
            ;;
        -p | --proxy)
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 http://127.0.0.1:2333]"
            }
            [[ ${2,,} == socks* ]] && {
                err "wget 不支持 SOCKS 代理 ($2), 请使用 HTTP/HTTPS 代理 (例如: http://127.0.0.1:2333)."
            }
            proxy=$2
            shift 2
            ;;
        -v | --core-version)
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 v1.12.0]"
            }
            is_core_ver=v${2#v}
            shift 2
            ;;
        -h | --help)
            show_help
            ;;
        *)
            echo -e "\n${is_err} ($*) 为未知参数...\n"
            show_help
            ;;
        esac
    done
    [[ $is_core_ver && $is_core_file ]] && {
        err "无法同时自定义 ${is_core_name} 版本和 ${is_core_name} 文件."
    }
}

# exit and remove tmpdir
exit_and_del_tmpdir() {
    [[ -n $tmpdir ]] && rm -rf "$tmpdir"
    [[ ! $1 ]] && {
        msg err "安装过程出现错误..."
        echo -e "反馈问题) https://github.com/${is_sh_repo}/issues"
        echo
        exit 1
    }
    exit 0
}

# main
main() {

    # check old version
    [[ -f $is_sh_bin && -d $is_core_dir/bin && -d $is_sh_dir && -d $is_conf_dir ]] && {
        err "检测到脚本已安装, 如需重装请使用${green} ${is_core} reinstall ${none}命令."
    }

    # 校验本地仓库完整性（必须包含 src/core.sh 和 sing-box.sh）
    [[ ! -f ${SCRIPT_DIR}/src/core.sh || ! -f ${SCRIPT_DIR}/$is_core.sh ]] && {
        err "脚本所在目录 (${SCRIPT_DIR}) 缺少 src/core.sh 或 $is_core.sh, 请先完整 clone 仓库后再执行."
    }

    # check parameters
    [[ $# -gt 0 ]] && pass_args "$@"

    # show welcome msg
    clear
    echo
    echo "........... $is_core_name script (Local Repo Mode) .........."
    echo

    # start installing...
    msg warn "开始本地安装..."
    msg ok "使用本地仓库目录 > ${SCRIPT_DIR}"
    [[ $is_core_ver ]] && msg warn "${is_core_name} 版本: ${yellow}$is_core_ver${none}"
    [[ $proxy ]] && msg warn "使用代理: ${yellow}$proxy${none}"

    # create tmpdir safely
    tmpdir=$(mktemp -d)
    [[ ! -d $tmpdir ]] && err "创建临时目录失败."
    trap '[[ -n $tmpdir ]] && rm -rf "$tmpdir"' EXIT
    for i in "${tmp_var_lists[@]}"; do
        export "$i=$tmpdir/$i"
    done

    # 标记本地脚本已就绪，跳过所有远程脚本压缩包下载
    >"$is_sh_ok"

    # if is_core_file, copy local core file
    [[ $is_core_file ]] && {
        cp -f "$is_core_file" "$is_core_ok"
        msg warn "${yellow}${is_core_name} 使用本地压缩包 > $is_core_file${none}"
    }

    if [[ $is_systemd ]]; then
        timedatectl set-ntp true &>/dev/null
        [[ $? != 0 ]] && {
            is_ntp_on=1
        }
    fi

    # 1. 安装缺失的系统基础依赖包
    if [[ $cmd =~ apk ]]; then
        apk update &>/dev/null
        apk add $is_pkg &>/dev/null
        [[ $? == 0 ]] && >"$is_pkg_ok"
    else
        install_pkg $is_pkg &
    fi

    # 2. 检查 jq 是否已存在
    if [[ $(type -P jq) ]]; then
        >"$is_jq_ok"
    else
        jq_not_found=1
    fi

    # 3. 仅下载必要的二进制核心（core / jq）与探测本机公网 IP
    [[ $is_wget ]] && {
        [[ ! $is_core_file ]] && download core &
        [[ $jq_not_found ]] && download jq &
        get_ip
    }

    # waiting for background tasks is done
    wait

    # check background tasks status
    check_status

    # test $is_core_file
    if [[ $is_core_file ]]; then
        mkdir -p "$tmpdir/testzip"
        tar zxf "$is_core_ok" --strip-components 1 -C "$tmpdir/testzip" &>/dev/null
        [[ $? != 0 ]] && {
            msg err "${is_core_name} 文件无法通过测试."
            exit_and_del_tmpdir
        }
        [[ ! -f $tmpdir/testzip/$is_core ]] && {
            msg err "${is_core_name} 文件无法通过测试."
            exit_and_del_tmpdir
        }
    fi

    # get server ip.
    [[ ! $ip ]] && {
        msg err "获取服务器公网 IP 失败."
        exit_and_del_tmpdir
    }

    # 【纯本地安装】：直接将本地 Git 仓库全部文件复制到 /etc/sing-box/sh
    mkdir -p "$is_sh_dir"
    cp -rf "$SCRIPT_DIR"/* "$is_sh_dir"

    # create core bin dir & extract core binary
    mkdir -p "$is_core_dir/bin"
    if [[ $is_core_file ]]; then
        cp -rf "$tmpdir/testzip"/* "$is_core_dir/bin"
    else
        tar zxf "$is_core_ok" --strip-components 1 -C "$is_core_dir/bin" || {
            msg err "解压 ${is_core_name} 文件失败."
            exit_and_del_tmpdir
        }
    fi

    # add alias
    if [[ -f /root/.bashrc ]]; then
        sed -i "/$is_core/d" /root/.bashrc
    fi
    echo "alias sb=$is_sh_bin" >>/root/.bashrc
    echo "alias $is_core=$is_sh_bin" >>/root/.bashrc

    # core command
    ln -sf "$is_sh_dir/$is_core.sh" "$is_sh_bin"
    ln -sf "$is_sh_dir/$is_core.sh" "${is_sh_bin/$is_core/sb}"

    # jq
    [[ $jq_not_found ]] && mv -f "$is_jq_ok" /usr/bin/jq

    # chmod
    chmod +x "$is_core_bin" "$is_sh_bin" "${is_sh_bin/$is_core/sb}"
    [[ -f /usr/bin/jq ]] && chmod +x /usr/bin/jq

    # create log dir
    mkdir -p "$is_log_dir"

    # show a tips msg
    msg ok "生成配置文件..."

    # create systemd/openrc service (使用本地 src/systemd.sh)
    load systemd.sh
    is_new_install=1
    install_service "$is_core" &>/dev/null

    # create conf dir
    mkdir -p "$is_conf_dir"

    # 【纯本地执行】：直接调用本地仓库中的 src/bbr.sh 写入 sysctl 参数，无任何远程 BBR 下载
    if [[ -f "$is_sh_dir/src/bbr.sh" ]]; then
        msg ok "应用本地仓库 BBR 与 TCP 网络优化..."
        "$is_sh_bin" bbr </dev/null
    fi

    # 使用本地 src/core.sh 与本地 openssl 生成默认节点配置
    load core.sh
    add hy2

    # wait for background tasks
    wait
    # remove tmp dir and exit.
    exit_and_del_tmpdir ok
}

# start.
main "$@"

    
