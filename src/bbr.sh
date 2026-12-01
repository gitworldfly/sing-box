_open_bbr() {
    modprobe tcp_bbr &>/dev/null
    if [[ -f /etc/sysctl.conf ]]; then
        sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf
        sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf
    fi
    mkdir -p /etc/sysctl.d
    cat >/etc/sysctl.d/99-sing-box-bbr.conf <<EOF
# BBR & TCP optimization for sing-box
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 4096
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
EOF
    sysctl --system &>/dev/null
    if [[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" == "bbr" ]]; then
        echo
        _green "..已经启用 BBR 及 TCP 弱网优化...."
        echo
    else
        rm -f /etc/sysctl.d/99-sing-box-bbr.conf
        err "启用 BBR 失败, 当前系统或容器内核可能不支持 BBR 模块."
    fi
}

_try_enable_bbr() {
    local _test1=$(uname -r | cut -d\. -f1)
    local _test2=$(uname -r | cut -d\. -f2)
    if [[ $_test1 -eq 4 && $_test2 -ge 9 ]] || [[ $_test1 -ge 5 ]]; then
        _open_bbr
    else
        err "不支持启用 BBR 优化."
    fi
}
