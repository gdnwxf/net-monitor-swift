import AppKit

private let containerFill = NSColor(srgbRed: 22 / 255, green: 27 / 255, blue: 34 / 255, alpha: 235 / 255)
private let containerBorder = NSColor(white: 1, alpha: 26 / 255)

final class DotView: NSView {
    var color: NSColor = StatusPalette.unknown {
        didSet { needsDisplay = true }
    }

    private let diameter: CGFloat

    init(diameter: CGFloat = 8) {
        self.diameter = diameter
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: diameter).isActive = true
        heightAnchor.constraint(equalToConstant: diameter).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: diameter / 2, yRadius: diameter / 2).fill()
    }
}

/// 圆角背景容器，同时负责拖动窗口与右键菜单。
final class RoundedContainerView: NSView {
    var onDragEnd: (() -> Void)?
    var onContextMenu: (() -> NSMenu)?

    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        containerFill.setFill()
        path.fill()
        containerBorder.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = onContextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStartMouse, let dragStartOrigin, let window else { return }
        let current = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(
            x: dragStartOrigin.x + (current.x - dragStartMouse.x),
            y: dragStartOrigin.y + (current.y - dragStartMouse.y)
        ))
    }

    override func mouseUp(with event: NSEvent) {
        if dragStartMouse != nil { onDragEnd?() }
        dragStartMouse = nil
        dragStartOrigin = nil
    }
}

final class TargetRowView: NSView {
    private let target: Target
    private let dot = DotView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "检测中…")
    private let routeLabel = NSTextField(labelWithString: "—")

    init(target: Target) {
        self.target = target
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        nameLabel.stringValue = target.name
        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.textColor = StatusPalette.textMuted
        nameLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        valueLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        valueLabel.alignment = .right
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.maximumNumberOfLines = 1
        valueLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        valueLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true

        routeLabel.font = .systemFont(ofSize: 10)
        routeLabel.textColor = StatusPalette.routeMuted
        routeLabel.lineBreakMode = .byTruncatingTail
        routeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for view in [dot, nameLabel, valueLabel, routeLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor),
            dot.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            valueLabel.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            valueLabel.leadingAnchor.constraint(greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: 8),
            routeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            routeLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            routeLabel.topAnchor.constraint(equalTo: dot.bottomAnchor, constant: 1),
            routeLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        update(result: nil, config: Config.default)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    func update(result: ProbeResult?, config: Config) {
        let color = resultColor(result, config: config)
        dot.color = color
        valueLabel.stringValue = formatLatency(result)
        valueLabel.textColor = color
        routeLabel.stringValue = result?.route ?? "—"
        let detail = result?.detail ?? "等待检测"
        toolTip = "\(target.url)\n\(detail)\(result?.tooltipLine ?? "")"
    }

    var debugValue: String { valueLabel.stringValue }

    var debugRoute: String { routeLabel.stringValue }

    /// 行内关键位置（窗口坐标），用于对齐断言。
    var debugFrames: (dotMinX: CGFloat, valueMaxX: CGFloat, rowMaxX: CGFloat) {
        let originX = convert(bounds, to: nil).origin.x
        let dotMinX = dot.convert(dot.bounds, to: nil).minX
        let valueMaxX = originX + valueLabel.alignmentRect(forFrame: valueLabel.frame).maxX
        return (dotMinX, valueMaxX, originX + bounds.width)
    }
}

final class FloatingWindow: NSPanel {
    static let expandedWidth: CGFloat = 280
    static let compactWidth: CGFloat = 224

    var onHide: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onOpenConfig: (() -> Void)?
    var onReloadConfig: (() -> Void)?
    var onQuit: (() -> Void)?

    private(set) var config: Config
    private var collapsed: Bool
    private var results: [String: ProbeResult] = [:]
    private var rows: [String: TargetRowView] = [:]
    private var cycleIndex = 0
    private var cycleTimer: Timer?

    private let container = RoundedContainerView()
    private let contentStack = NSStackView()
    private let headerRow = NSStackView()
    private let compactRow = NSStackView()
    private let rowsStack = NSStackView()
    private let headerDot = DotView()
    private let compactDot = DotView()
    private let titleLabel = NSTextField(labelWithString: AppInfo.name)
    private let compactName = NSTextField(labelWithString: "等待检测")
    private let compactValue = NSTextField(labelWithString: "–")

