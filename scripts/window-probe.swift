import CoreGraphics
import Foundation

// 列出指定进程的可见窗口（不需屏幕录制权限，只用 owner 名与 bounds）。
let expected = Set(["NetMonitor", "Net Monitor", "net-monitor", "网络监控"])
let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    print("无法读取窗口列表")
    exit(2)
}

var found = 0
for window in windows {
    guard let owner = window[kCGWindowOwnerName as String] as? String else { continue }
    let normalized = owner.replacingOccurrences(of: " ", with: "")
    guard expected.contains(owner) || normalized == "NetMonitor" else { continue }
    let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let width = (bounds["Width"] as? Double) ?? 0
    let height = (bounds["Height"] as? Double) ?? 0
    let layer = (window[kCGWindowLayer as String] as? Int) ?? -1
    print("window owner=\(owner) width=\(Int(width)) height=\(Int(height)) layer=\(layer)")
    found += 1
}

if found == 0 {
    print("no window")
    exit(1)
}
print("windows=\(found)")
