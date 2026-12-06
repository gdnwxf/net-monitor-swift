#!/usr/bin/env bash
# 编译并打包 macOS .app，产出可上传的 zip（只在 macOS 上运行）
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(tr -d '[:space:]' < VERSION)
arch=$(uname -m)

swift build -c release
bin="$(swift build -c release --show-bin-path)/net-monitor"

mkdir -p build dist
"$bin" --make-icns build/AppIcon.icns

app="dist/Net Monitor.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/NetMonitor"
cp build/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
sed "s/__VERSION__/$version/g" Support/Info.plist > "$app/Contents/Info.plist"

if ! codesign --force --sign - "$app" >/dev/null 2>&1; then
    echo "警告: ad-hoc 签名失败，未签名应用首次启动可能被 Gatekeeper 拦截" >&2
fi

zip_name="net-monitor-swift-${version}-macos-${arch}.zip"
rm -f "dist/${zip_name}"
ditto -c -k --keepParent --norsrc --noextattr "$app" "dist/${zip_name}"
echo "产物: dist/${zip_name} ($(du -h "dist/${zip_name}" | cut -f1))"
