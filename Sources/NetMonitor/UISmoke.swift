import AppKit

/// `--ui-smoke`：构建真实悬浮窗、注入假数据、验证折叠/轮播/重载/隐藏，不需要截图。
enum UISmoke {
    static func run() -> Int32 {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        var failures = 0

        func check(_ condition: Bool, _ label: String, _ detail: String = "") {
            let suffix = detail.isEmpty ? "" : "：\(detail)"
            if condition {
                print("PASS \(label)\(suffix)")
            } else {
                failures += 1
                print("FAIL \(label)\(suffix)")
            }
        }

        func pump(_ seconds: TimeInterval) {
            RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        }

        do {
            let loaded = try ConfigLoader.load()
            let config = loaded.config
            let window = FloatingWindow(config: config)
            window.orderFrontRegardless()
            pump(0.3)

            check(window.isVisible, "窗口可见")
            check(abs(window.frame.width - FloatingWindow.expandedWidth) < 0.5, "展开宽度", "\(window.frame.width)")
            check(window.frame.height > 60, "展开高度", "\(window.frame.height)")
            check(window.level == (config.alwaysOnTop ? .floating : .normal), "置顶层级", "\(window.level.rawValue)")
            check(abs(window.alphaValue - config.opacity) < 0.01, "透明度", "\(window.alphaValue)")

            let fake = config.targets.enumerated().map { index, target in
                ProbeResult(
                    name: target.name,
                    url: target.url,
                    ok: index != 0,
                    latencyMs: index == 0 ? nil : Double(80 + index * 200),
                    detail: index == 0 ? "超时" : "HTTP 200",
                    route: index == 0 ? nil : "机场 → 日本-1"
                )
            }
            window.apply(fake)
            pump(0.3)
            let snapshot = window.debugSnapshot
            check(snapshot.count == config.targets.count, "列表行数", "\(snapshot.count)")
            check(snapshot.first?.contains("超时") == true, "失败行文案", snapshot.first ?? "")
            check(
                snapshot.dropFirst().allSatisfy { $0.contains("机场 → 日本-1") },
                "线路列文案",
                snapshot.joined(separator: " / ")
            )

            window.contentView?.layoutSubtreeIfNeeded()
            let frames = window.debugRowFrames
            let dotXs = frames.map(\.dotMinX)
            let headerDotX = window.debugHeaderDotMinX
            check(
                dotXs.allSatisfy { abs($0 - (dotXs.first ?? 0)) < 1 },
                "各行圆点左对齐",
                dotXs.map { String(format: "%.1f", $0) }.joined(separator: ", ")
            )
            check(
                dotXs.allSatisfy { abs($0 - headerDotX) < 1 },
                "行圆点与标题圆点同列",
                String(format: "header=%.1f rows=%@", headerDotX, dotXs.map { String(format: "%.1f", $0) }.description)
            )
            let rightGaps = frames.map { $0.rowMaxX - $0.valueMaxX }
            check(
                rightGaps.allSatisfy { abs($0 - (rightGaps.first ?? 0)) < 1 && $0 < 16 },
                "数值右对齐",
                frames.map { String(format: "dot=%.1f value=%.1f row=%.1f", $0.dotMinX, $0.valueMaxX, $0.rowMaxX) }.joined(separator: " | ")
            )

            if let snapshotPath = ProcessInfo.processInfo.environment["UI_SNAPSHOT"], !snapshotPath.isEmpty {
                window.contentView?.layoutSubtreeIfNeeded()
                if let view = window.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: URL(fileURLWithPath: snapshotPath + "-expanded"))
                        print("snapshot: \(snapshotPath)-expanded")
                    }
                }
            }

            window.applyCollapsed(true)
            pump(0.3)
            check(abs(window.frame.width - FloatingWindow.compactWidth) < 0.5, "折叠宽度", "\(window.frame.width)")
            check(window.frame.height < 60, "折叠高度", "\(window.frame.height)")
            if let snapshotPath = ProcessInfo.processInfo.environment["UI_SNAPSHOT"], !snapshotPath.isEmpty {
                window.contentView?.layoutSubtreeIfNeeded()
                if let view = window.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: URL(fileURLWithPath: snapshotPath + "-compact"))
                        print("snapshot: \(snapshotPath)-compact")
                    }
                }
            }

            let firstCompact = window.debugCompact
            pump(config.cycleSeconds + 0.8)
            let nextCompact = window.debugCompact
            check(firstCompact != nextCompact, "折叠轮播", "\(firstCompact) → \(nextCompact)")

            var changed = config
            changed.targets = Array(config.targets.prefix(2))
            changed.opacity = 0.5
            changed.alwaysOnTop = false
            window.applyCollapsed(false)
            window.applyConfig(changed)
            pump(0.4)
            check(window.debugSnapshot.count == 2, "重载后行数", "\(window.debugSnapshot.count)")
            check(abs(window.alphaValue - 0.5) < 0.01, "重载后透明度", "\(window.alphaValue)")
            check(window.level == .normal, "重载后取消置顶", "\(window.level.rawValue)")

            window.orderOut(nil)
            pump(0.2)
            check(!window.isVisible, "隐藏成功")
            window.orderFrontRegardless()
            pump(0.2)
            check(window.isVisible, "再次显示")

            if failures == 0 {
                print("ui-smoke: OK")
                return 0
            }
            print("ui-smoke: \(failures) 项失败")
            return 1
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 2
        }
    }
}