    init(config: Config) {
        self.config = config
        self.collapsed = UserDefaults.standard.bool(forKey: "window.collapsed")
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: FloatingWindow.expandedWidth, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = config.alwaysOnTop ? .floating : .normal
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        title = AppInfo.name
        alphaValue = config.opacity
        container.onDragEnd = { [weak self] in self?.savePosition() }
        container.onContextMenu = { [weak self] in self?.makeContextMenu() ?? NSMenu() }
        contentView = container
        buildUI()
        rebuildRows()
        applyCollapsed(collapsed)
        restorePosition()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // MARK: - UI

    private func buildUI() {
        contentStack.orientation = .vertical
        contentStack.spacing = 2
        contentStack.alignment = .leading
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            contentStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            contentStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 7),
            contentStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])

        headerDot.color = StatusPalette.unknown
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = StatusPalette.textPrimary
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headerRow.orientation = .horizontal
        headerRow.spacing = 7
        headerRow.alignment = .centerY
        headerRow.setViews([
            headerDot,
            titleLabel,
            headerSpacer,
            makeIconButton("▲", tooltip: "折叠为单行", action: #selector(collapseTapped)),
            makeIconButton("×", tooltip: "隐藏到托盘", action: #selector(closeTapped)),
        ], in: .leading)

        compactName.font = .systemFont(ofSize: 12)
        compactName.textColor = StatusPalette.textSecondary
        compactValue.font = .systemFont(ofSize: 12, weight: .semibold)
        let compactSpacer = NSView()
        compactSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        compactRow.orientation = .horizontal
        compactRow.spacing = 7
        compactRow.alignment = .centerY
        compactRow.setViews([
            compactDot,
            compactName,
            compactValue,
            compactSpacer,
            makeIconButton("▼", tooltip: "展开列表", action: #selector(expandTapped)),
            makeIconButton("×", tooltip: "隐藏到托盘", action: #selector(closeTapped)),
        ], in: .leading)

        rowsStack.orientation = .vertical
        rowsStack.spacing = 0
        rowsStack.alignment = .leading

        contentStack.setViews([headerRow, compactRow, rowsStack], in: .leading)
        NSLayoutConstraint.activate([
            headerRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            compactRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            rowsStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
        ])
        updateTitleTooltip()
    }

    private func makeIconButton(_ title: String, tooltip: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.bezelStyle = .inline
        button.font = .systemFont(ofSize: 13)
        button.contentTintColor = StatusPalette.routeMuted
        button.toolTip = tooltip
        button.focusRingType = .none
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 22).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        appendItem(to: menu, title: "立即检测", action: #selector(refreshTapped))
        appendItem(to: menu, title: collapsed ? "展开列表" : "折叠为单行", action: #selector(toggleCollapseTapped))
        menu.addItem(.separator())
        appendItem(to: menu, title: "打开配置文件", action: #selector(openConfigTapped))
        appendItem(to: menu, title: "重载配置", action: #selector(reloadConfigTapped))
        menu.addItem(.separator())
        appendItem(to: menu, title: "隐藏到托盘", action: #selector(closeTapped))
        appendItem(to: menu, title: "退出", action: #selector(quitTapped))
        return menu
    }

    private func appendItem(to menu: NSMenu, title: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    private func updateTitleTooltip() {
        titleLabel.toolTip = String(
            format: "检测间隔 %gs · 超时 %gs · 双击折叠/展开",
            config.intervalSeconds,
            config.timeoutSeconds
        )
    }

    // MARK: - 数据

    func apply(_ results: [ProbeResult]) {
        self.results = Dictionary(results.map { ($0.name, $0) }, uniquingKeysWith: { _, latest in latest })
        refreshRows()
        updateOverall()
        if collapsed { showCompact(advance: false) }
    }

    func applyConfig(_ newConfig: Config) {
        let wasVisible = isVisible
        config = newConfig
        level = newConfig.alwaysOnTop ? .floating : .normal
        alphaValue = newConfig.opacity
        results = [:]
        rebuildRows()
        updateOverall()
        updateTitleTooltip()
        applyCollapsed(collapsed)
        if wasVisible { orderFrontRegardless() }
    }

    private func rebuildRows() {
        for view in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        rows = [:]
        for target in config.targets {
            let row = TargetRowView(target: target)
            rows[target.name] = row
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        refreshRows()
    }

    private func refreshRows() {
        for target in config.targets {
            rows[target.name]?.update(result: results[target.name], config: config)
        }
    }

    private func updateOverall() {
        let ordered = config.targets.map { results[$0.name] }
        headerDot.color = overallColor(ordered, config: config)
    }

    // MARK: - 折叠

    func applyCollapsed(_ collapsed: Bool) {
        self.collapsed = collapsed
        UserDefaults.standard.set(collapsed, forKey: "window.collapsed")
        headerRow.isHidden = collapsed
        rowsStack.isHidden = collapsed
        compactRow.isHidden = !collapsed
        cycleTimer?.invalidate()
        cycleTimer = nil
        if collapsed {
            cycleIndex = 0
            showCompact(advance: false)
            let interval = max(0.5, config.cycleSeconds)
            cycleTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                self?.showCompact(advance: true)
            }
        } else {
            container.toolTip = nil
        }
        resizeToFit()
    }

    private func showCompact(advance: Bool) {
        let targets = config.targets
        guard !targets.isEmpty else { return }
        if advance { cycleIndex = (cycleIndex + 1) % targets.count }
        cycleIndex %= targets.count
        let target = targets[cycleIndex]
        let result = results[target.name]
        let color = resultColor(result, config: config)
        compactDot.color = color
        compactName.stringValue = target.name
        compactValue.stringValue = formatCompact(result)
        compactValue.textColor = color
        let detail = result?.detail ?? "等待检测"
        container.toolTip = "\(target.url)\n\(detail)\(result?.tooltipLine ?? "")"
    }

    // MARK: - 尺寸与位置

    private func resizeToFit() {
        let width = collapsed ? FloatingWindow.compactWidth : FloatingWindow.expandedWidth
        container.layoutSubtreeIfNeeded()
        let height = container.fittingSize.height
        let origin = frame.origin
        setContentSize(NSSize(width: width, height: height))
        setFrameOrigin(origin)
        container.layoutSubtreeIfNeeded()
    }

    private func restorePosition() {
        resizeToFit()
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let defaults = UserDefaults.standard
        var origin: NSPoint
        if defaults.object(forKey: "window.x") != nil {
            origin = NSPoint(x: defaults.double(forKey: "window.x"), y: defaults.double(forKey: "window.y"))
        } else {
            origin = NSPoint(x: visible.maxX - frame.width - 24, y: visible.maxY - frame.height - 24)
        }
        origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
        origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
        setFrameOrigin(origin)
    }

    private func savePosition() {
        UserDefaults.standard.set(frame.origin.x, forKey: "window.x")
        UserDefaults.standard.set(frame.origin.y, forKey: "window.y")
    }

    /// 供 `--ui-smoke` 校验布局与文案。
    var debugSnapshot: [String] {
        config.targets.map { target in
            let row = rows[target.name]
            return "\(target.name)\(row?.debugValue ?? "-")\(row?.debugRoute ?? "-")"
        }
    }

    var debugCompact: String { "\(compactName.stringValue)\(compactValue.stringValue)" }

    /// 供 `--ui-smoke` 校验行内对齐（窗口坐标）。
    var debugRowFrames: [(dotMinX: CGFloat, valueMaxX: CGFloat, rowMaxX: CGFloat)] {
        config.targets.compactMap { rows[$0.name]?.debugFrames }
    }

    var debugHeaderDotMinX: CGFloat {
        headerDot.convert(headerDot.bounds, to: nil).minX
    }

    // MARK: - Actions

    @objc private func collapseTapped() { applyCollapsed(true) }
    @objc private func expandTapped() { applyCollapsed(false) }
    @objc private func toggleCollapseTapped() { applyCollapsed(!collapsed) }
    @objc private func closeTapped() { onHide?() }
    @objc private func refreshTapped() { onRefresh?() }
    @objc private func openConfigTapped() { onOpenConfig?() }
    @objc private func reloadConfigTapped() { onReloadConfig?() }
    @objc private func quitTapped() { onQuit?() }
}
