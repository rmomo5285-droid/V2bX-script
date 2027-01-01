#!/bin/bash
# 一键配置与追加节点（双核: xray + hysteria2）

: "${red:=\033[0;31m}"
: "${green:=\033[0;32m}"
: "${yellow:=\033[0;33m}"
: "${plain:=\033[0m}"

# 检查系统是否有 IPv6 地址
check_ipv6_support() {
    if ip -6 addr 2>/dev/null | grep -q "inet6"; then
        echo "1"  # 支持 IPv6
    else
        echo "0"  # 不支持 IPv6
    fi
}

protocol_from_choice() {
    local selected_core="$1" choice="$2"
    case "$selected_core:$choice" in
        xray:1) printf 'shadowsocks\n' ;;
        xray:2) printf 'vless\n' ;;
        xray:3) printf 'vmess\n' ;;
        xray:4) printf 'trojan\n' ;;
        xray:5) printf 'tuic\n' ;;
        xray:6) printf 'anytls\n' ;;
        hysteria2:1|hysteria2:5) printf 'hysteria2\n' ;;
        *) return 1 ;;
    esac
}

write_xray_aux_files() {
    local cfg_dir="${1:-/etc/V2bX}" force="${2:-1}"
    if [[ "$force" == "1" || ! -f "$cfg_dir/custom_outbound.json" ]]; then
        cat <<'EOF' > "$cfg_dir/custom_outbound.json"
[
    {
        "tag": "IPv4_out",
        "protocol": "freedom",
        "streamSettings": {
            "sockopt": {
                "domainStrategy": "UseIPv4v6"
            }
        }
    },
    {
        "tag": "IPv6_out",
        "protocol": "freedom",
        "streamSettings": {
            "sockopt": {
                "domainStrategy": "UseIPv6"
            }
        }
    },
    {
        "tag": "block",
        "protocol": "freedom",
        "settings": {
            "firewall": [
                {
                    "action": "block"
                }
            ]
        }
    }
]
EOF
    fi
    if [[ "$force" == "1" || ! -f "$cfg_dir/route.json" ]]; then
        cat <<'EOF' > "$cfg_dir/route.json"
{
    "domainStrategy": "IPIfNonMatch",
    "rules": [
        {
            "type": "field",
            "outboundTag": "IPv4_out",
            "ip": [
                "192.0.0.9/32",
                "192.0.0.10/32"
            ]
        },
        {
            "type": "field",
            "outboundTag": "block",
            "ip": [
                "geoip:private",
                "0.0.0.0/8",
                "10.0.0.0/8",
                "100.64.0.0/10",
                "127.0.0.0/8",
                "169.254.0.0/16",
                "172.16.0.0/12",
                "192.0.0.0/24",
                "192.0.2.0/24",
                "192.88.99.0/24",
                "192.168.0.0/16",
                "198.18.0.0/15",
                "198.51.100.0/24",
                "203.0.113.0/24",
                "224.0.0.0/4",
                "240.0.0.0/4",
                "::/128",
                "::1/128",
                "64:ff9b:1::/48",
                "100::/64",
                "100:0:0:1::/64",
                "2001:2::/48",
                "2001:10::/28",
                "2001:db8::/32",
                "3fff::/20",
                "5f00::/16",
                "fc00::/7",
                "fe80::/10",
                "ff00::/8"
            ]
        },
        {
            "type": "field",
            "outboundTag": "block",
            "network": "tcp",
            "port": "25"
        },
        {
            "type": "field",
            "outboundTag": "block",
            "protocol": [
                "bittorrent"
            ]
        },
        {
            "type": "field",
            "outboundTag": "IPv4_out",
            "network": "udp,tcp"
        }
    ]
}
EOF
    fi
}

write_hy2_aux_files() {
    local cfg_dir="${1:-/etc/V2bX}" force="${2:-1}"
    if [[ "$force" == "1" || ! -f "$cfg_dir/hy2config.yaml" ]]; then
        cat <<'EOF' > "$cfg_dir/hy2config.yaml"
quic:
  initStreamReceiveWindow: 1048576
  maxStreamReceiveWindow: 4194304
  initConnReceiveWindow: 4194304
  maxConnReceiveWindow: 16777216
  maxIdleTimeout: 30s
  maxIncomingStreams: 256
  disablePathMTUDiscovery: false
ignoreClientBandwidth: false
disableUDP: false
udpIdleTimeout: 60s
resolver:
  type: system
masquerade:
  type: 404
EOF
    fi
}

