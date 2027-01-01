#!/usr/bin/env bash
set -Eeuo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/initconfig.sh"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

assert_protocol() {
    local core="$1" choice="$2" expected="$3" actual
    actual=$(protocol_from_choice "$core" "$choice") || fail "$core choice $choice was rejected"
    [[ "$actual" == "$expected" ]] || fail "$core choice $choice produced $actual"
}

assert_protocol xray 1 shadowsocks
assert_protocol xray 2 vless
assert_protocol xray 3 vmess
assert_protocol xray 4 trojan
assert_protocol xray 5 tuic
assert_protocol xray 6 anytls
assert_protocol hysteria2 1 hysteria2
assert_protocol hysteria2 5 hysteria2
! protocol_from_choice sing 1 >/dev/null 2>&1 || fail "removed sing core was accepted"
! protocol_from_choice xray 7 >/dev/null 2>&1 || fail "xray accepted unknown choice 7"

command -v jq >/dev/null 2>&1 || fail "jq is required"
tmp_dir=$(mktemp -d)
trap 'rm -rf -- "$tmp_dir"' EXIT

write_xray_aux_files "$tmp_dir" 1
write_hy2_aux_files "$tmp_dir" 1

jq -e '
    length == 3
    and (.[0] | .tag == "IPv4_out" and .protocol == "freedom" and .streamSettings.sockopt.domainStrategy == "UseIPv4v6")
    and (.[1] | .tag == "IPv6_out" and .protocol == "freedom" and .streamSettings.sockopt.domainStrategy == "UseIPv6")
    and (.[2] | .tag == "block" and .protocol == "freedom" and .settings.firewall[0].action == "block")
    and ([.[] | (.protocol // "" | ascii_downcase) == "blackhole"] | any | not)
' "$tmp_dir/custom_outbound.json" >/dev/null || fail "Xray custom_outbound.json is invalid"

jq -e '
    .domainStrategy == "IPIfNonMatch"
    and (.rules | length == 5)
    and ([.rules[].type] | all(. == "field"))
    and (.rules[0] | .outboundTag == "IPv4_out" and .ip == ["192.0.0.9/32", "192.0.0.10/32"])
    and (.rules[1] | .outboundTag == "block" and (.ip | index("192.0.0.0/24")) != null)
    and (.rules[2] | .network == "tcp" and .port == "25")
    and (.rules[3].protocol == ["bittorrent"])
    and (.rules[4] | .outboundTag == "IPv4_out" and .network == "udp,tcp")
    and ([.rules[] | has("domain")] | any | not)
' "$tmp_dir/route.json" >/dev/null || fail "Xray route is invalid"

grep -q '^  maxStreamReceiveWindow: 4194304$' "$tmp_dir/hy2config.yaml" || fail "Hy2 stream window changed"
grep -q '^  maxConnReceiveWindow: 16777216$' "$tmp_dir/hy2config.yaml" || fail "Hy2 connection window changed"
grep -q '^  maxIncomingStreams: 256$' "$tmp_dir/hy2config.yaml" || fail "Hy2 stream cap changed"
! grep -Eq '^[[:space:]]*acl:|reject\((geosite|geoip):cn\)' "$tmp_dir/hy2config.yaml" || fail "legacy Hy2 China ACL returned"

[[ $(grep -c 'ReportMinTraffic: 0' "$repo_dir/initconfig.sh") -eq 2 ]] || fail "ReportMinTraffic is not emitted for both cores"
! grep -q 'MinReportTraffic' "$repo_dir/initconfig.sh" || fail "obsolete MinReportTraffic remains"
! grep -q 'sing_origin\.json' "$repo_dir/initconfig.sh" || fail "obsolete sing_origin.json remains"
! grep -q 'MaxDistinctPorts: 16' "$repo_dir/initconfig.sh" || fail "aggressive MaxDistinctPorts: 16 remains"
grep -q 'MaxDistinctDestinations: 256' "$repo_dir/initconfig.sh" || fail "updated MaxDistinctDestinations default missing"
grep -q 'MaxDistinctIPTargets: 128' "$repo_dir/initconfig.sh" || fail "updated MaxDistinctIPTargets default missing"
grep -q 'BlockSeconds: 60' "$repo_dir/initconfig.sh" || fail "updated BlockSeconds default missing"
grep -q '\\"Level\\": \\"error\\"' "$repo_dir/initconfig.sh" || fail "Xray error log level missing"
grep -q '\\"AccessPath\\": \\"none\\"' "$repo_dir/initconfig.sh" || fail "Xray AccessPath none missing"
grep -q '\\"Output\\": \\"/var/log/V2bX/hy2.log\\"' "$repo_dir/initconfig.sh" || fail "native Hy2 bounded log output is absent"
grep -q '"Output": "/var/log/V2bX/v2bx.log"' "$repo_dir/initconfig.sh" || fail "main bounded log output is absent"

# Verify append_node_config preserves existing nodes/fields, escapes special JSON chars, and adds missing core.
append_dir="$tmp_dir/append"
mkdir -p "$append_dir"
cat > "$append_dir/config.json" <<'EOF'
{
  "Log": {"Level": "warn", "Output": "/var/log/V2bX/v2bx.log"},
  "PprofPort": 6060,
  "Cores": [{"Type": "xray", "Log": {"Level": "error"}}],
  "Nodes": [{"Core": "xray", "ApiHost": "https://panel.example", "ApiKey": "k1", "NodeID": 10, "NodeType": "vless"}]
}
EOF
V2BX_CONFIG_DIR="$append_dir" V2BX_SKIP_RESTART=1 append_node_config <<'EOF'

key"with\special
n
2
22
3
hy2.example.com

edge-gz-01
n
EOF
jq -e '
    .PprofPort == 6060
    and (.Nodes | length == 2)
    and (.Nodes[0].NodeID == 10 and .Nodes[0].NodeType == "vless")
    and (.Nodes[1].NodeID == 22 and .Nodes[1].Core == "hysteria2" and .Nodes[1].NodeType == "hysteria2" and .Nodes[1].EntryTag == "edge-gz-01" and .Nodes[1].ApiHost == "https://panel.example" and .Nodes[1].ApiKey == "key\"with\\special")
    and ([.Cores[].Type] | index("xray") != null and index("hysteria2") != null and length == 2)
' "$append_dir/config.json" >/dev/null || fail "append_node_config failed to merge cleanly"
[[ -f "$append_dir/config.json.bak" ]] || fail "append_node_config did not create config.json.bak"
[[ -f "$append_dir/hy2config.yaml" ]] || fail "append_node_config did not create missing hy2config.yaml"

echo "PASS: config generator protocol matrix, templates, and append_node_config"
