import AppKit

enum StatusPalette {
    static let good = NSColor(srgbRed: 0x3f / 255, green: 0xb9 / 255, blue: 0x50 / 255, alpha: 1)
    static let warn = NSColor(srgbRed: 0xd2 / 255, green: 0x99 / 255, blue: 0x22 / 255, alpha: 1)
    static let bad = NSColor(srgbRed: 0xf8 / 255, green: 0x51 / 255, blue: 0x49 / 255, alpha: 1)
    static let unknown = NSColor(srgbRed: 0x6e / 255, green: 0x76 / 255, blue: 0x81 / 255, alpha: 1)

    static let surface = NSColor(srgbRed: 0x0d / 255, green: 0x11 / 255, blue: 0x17 / 255, alpha: 1)
    static let textPrimary = NSColor(srgbRed: 0xe6 / 255, green: 0xed / 255, blue: 0xf3 / 255, alpha: 1)
    static let textSecondary = NSColor(srgbRed: 0xc9 / 255, green: 0xd1 / 255, blue: 0xd9 / 255, alpha: 1)
    static let textMuted = NSColor(srgbRed: 0x9a / 255, green: 0xa4 / 255, blue: 0xb2 / 255, alpha: 1)
    static let routeMuted = NSColor(srgbRed: 0x6e / 255, green: 0x76 / 255, blue: 0x81 / 255, alpha: 1)

    static func severity(_ color: NSColor) -> Int {
        if color.isEqual(unknown) { return 0 }
        if color.isEqual(good) { return 1 }
        if color.isEqual(warn) { return 2 }
        return 3
    }
}

func resultColor(_ result: ProbeResult?, config: Config) -> NSColor {
    guard let result else { return StatusPalette.unknown }
    guard result.ok, let latency = result.latencyMs else { return StatusPalette.bad }
    if latency <= Double(config.goodMs) { return StatusPalette.good }
    if latency <= Double(config.warnMs) { return StatusPalette.warn }
    return StatusPalette.bad
}

func formatLatency(_ result: ProbeResult?) -> String {
    guard let result else { return "检测中…" }
    guard result.ok, let latency = result.latencyMs else {
        return result.detail.isEmpty ? "失败" : result.detail
    }
    return latency < 10 ? String(format: "%.1f ms", latency) : String(format: "%.0f ms", latency)
}

func formatCompact(_ result: ProbeResult?) -> String {
    guard let result else { return "–" }
    guard result.ok, result.latencyMs != nil else { return "失败" }
    return formatLatency(result)
}

func overallColor(_ results: [ProbeResult?], config: Config) -> NSColor {
    if results.isEmpty || results.allSatisfy({ $0 == nil }) { return StatusPalette.unknown }
    let colors = results.map { resultColor($0, config: config) }
    return colors.max(by: { StatusPalette.severity($0) < StatusPalette.severity($1) }) ?? StatusPalette.unknown
}
