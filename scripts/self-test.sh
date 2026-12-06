#!/usr/bin/env bash
# 自测：构建、CLI、配置校验、超时/TLS/代理降级、历史清理、UI 断言、应用包与真实窗口检测
set -uo pipefail
cd "$(dirname "$0")/.."

pass=0
fail=0
warn=0
work=$(mktemp -d "${TMPDIR:-/tmp}/net-monitor-selftest.XXXXXX")
work=$(cd "$work" && pwd -P)
server_pid=""
app_pid=""

cleanup() {
    [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null
    [ -n "$app_pid" ] && kill "$app_pid" 2>/dev/null
    rm -rf "$work"
}
trap cleanup EXIT

ok()   { pass=$((pass + 1)); printf 'PASS %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }
hint() { warn=$((warn + 1)); printf 'WARN %s\n' "$1"; }
section() { printf '\n== %s\n' "$1"; }

# expect_contains <描述> <输出> <期望片段>
expect_contains() {
    if printf '%s' "$2" | grep -qF -- "$3"; then
        ok "$1（$3）"
    else
        bad "$1：期望包含「$3」，实际「$(printf '%s' "$2" | tr '\n' ' ' | head -c 260)」"
    fi
}

write_config() { printf '%s' "$2" > "$work/$1.json"; }
run_check() { NET_MONITOR_CONFIG="$work/$1.json" "$bin" --check 2>&1; }
# patch_config <名字> <python 语句，操作变量 base>：以 base.json 为起点生成新配置
patch_config() {
    python3 - "$work/$1.json" "$work/base.json" "$2" <<'PY'
import json, sys
path, base_path, patch = sys.argv[1], sys.argv[2], sys.argv[3]
base = json.loads(open(base_path, encoding="utf-8").read())
exec(patch)
open(path, "w", encoding="utf-8").write(json.dumps(base, ensure_ascii=False, indent=2))
PY
}

section "1. 构建"
if swift build -c release >"$work/build.log" 2>&1; then
    ok "swift build -c release"
else
    bad "swift build 失败"; tail -20 "$work/build.log"; exit 1
fi
bin=$(swift build -c release --show-bin-path)/net-monitor
version=$(tr -d '[:space:]' < VERSION)

section "2. 版本与默认配置生成"
expect_contains "--version 输出可用版本号" "$(cd /tmp && "$bin" --version 2>&1)" "0.0.0"
write_config basic '{"targets": [{"name": "外网", "url": "https://www.google.com/"}], "trust_env": false}'
basic_out=$(run_check basic)
printed_path=$(printf '%s' "$basic_out" | sed -n 's/^config: //p' | head -1)
if [ -n "$printed_path" ] && [ "$printed_path" -ef "$work/basic.json" ]; then
    ok "配置路径指向指定文件: $printed_path"
else
    bad "配置路径不符: $printed_path"
fi
expect_contains "探测结果输出" "$basic_out" "外网"
if [ -f "$work/history.db" ]; then ok "创建 history.db"; else bad "未创建 history.db"; fi
if command -v sqlite3 >/dev/null 2>&1; then
    rows=$(sqlite3 "$work/history.db" "select count(*) from probe_history" 2>/dev/null)
    if [ "${rows:-0}" -ge 1 ]; then ok "写入探测历史（$rows 行）"; else bad "历史条数异常：${rows:-0}"; fi
fi

section "3. 配置校验"
write_config base '{"targets": [{"name": "A", "url": "https://a.example.com/"}], "trust_env": false}'
patch_config unknown 'base["foo"] = 1'
patch_config bad_url 'base["targets"] = [{"name": "A", "url": "ftp://x"}]'
patch_config dup 'base["targets"] = [{"name": "A", "url": "https://a.com"}, {"name": "A", "url": "https://b.com"}]'
patch_config empty_targets 'base["targets"] = []'
patch_config threshold 'base["good_ms"] = 500; base["warn_ms"] = 100'
patch_config bad_type 'base["opacity"] = "high"'
patch_config bool_number 'base["interval_seconds"] = True'
patch_config bad_api 'base["mihomo_api"] = "127.0.0.1:9097"'
patch_config bad_socket_type 'base["mihomo_socket"] = 9097'
printf 'not json{' > "$work/broken.json"

expect_contains "未知键" "$(run_check unknown)" '未知配置项：foo'
expect_contains "URL 协议" "$(run_check bad_url)" '必须以 http:// 或 https:// 开头'
expect_contains "重名" "$(run_check dup)" 'name 不能重复'
expect_contains "空 targets" "$(run_check empty_targets)" '必须是非空数组'
expect_contains "阈值倒置" "$(run_check threshold)" 'warn_ms` 不能小于 `good_ms'
expect_contains "类型校验" "$(run_check bad_type)" 'opacity` 必须是数字'
expect_contains "布尔当数字" "$(run_check bool_number)" 'interval_seconds` 必须是数字'
expect_contains "mihomo_api 格式" "$(run_check bad_api)" '留空或以 http:// 、https:// 开头'
expect_contains "mihomo_socket 类型" "$(run_check bad_socket_type)" 'mihomo_socket` 必须是字符串'
expect_contains "非法 JSON" "$(run_check broken)" '不是合法 JSON'

section "4. 超时 / TLS / 代理降级"
if openssl req -x509 -newkey rsa:2048 -nodes -keyout "$work/key.pem" -out "$work/cert.pem" \
    -days 1 -subj "/CN=localhost" >/dev/null 2>&1; then
    SELFTEST_WORK="$work" python3 scripts/test-servers.py >"$work/servers.log" 2>&1 &
    server_pid=$!
    disown "$server_pid" 2>/dev/null || true
    for _ in $(seq 1 30); do
        if nc -z 127.0.0.1 18443 >/dev/null 2>&1 && nc -z 127.0.0.1 18099 >/dev/null 2>&1; then break; fi
        sleep 0.2
    done

    write_config timeout '{"targets": [{"name": "挂起", "url": "http://127.0.0.1:18099/"}], "timeout_seconds": 1, "trust_env": false}'
    expect_contains "超时映射" "$(run_check timeout)" '超时'

    write_config tls_on '{"targets": [{"name": "自签", "url": "https://127.0.0.1:18443/"}], "verify_tls": true, "trust_env": false}'
    expect_contains "自签证书被拒（verify_tls=true）" "$(run_check tls_on)" 'TLS 握手/证书失败'

    write_config tls_off '{"targets": [{"name": "自签", "url": "https://127.0.0.1:18443/"}], "verify_tls": false, "trust_env": false}'
    expect_contains "verify_tls=false 放行" "$(run_check tls_off)" 'ok=true'

    write_config proxy_through '{"targets": [{"name": "示例", "url": "http://example.com/"}], "timeout_seconds": 2, "trust_env": true}'
    expect_contains "trust_env=true 走代理（静默代理 → 超时）" "$(HTTP_PROXY=http://127.0.0.1:18099 HTTPS_PROXY=http://127.0.0.1:18099 run_check proxy_through)" '超时'

    write_config proxy_bypass '{"targets": [{"name": "示例", "url": "http://example.com/"}], "timeout_seconds": 2, "trust_env": false}'
    expect_contains "trust_env=false 不走代理（直连成功）" "$(HTTP_PROXY=http://127.0.0.1:18099 HTTPS_PROXY=http://127.0.0.1:18099 run_check proxy_bypass)" 'ok=true'
else
    hint "openssl 不可用，跳过超时/TLS/代理用例"
fi

section "5. 历史保留"
write_config prune '{"targets": [{"name": "P", "url": "https://example.com/"}], "history_hours": 2, "trust_env": false}'
run_check prune >/dev/null 2>&1
if command -v sqlite3 >/dev/null 2>&1; then
    sqlite3 "$work/history.db" "insert into probe_history (recorded_at, name, url, ok, latency_ms, detail) values (strftime('%s','now') - 36000, 'OLD', 'https://old.example.com', 1, 10, 'HTTP 200')" 2>/dev/null
    before=$(sqlite3 "$work/history.db" "select count(*) from probe_history where name='OLD'" 2>/dev/null)
    run_check prune >/dev/null 2>&1
    after=$(sqlite3 "$work/history.db" "select count(*) from probe_history where name='OLD'" 2>/dev/null)
    if [ "${before:-0}" -eq 1 ] && [ "${after:-1}" -eq 0 ]; then
        ok "超期记录被清理（1 → 0）"
    else
        bad "超期清理异常（before=${before:-?} after=${after:-?}）"
    fi
fi

section "6. UI 断言（--ui-smoke）"
ui_out=$(NET_MONITOR_CONFIG="$work/ui.json" "$bin" --ui-smoke 2>&1)
ui_status=$?
printf '%s\n' "$ui_out" | sed 's/^/    /'
if [ "$ui_status" -eq 0 ]; then ok "--ui-smoke 全部通过"; else bad "--ui-smoke 失败，退出码 $ui_status"; fi
if printf '%s' "$ui_out" | grep -qF 'FAIL'; then bad "--ui-smoke 存在 FAIL 断言"; else ok "无 FAIL 断言"; fi

section "7. 应用包"
if ./scripts/build-app.sh >"$work/app-build.log" 2>&1; then
    ok "build-app.sh 构建成功"
else
    bad "build-app.sh 失败"; tail -20 "$work/app-build.log"
fi
app="dist/Net Monitor.app"
plist="$app/Contents/Info.plist"
if [ -d "$app" ]; then
    ok "生成 .app"
    plist_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist" 2>/dev/null)
    [ "$plist_version" = "$version" ] && ok "Info.plist 版本与 VERSION 一致: $plist_version" || bad "版本不一致: plist=$plist_version VERSION=$version"
    [ "$(/usr/libexec/PlistBuddy -c "Print :LSUIElement" "$plist" 2>/dev/null)" = "true" ] && ok "LSUIElement=true（菜单栏应用）" || bad "LSUIElement 不为 true"
    [ -f "$app/Contents/Resources/AppIcon.icns" ] && ok "内嵌 AppIcon.icns" || bad "缺少 AppIcon.icns"
    if codesign --verify --strict "$app" >/dev/null 2>&1; then ok "codesign 校验通过（ad-hoc）"; else bad "codesign 校验失败"; fi
    zip_file=$(ls dist/net-monitor-swift-*-macos-*.zip 2>/dev/null | head -1)
    if [ -n "$zip_file" ]; then
        unzip -t "$zip_file" >/dev/null 2>&1 && ok "zip 完整性" || bad "zip 损坏"
        zip_kb=$(du -k "$zip_file" | cut -f1)
        [ "$zip_kb" -lt 5000 ] && ok "zip 体积 ${zip_kb}KB < 5MB" || bad "zip 体积异常：${zip_kb}KB"
    else
        bad "未生成 zip"
    fi
else
    bad "未生成 .app"
fi

section "8. 真实窗口（CGWindowList）"
write_config window '{"targets": [{"name": "外网", "url": "https://www.google.com/"}], "trust_env": false}'
if [ -x "$app/Contents/MacOS/NetMonitor" ]; then
    NET_MONITOR_CONFIG="$work/window.json" "$app/Contents/MacOS/NetMonitor" >"$work/app.log" 2>&1 &
    app_pid=$!
    disown "$app_pid" 2>/dev/null || true
    sleep 4
    window_out=$(swift scripts/window-probe.swift 2>&1)
    printf '%s\n' "$window_out" | sed 's/^/    /'
    expect_contains "主进程可见窗口" "$window_out" 'window owner='
    expect_contains "窗口宽度 230（展开态，与 FloatingWindow.expandedWidth 一致）" "$window_out" 'width=230'
    expect_contains "窗口在置顶层级" "$window_out" 'layer=3'
    expect_contains "包内 --version 为 VERSION" "$("$app/Contents/MacOS/NetMonitor" --version 2>&1)" "$version"
    kill "$app_pid" 2>/dev/null
    app_pid=""
    sleep 1
    if [ -s "$work/history.db" ]; then ok "应用包运行期间写入历史"; else hint "应用包运行期间未写入历史（可能探测全部失败）"; fi
else
    bad "应用包不可执行"
fi

printf '\n== 汇总\n通过 %d / 失败 %d / 跳过 %d\n' "$pass" "$fail" "$warn"
if [ "$fail" -eq 0 ]; then
    exit 0
fi
exit 1
