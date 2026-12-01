is_dns_list=(
    1.1.1.1
    8.8.8.8
    h3://dns.google/dns-query
    h3://cloudflare-dns.com/dns-query
    h3://family.cloudflare-dns.com/dns-query
    set
    none
)
dns_set() {
    if [[ $(printf '1.11.99\n%s\n' "${is_core_ver#v}" | sort -V | head -n1) == '1.11.99' ]]; then
        is_dns_new=1
    fi
    if [[ $1 ]]; then
        case ${1,,} in
        11 | 1111)
            is_dns_use=${is_dns_list[0]}
            ;;
        88 | 8888)
            is_dns_use=${is_dns_list[1]}
            ;;
        gg | google)
            is_dns_use=${is_dns_list[2]}
            ;;
        cf | cloudflare)
            is_dns_use=${is_dns_list[3]}
            ;;
        nosex | family)
            is_dns_use=${is_dns_list[4]}
            ;;
        set)
            if [[ $2 ]]; then
                is_dns_use=$2
            else
                ask string is_dns_use "请输入 DNS: "
            fi
            ;;
        none)
            is_dns_use=none
            ;;
        *)
            err "无法识别 DNS 参数: $*"
            ;;
        esac
    else
        is_tmp_list=("${is_dns_list[@]}")
        ask list is_dns_use null "\n请选择 DNS:\n"
        if [[ $is_dns_use == "set" ]]; then
            ask string is_dns_use "请输入 DNS: "
        fi
    fi
    is_dns_use_bak=$is_dns_use
    local tmp_json
    tmp_json=$(mktemp)
    if [[ $is_dns_use == "none" ]]; then
        if jq '.dns = {} | del(.route.default_domain_resolver)' "$is_config_json" >"$tmp_json" && [[ -s "$tmp_json" ]]; then
            mv -f "$tmp_json" "$is_config_json"
        else
            rm -f "$tmp_json"
            err "更新 DNS 配置失败, 原配置已保留."
        fi
    else
        if [[ $is_dns_new ]]; then
            dns_set_server "$is_dns_use"
            if jq \
                --arg type "$is_dns_type" \
                --arg server "$is_dns_use" \
                --arg port "$is_dns_port" \
                --arg path "$is_dns_path" \
                '
                ({tag: "dns", type: $type, server: $server, domain_resolver: "local"}
                 + (if $port != "" then {server_port: ($port | tonumber)} else {} end)
                 + (if ($path != "" and ($type == "https" or $type == "h3")) then {path: $path} else {} end)
                ) as $dns_srv |
                .dns.servers = [$dns_srv, {tag: "local", type: "local"}] |
                .route.default_domain_resolver = "dns"
                ' "$is_config_json" >"$tmp_json" && [[ -s "$tmp_json" ]]; then
                mv -f "$tmp_json" "$is_config_json"
            else
                rm -f "$tmp_json"
                err "更新 DNS 配置失败, 原配置已保留."
            fi
        else
            if jq --arg addr "$is_dns_use" \
                '.dns.servers = [{address: $addr, address_resolver: "local"}, {tag: "local", address: "local"}]' \
                "$is_config_json" >"$tmp_json" && [[ -s "$tmp_json" ]]; then
                mv -f "$tmp_json" "$is_config_json"
            else
                rm -f "$tmp_json"
                err "更新 DNS 配置失败, 原配置已保留."
            fi
        fi
    fi
    manage restart &
    msg "\n已更新 DNS 为: $(_green "$is_dns_use_bak")\n"
}

dns_set_server() {
    local raw="$1" rest hostport
    is_dns_port=""
    is_dns_path=""
    if [[ "$raw" == *"://"* ]]; then
        is_dns_type="${raw%%://*}"
        is_dns_type="${is_dns_type,,}"
        rest="${raw#*://}"
        case "$is_dns_type" in
        tcp | udp | tls | https | quic | h3) ;;
        *)
            err "无法识别 DNS 类型: $is_dns_type"
            ;;
        esac
        if [[ "$rest" == *"/"* ]]; then
            hostport="${rest%%/*}"
            is_dns_path="/${rest#*/}"
        else
            hostport="$rest"
        fi
    else
        is_dns_type="udp"
        hostport="$raw"
    fi

    if [[ "$hostport" =~ ^\[([0-9a-fA-F:]+)\](:([0-9]+))?$ ]]; then
        is_dns_use="${BASH_REMATCH[1]}"
        is_dns_port="${BASH_REMATCH[3]}"
    elif [[ "$hostport" =~ ^([^:]+):([0-9]+)$ ]]; then
        is_dns_use="${BASH_REMATCH[1]}"
        is_dns_port="${BASH_REMATCH[2]}"
    else
        is_dns_use="$hostport"
    fi
}