add_node_config() {
    local cfg_dir="${V2BX_CONFIG_DIR:-/etc/V2bX}"
    local core_type
    while true; do
        echo -e "${green}请选择节点核心类型：${plain}"
        echo -e "${green}1. xray (Shadowsocks / VLESS / VMess / Trojan / TUIC / AnyTLS)${plain}"
        echo -e "${green}2. hysteria2 (原生 Hysteria2)${plain}"
        read -rp "请输入 [1-2]：" core_type
        if [ "$core_type" == "1" ]; then
            core="xray"
            core_xray=true
            break
        elif [ "$core_type" == "2" ]; then
            core="hysteria2"
            core_hysteria2=true
            break
        else
            echo "无效的选择，请输入 1 或 2。"
        fi
    done

    while true; do
        read -rp "请输入节点Node ID：" NodeID
        if [[ "$NodeID" =~ ^[0-9]+$ ]] && ((NodeID > 0)); then
            break
        else
            echo "错误：请输入正确的正整数作为Node ID。"
        fi
    done

    local isreality="" istls=""
    if [ "$core" == "hysteria2" ]; then
        NodeType="hysteria2"
        istls="y"
    else
        echo -e "${yellow}请选择节点传输协议：${plain}"
        echo -e "${green}1. Shadowsocks${plain}"
        echo -e "${green}2. Vless${plain}"
        echo -e "${green}3. Vmess${plain}"
        echo -e "${green}4. Trojan${plain}"
        echo -e "${green}5. Tuic${plain}"
        echo -e "${green}6. AnyTLS${plain}"
        while true; do
            read -rp "请输入 [1-6]：" protocol_choice
            if NodeType=$(protocol_from_choice "$core" "$protocol_choice"); then
                break
            fi
            echo "错误：当前核心不支持这个协议选项，请重新选择。"
        done
    fi

    if [ "$NodeType" == "vless" ]; then
        read -rp "请选择是否为reality节点？(y/n)" isreality
    elif [ "$NodeType" == "hysteria2" ] || [ "$NodeType" == "tuic" ] || [ "$NodeType" == "anytls" ]; then
        istls="y"
    fi

    if [[ "$isreality" != "y" && "$isreality" != "Y" && "$istls" != "y" ]]; then
        read -rp "请选择是否进行TLS配置？(y/n)" istls
    fi

    local certmode="none" certdomain="example.com" certmode_choice
    if [[ "$isreality" != "y" && "$isreality" != "Y" && ( "$istls" == "y" || "$istls" == "Y" ) ]]; then
        echo -e "${yellow}请选择证书申请模式：${plain}"
        echo -e "${green}1. http模式自动申请，节点域名已正确解析${plain}"
        echo -e "${green}2. dns模式自动申请，需填入正确域名服务商API参数${plain}"
        echo -e "${green}3. self模式，自签证书或提供已有证书文件${plain}"
        while true; do
            read -rp "请输入 [1-3]：" certmode_choice
            case "$certmode_choice" in
                1 ) certmode="http"; break ;;
                2 ) certmode="dns"; break ;;
                3 ) certmode="self"; break ;;
                * ) echo "错误：请选择 1、2 或 3。" ;;
            esac
        done
        read -rp "请输入节点证书域名(example.com)：" certdomain
        if [ "$certmode" != "http" ]; then
            echo -e "${red}请手动修改配置文件后重启V2bX！${plain}"
        fi
    fi

    local api_protocol_extra=""
    read -rp "API 协议 (回车默认 uniproxy，可选 xboard-v2)：" api_protocol
    if [[ -n "$api_protocol" ]]; then
        api_protocol_extra="\"ApiProtocol\": \"${api_protocol}\","
    fi
    local entry_tag_extra=""
    read -rp "入口链路标签 EntryTag (可选，多中转共用落地时填写，回车跳过)：" entry_tag
    if [[ -n "$entry_tag" ]]; then
        entry_tag_extra="\"EntryTag\": \"${entry_tag}\","
    fi

    local cert_dir="${cfg_dir}/certs/${core}-${NodeType}-${NodeID}"
    local node_config=""
    if [ "$core" == "xray" ]; then
        node_config=$(jq -n \
            --arg core "$core" \
            --arg api_host "$ApiHost" \
            --arg api_key "$ApiKey" \
            --arg api_protocol "${api_protocol:-}" \
            --argjson node_id "$NodeID" \
            --arg node_type "$NodeType" \
            --arg entry_tag "${entry_tag:-}" \
            --arg certmode "$certmode" \
            --arg certdomain "$certdomain" \
            --arg cert_file "$cert_dir/fullchain.cer" \
            --arg key_file "$cert_dir/cert.key" \
            '{
                Core: $core,
                ApiHost: $api_host,
                ApiKey: $api_key,
                NodeID: $node_id,
                NodeType: $node_type,
                Timeout: 30,
                ListenIP: "0.0.0.0",
                SendIP: "0.0.0.0",
                DeviceOnlineMinTraffic: 200,
                ReportMinTraffic: 0,
                LimitConfig: {
                    AbuseGuardConfig: {
                        Enable: true,
                        WindowSeconds: 10,
                        MaxClientConnections: 20,
                        MaxOutboundConnections: 300,
                        MaxDistinctDestinations: 256,
                        MaxDistinctIPTargets: 128,
                        BlockSeconds: 60,
                        MaxTrackedUsers: 10000
                    }
                },
                EnableProxyProtocol: false,
                EnableUot: true,
                EnableTFO: true,
                DNSType: "UseIPv4",
                CertConfig: {
                    CertMode: $certmode,
                    RejectUnknownSni: false,
                    CertDomain: $certdomain,
                    CertFile: $cert_file,
                    KeyFile: $key_file,
                    Email: "v2bx@github.com",
                    Provider: "cloudflare",
                    DNSEnv: { EnvName: "env1" }
                }
            }
            + (if $api_protocol != "" then { ApiProtocol: $api_protocol } else {} end)
            + (if $entry_tag != "" then { EntryTag: $entry_tag } else {} end)')
        node_config="${node_config},"
    elif [ "$core" == "hysteria2" ]; then
        node_config=$(jq -n \
            --arg core "$core" \
            --arg api_host "$ApiHost" \
            --arg api_key "$ApiKey" \
            --arg api_protocol "${api_protocol:-}" \
            --argjson node_id "$NodeID" \
            --arg node_type "$NodeType" \
            --arg hy2_cfg "${cfg_dir}/hy2config.yaml" \
            --arg entry_tag "${entry_tag:-}" \
            --arg certmode "$certmode" \
            --arg certdomain "$certdomain" \
            --arg cert_file "$cert_dir/fullchain.cer" \
            --arg key_file "$cert_dir/cert.key" \
            '{
                Core: $core,
                ApiHost: $api_host,
                ApiKey: $api_key,
                NodeID: $node_id,
                NodeType: $node_type,
                Hysteria2ConfigPath: $hy2_cfg,
                Timeout: 30,
                ListenIP: "",
                SendIP: "0.0.0.0",
                DeviceOnlineMinTraffic: 200,
                ReportMinTraffic: 0,
                LimitConfig: {
                    AbuseGuardConfig: {
                        Enable: true,
                        WindowSeconds: 10,
                        MaxClientConnections: 20,
                        MaxOutboundConnections: 300,
                        MaxDistinctDestinations: 256,
                        MaxDistinctIPTargets: 128,
                        BlockSeconds: 60,
                        MaxTrackedUsers: 10000
                    }
                },
                CertConfig: {
                    CertMode: $certmode,
                    RejectUnknownSni: false,
                    CertDomain: $certdomain,
                    CertFile: $cert_file,
                    KeyFile: $key_file,
                    Email: "v2bx@github.com",
                    Provider: "cloudflare",
                    DNSEnv: { EnvName: "env1" }
                }
            }
            + (if $api_protocol != "" then { ApiProtocol: $api_protocol } else {} end)
            + (if $entry_tag != "" then { EntryTag: $entry_tag } else {} end)')
        node_config="${node_config},"
    fi
    nodes_config+=("$node_config")
}

