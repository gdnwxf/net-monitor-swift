import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var config: Config!
    private var configPath: URL!
    private var history: HistoryStore?
    private var window: FloatingWindow!
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var pendingProbe: DispatchWorkItem?
    private var probing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let loaded = try ConfigLoader.load()
            config = loaded.config
            configPath = loaded.path
        } catch {
            presentFatal(error.localizedDescription)
            return
        }

        history = HistoryStore(url: configPath.deletingLastPathComponent().appendingPathComponent("history.db"))
        history?.prune(retentionHours: config.historyHours)

        buildStatusItem()
        buildWindow()
        scheduleProbe(after: 0)
    }

    func applicationWillTerminate(_ notification: Notification) {
        pendingProbe?.cancel()
        history?.close()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - 构建

    private func buildWindow() {
        window = FloatingWindow(config: config)
        window.onHide = { [weak self] in self?.hideWindow() }
        window.onRefresh = { [weak self] in self?.refreshNow() }
        window.onOpenConfig = { [weak self] in self?.openConfig() }
        window.onReloadConfig = { [weak self] in self?.reloadConfig() }
        window.onQuit = { [weak self] in self?.quit() }
        window.orderFrontRegardless()
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = IconMaker.statusItemImage(color: StatusPalette.unknown)
        item.button?.imagePosition = .imageOnly
        item.button?.toolTip = AppInfo.name

        let menu = NSMenu()
        menu.delegate = self
        let toggle = menuItem("隐藏悬浮窗", action: #selector(toggleWindow))
        menu.addItem(toggle)
        toggleItem = toggle
        menu.addItem(menuItem("立即检测", action: #selector(refreshNow)))
        menu.addItem(.separator())
        menu.addItem(menuItem("重载配置", action: #selector(reloadConfigFromMenu)))
        menu.addItem(menuItem("打开配置文件", action: #selector(openConfig)))
        menu.addItem(.separator())
        menu.addItem(menuItem("退出", action: #selector(quit)))

        item.menu = menu
        statusItem = item
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        toggleItem?.title = window.isVisible ? "隐藏悬浮窗" : "显示悬浮窗"
    }

    // MARK: - 探测

    private func scheduleProbe(after delay: Double) {
        pendingProbe?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.runProbeRound() }
        pendingProbe = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func runProbeRound() {
        guard !probing, let config, let history else { return }
        probing = true
        DispatchQueue.global().async {
            let results = ProbeRunner.probeAll(config: config)
            history.append(results, historyHours: config.historyHours)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.probing = false
                self.apply(results)
                self.scheduleProbe(after: self.config.intervalSeconds)
            }
        }
    }

    private func apply(_ results: [ProbeResult]) {
        window.apply(results)
        let color = overallColor(results.map { Optional($0) }, config: config)
        statusItem?.button?.image = IconMaker.statusItemImage(color: color)
        let lines = [AppInfo.name] + results.map { "\($0.name)  \(formatLatency($0))" }
        statusItem?.button?.toolTip = lines.joined(separator: "\n")
    }

    // MARK: - Actions

    @objc private func refreshNow() {
        scheduleProbe(after: 0)
    }

    @objc private func toggleWindow() {
        if window.isVisible {
            hideWindow()
        } else {
            showWindow()
        }
    }

    private func hideWindow() {
        window.orderOut(nil)
    }

    private func showWindow() {
        window.orderFrontRegardless()
        refreshNow()
    }

    @objc private func openConfig() {
        NSWorkspace.shared.open(configPath)
    }

    @objc private func reloadConfigFromMenu() {
        reloadConfig()
    }

    private func reloadConfig() {
        do {
            let loaded = try ConfigLoader.load(path: configPath)
            config = loaded.config
            configPath = loaded.path
            history?.prune(retentionHours: config.historyHours)
            window.applyConfig(config)
            statusItem?.button?.image = IconMaker.statusItemImage(color: StatusPalette.unknown)
            statusItem?.button?.toolTip = "\(AppInfo.name)\n检测中…"
            probing = false
            scheduleProbe(after: 0)
        } catch {
            let alert = NSAlert()
            alert.messageText = "配置错误"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    @objc private func quit() {
        pendingProbe?.cancel()
        NSApp.terminate(nil)
    }

    private func presentFatal(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "配置错误"
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.runModal()
        NSApp.terminate(nil)
    }
}
