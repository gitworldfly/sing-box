_open_bbr() {
    modprobe tcp_bbr &>/dev/null
    touch /etc/sysctl.conf
    sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf
    sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf
    echo "net.ipv4.tcp_congestion_control = bbr" >>/etc/sysctl.conf
    echo "net.core.default_qdisc = fq" >>/etc/sysctl.conf
    sysctl -w net.core.default_qdisc=fq &>/dev/null
    sysctl -w net.ipv4.tcp_congestion_control=bbr &>/dev/null
    sysctl -p &>/dev/null
    if [[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" == "bbr" ]]; then
        echo
        _green "..已经启用 BBR 优化...."
        echo
    else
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