build_cores_json() {
    local cfg_dir="${1:-/etc/V2bX}"
    local cores_config="["
    if [ "$core_xray" = true ]; then
        cores_config+="
    {
        \"Type\": \"xray\",
        \"Log\": {
            \"Level\": \"error\",
            \"AccessPath\": \"none\",
            \"ErrorPath\": \"none\"
        },
        \"OutboundConfigPath\": \"${cfg_dir}/custom_outbound.json\",
        \"RouteConfigPath\": \"${cfg_dir}/route.json\"
    },"
    fi
    if [ "$core_hysteria2" = true ]; then
        cores_config+="
    {
        \"Type\": \"hysteria2\",
        \"Log\": {
            \"Level\": \"warn\",
            \"Output\": \"/var/log/V2bX/hy2.log\"
        }
    },"
    fi
    cores_config+="]"
    echo "$cores_config" | sed 's/},]$/}]/'
}

generate_config_file() {
    local cfg_dir="${V2BX_CONFIG_DIR:-/etc/V2bX}"
    echo -e "${yellow}V2bX 配置文件生成向导 (将覆盖现有 config.json)${plain}"
    echo -e "${red}请阅读以下注意事项：${plain}"
    echo -e "${red}1. 生成的配置文件会保存到 ${cfg_dir}/config.json${plain}"
    echo -e "${red}2. 原来的配置文件会保存到 ${cfg_dir}/config.json.bak${plain}"
    echo -e "${red}3. 如需保留现有节点并追加新节点，请使用 V2bX addnode${plain}"
    echo -e "${red}4. 使用此功能生成的配置文件会自带审计，确定继续？(y/n)${plain}"
    read -rp "请输入：" continue_prompt
    if [[ "$continue_prompt" =~ ^[Nn][Oo]? ]]; then
        return 0
    fi

    nodes_config=()
    local first_node=true fixed_api_info=false
    core_xray=false
    core_hysteria2=false

    while true; do
        if [ "$first_node" = true ]; then
            read -rp "请输入机场网址(https://example.com)：" ApiHost
            read -rp "请输入面板对接API Key：" ApiKey
            read -rp "是否设置固定的机场网址和API Key？(y/n)" fixed_api
            if [ "$fixed_api" = "y" ] || [ "$fixed_api" = "Y" ]; then
                fixed_api_info=true
                echo -e "${red}成功固定地址${plain}"
            fi
            first_node=false
            add_node_config
        else
            read -rp "是否继续添加节点配置？(回车继续，输入n或no退出)" continue_adding_node
            if [[ "$continue_adding_node" =~ ^[Nn][Oo]? ]]; then
                break
            elif [ "$fixed_api_info" = false ]; then
                read -rp "请输入机场网址(https://example.com)：" ApiHost
                read -rp "请输入面板对接API Key：" ApiKey
            fi
            add_node_config
        fi
    done

    local cores_config
    cores_config=$(build_cores_json "$cfg_dir")

    mkdir -p "$cfg_dir" /var/log/V2bX
    chmod 0750 /var/log/V2bX

    local nodes_config_str="${nodes_config[*]}"
    local formatted_nodes_config="${nodes_config_str%,}"
    local staged_cfg
    staged_cfg=$(mktemp "$cfg_dir/.config.gen.XXXXXX")
    cat <<EOF > "$staged_cfg"
{
    "Log": {
        "Level": "warn",
        "Output": "/var/log/V2bX/v2bx.log"
    },
    "Cores": $cores_config,
    "Nodes": [$formatted_nodes_config]
}
EOF
    if ! jq empty "$staged_cfg" >/dev/null 2>&1; then
        rm -f -- "$staged_cfg"
        echo -e "${red}错误：生成的配置 JSON 校验失败，未覆盖原配置。${plain}"
        return 1
    fi
    if [[ -f "$cfg_dir/config.json" ]]; then
        cp -a "$cfg_dir/config.json" "$cfg_dir/config.json.bak"
    fi
    mv -f -- "$staged_cfg" "$cfg_dir/config.json"

    write_xray_aux_files "$cfg_dir" 1
    write_hy2_aux_files "$cfg_dir" 1

    echo -e "${green}V2bX 配置文件生成完成,正在重新启动服务${plain}"
    if [[ "${V2BX_SKIP_RESTART:-0}" != "1" ]]; then
        v2bx restart
    fi
}

