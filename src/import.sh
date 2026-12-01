is_xray_sh=/etc/xray/sh/src/core.sh
is_v2ray_sh=/etc/v2ray/sh/src/core.sh
is_xray_conf=/etc/xray/conf
is_v2ray_conf=/etc/v2ray/conf

in_conf() {
    local src_file="$1"
    readarray -t is_conf_arr < <(jq -r '.inbounds[0] |
        (.protocol // "null"),
        (.port // "null"),
        (.settings.clients[0].id // "null"),
        (.settings.clients[0].password // "null"),
        (.settings.method // "null"),
        (.settings.password // "null"),
        (.settings.port // "null"),
        (.settings.address // "null"),
        (.settings.accounts[0].user // "null"),
        (.settings.accounts[0].pass // "null"),
        (.streamSettings.network // "null"),
        (.streamSettings.security // "null"),
        (.streamSettings.tcpSettings.header.type // "null"),
        (.streamSettings.wsSettings.path // "null"),
        (.streamSettings.wsSettings.headers.Host // "null"),
        (.streamSettings.httpSettings.path // "null"),
        (.streamSettings.httpSettings.host[0] // "null"),
        (.streamSettings.realitySettings.serverNames[0] // "null"),
        (.streamSettings.realitySettings.publicKey // "null"),
        (.streamSettings.realitySettings.privateKey // "null")
    ' "$src_file" 2>/dev/null)
    [[ ${#is_conf_arr[@]} -lt 20 ]] && warn "无法读取此文件: $src_file" && return 1
    is_up_var_set=(is_protocol port uuid trojan_password ss_method ss_password door_port door_addr is_socks_user is_socks_pass net is_reality net_type ws_path ws_host h2_path h2_host is_servername is_public_key is_private_key)
    for ((i = 0; i < ${#is_up_var_set[@]}; i++)); do
        v="${is_conf_arr[$i]}"
        if [[ "$v" == "null" || -z "$v" ]]; then
            unset "${is_up_var_set[$i]}"
        else
            export "${is_up_var_set[$i]}=$v"
        fi
    done
    path="${ws_path}${h2_path}"
    host="${ws_host}${h2_host}"
    [[ ! $uuid ]] && uuid=$trojan_password
    is_json_file=""
    if [[ $host ]]; then
        if [[ $is_caddy && -f $is_caddy_conf/$host.conf ]]; then
            tmp_tlsport=$(grep -E -o "${host}:[1-9][0-9]*" "$is_caddy_conf/$host.conf" | head -n1 | sed 's/.*://')
        fi
        [[ $tmp_tlsport ]] && is_https_port=$tmp_tlsport
        add "$is_protocol-$net-tls"
    else
        case $is_protocol in
        vmess | vless)
            [[ $net_type == "http" ]] && {
                net=http
                is_tips_msg="新配置文件名: (VMess-HTTP-$port.json)"
            }
            [[ $is_reality == "reality" ]] && net=reality
            add "$net"
            ;;
        dokodemo-door)
            add door
            is_tips_msg="新配置文件名: (Direct-$port.json)"
            ;;
        *socks*)
            add "$is_protocol"
            ;;
        *)
            is_not_in_conf=1
            msg "不支持导入 $src_file"
            ;;
        esac
    fi
    if [[ ! $is_not_in_conf && -n $is_json_file && -f $is_json_file ]]; then
        msg "导入: $src_file $is_tips_msg"
        rm -f "$src_file"
    elif [[ ! $is_not_in_conf ]]; then
        warn "导入失败, 已保留原配置文件: $src_file"
    fi
}

is_change=1
is_dont_auto_exit=1
is_dont_test_host=1
is_list=()
if [[ -f $is_xray_sh && -d $is_xray_conf ]]; then
    readarray -t _xray_files < <(ls "$is_xray_conf" 2>/dev/null | grep '\.json$' | grep -E -iv 'kcp|grpc|dynamic|quic' | sed "s#^#$is_xray_conf/#")
    is_list+=("${_xray_files[@]}")
fi
if [[ -f $is_v2ray_sh && -d $is_v2ray_conf ]]; then
    readarray -t _v2ray_files < <(ls "$is_v2ray_conf" 2>/dev/null | grep '\.json$' | grep -E -iv 'kcp|grpc|dynamic|quic' | sed "s#^#$is_v2ray_conf/#")
    is_list+=("${_v2ray_files[@]}")
fi
[[ "${is_list[*]}" =~ "xray" ]] && is_xray_in=1
[[ "${is_list[*]}" =~ "v2ray" ]] && is_v2ray_in=1
[[ $is_xray_in ]] && xray stop
[[ $is_v2ray_in ]] && v2ray stop
if [[ ${#is_list[@]} -gt 0 ]]; then
    msg "开始导入配置..."
    for i in "${is_list[@]}"; do
        ( in_conf "$i" )
    done
    is_dont_auto_exit=
    manage restart &
    [[ $is_xray_in ]] && xray restart &
    [[ $is_v2ray_in ]] && v2ray restart &
    [[ "${is_list[*],,}" =~ "tls" && $is_caddy ]] && manage restart caddy &
else
    err "没有找到可导入的配置..."
fi
