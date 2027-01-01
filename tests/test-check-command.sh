#!/usr/bin/env bash
set -Eeuo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

grep -Fq '"check") check_config_health ;;' "$repo_dir/V2bX.sh" || {
    echo "FAIL: V2bX.sh does not wire check subcommand to check_config_health" >&2
    exit 1
}

red='' green='' yellow='' plain=''
eval "$(awk '/^check_config_health\(\) \{/,/^}$/' "$repo_dir/V2bX.sh")"
declare -F check_config_health >/dev/null || {
    echo "FAIL: failed to load check_config_health from V2bX.sh" >&2
    exit 1
}

tmp_dir=$(mktemp -d)
trap 'rm -rf -- "$tmp_dir"' EXIT

stub_bin="$tmp_dir/V2bX"
printf '#!/usr/bin/env bash\nexit 0\n' > "$stub_bin"
chmod +x "$stub_bin"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

run_case() {
    local name="$1" expected_rc="$2" must_contain="$3"
    local dir="$tmp_dir/$name"
    mkdir -p "$dir"
    local out rc=0
    out=$(V2BX_CONFIG_DIR="$dir" V2BX_BIN_PATH="$stub_bin" check_config_health 2>&1) || rc=$?
    if [[ "$expected_rc" == "0" && $rc -ne 0 ]]; then
        fail "$name exited $rc, expected 0:\n$out"
    fi
    if [[ "$expected_rc" == "nonzero" && $rc -eq 0 ]]; then
        fail "$name exited 0, expected non-zero:\n$out"
    fi
    [[ "$out" == *"$must_contain"* ]] || fail "$name output missing '$must_contain':\n$out"
}

# 1. Healthy config
mkdir -p "$tmp_dir/ok"
cat > "$tmp_dir/ok/config.json" <<'EOF'
{
  "Cores": [{"Type": "xray"}, {"Type": "hysteria2"}],
  "Nodes": [{"Core": "xray", "CertConfig": {"CertMode": "none"}}]
}
EOF
cat > "$tmp_dir/ok/custom_outbound.json" <<'EOF'
[{"tag": "block", "protocol": "freedom", "settings": {"firewall": [{"action": "block"}]}}]
EOF
cat > "$tmp_dir/ok/accesslog.json" <<'EOF'
{"QueueCapacity": 20000, "QueueMaxBytes": 16777216, "BatchSize": 1000, "BatchMaxBytes": 1048576}
EOF
run_case ok 0 "错误 0 项，警告 0 项"

# 2. Legacy blackhole warns but passes
mkdir -p "$tmp_dir/legacy-bh"
cp "$tmp_dir/ok/config.json" "$tmp_dir/legacy-bh/config.json"
cat > "$tmp_dir/legacy-bh/custom_outbound.json" <<'EOF'
[{"tag": "block", "protocol": "blackhole"}]
EOF
run_case legacy-bh 0 "错误 0 项，警告 1 项"

# 3. Removed sing core fails
mkdir -p "$tmp_dir/bad-sing"
cat > "$tmp_dir/bad-sing/config.json" <<'EOF'
{"Cores": [{"Type": "sing"}], "Nodes": []}
EOF
run_case bad-sing nonzero "sing"

# 4. Out-of-bounds accesslog.json fails
mkdir -p "$tmp_dir/bad-al"
cp "$tmp_dir/ok/config.json" "$tmp_dir/bad-al/config.json"
cat > "$tmp_dir/bad-al/accesslog.json" <<'EOF'
{"BatchSize": 99999}
EOF
run_case bad-al nonzero "配额超出范围"

echo "PASS: test-check-command.sh (4 scenarios)"