append_node_config() {
    local cfg_dir="${V2BX_CONFIG_DIR:-/etc/V2bX}"
    local config_path="$cfg_dir/config.json"
    command -v jq >/dev/null 2>&1 || {
        echo -e "${red}错误：缺少 jq，无法安全追加节点配置。请先安装 jq。${plain}"
        return 1
    }
    [[ -f "$config_path" && ! -L "$config_path" ]] || {
        echo -e "${red}错误：未找到现有配置文件 $config_path，请先运行 V2bX generate 生成初始配置。${plain}"
        return 1
    }
    if ! jq -e '(.Cores | type) == "array" and (.Nodes | type) == "array"' "$config_path" >/dev/null 2>&1; then
        echo -e "${red}错误：现有 $config_path 不是合法的 JSON（需包含 Cores 和 Nodes 数组）。${plain}"
        return 1
    fi

    echo -e "${yellow}V2bX 追加节点向导 (保留现有节点与自定义设置)${plain}"
    nodes_config=()
    local first_node=true fixed_api_info=false default_host default_key
    core_xray=false
    core_hysteria2=false
    default_host=$(jq -r '.Nodes[-1].ApiHost // empty' "$config_path" 2>/dev/null || true)
    default_key=$(jq -r '.Nodes[-1].ApiKey // empty' "$config_path" 2>/dev/null || true)

    while true; do
        if [ "$first_node" = true ]; then
            if [[ -n "$default_host" ]]; then
                read -rp "请输入机场网址 [回车复用 ${default_host}]：" ApiHost
                [[ -z "$ApiHost" ]] && ApiHost="$default_host"
            else
                read -rp "请输入机场网址(https://example.com)：" ApiHost
            fi
            if [[ -n "$default_key" ]]; then
                read -rp "请输入面板对接API Key [回车复用上一个节点]：" ApiKey
                [[ -z "$ApiKey" ]] && ApiKey="$default_key"
            else
                read -rp "请输入面板对接API Key：" ApiKey
            fi
            read -rp "是否设置固定的机场网址和API Key？(y/n)" fixed_api
            if [ "$fixed_api" = "y" ] || [ "$fixed_api" = "Y" ]; then
                fixed_api_info=true
            fi
            first_node=false
            add_node_config
        else
            read -rp "是否继续追加节点？(回车继续，输入n或no退出)" continue_adding_node
            if [[ "$continue_adding_node" =~ ^[Nn][Oo]? ]]; then
                break
            elif [ "$fixed_api_info" = false ]; then
                read -rp "请输入机场网址 [回车复用 ${ApiHost}]：" next_host
                [[ -n "$next_host" ]] && ApiHost="$next_host"
                read -rp "请输入面板对接API Key [回车复用上一个节点]：" next_key
                [[ -n "$next_key" ]] && ApiKey="$next_key"
            fi
            add_node_config
        fi
    done

    local nodes_config_str="${nodes_config[*]}"
    local formatted_nodes_config="${nodes_config_str%,}"
    local new_nodes_json="[$formatted_nodes_config]"
    local new_cores_json
    new_cores_json=$(build_cores_json "$cfg_dir")

    local staged
    staged=$(mktemp "$cfg_dir/.config.append.XXXXXX")
    if ! jq --argjson new_nodes "$new_nodes_json" --argjson new_cores "$new_cores_json" '
        .Nodes += $new_nodes
        | reduce $new_cores[] as $c (.;
            if any(.Cores[]; .Type == $c.Type) then .
            else .Cores += [$c]
            end)
    ' "$config_path" > "$staged" || ! jq empty "$staged" >/dev/null 2>&1; then
        rm -f -- "$staged"
        echo -e "${red}错误：合并节点配置失败，未修改原配置文件 $config_path。${plain}"
        return 1
    fi

    # 仅在缺失时补齐辅助文件，绝不覆盖用户已自定义的文件
    if [ "$core_xray" = true ]; then
        write_xray_aux_files "$cfg_dir" 0
    fi
    if [ "$core_hysteria2" = true ]; then
        write_hy2_aux_files "$cfg_dir" 0
    fi

    cp -a "$config_path" "$config_path.bak"
    chmod --reference="$config_path" "$staged" 2>/dev/null || chmod 0600 "$staged"
    mv -f -- "$staged" "$config_path"

    local added_count total_count
    added_count=$(jq 'length' <<<"$new_nodes_json")
    total_count=$(jq '.Nodes | length' "$config_path")
    echo -e "${green}成功追加 ${added_count} 个节点（当前共 ${total_count} 个节点），原配置已备份至 ${config_path}.bak${plain}"

    if [[ "${V2BX_SKIP_RESTART:-0}" != "1" ]]; then
        read -rp "是否现在重启 V2bX 以加载新节点？(y/n, 默认y): " do_restart
        if [[ -z "$do_restart" || "$do_restart" == [Yy] ]]; then
            v2bx restart
        fi
    fi
}
