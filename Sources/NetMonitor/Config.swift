import Foundation

struct Target: Equatable {
    let name: String
    let url: String
}

enum ConfigError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

struct Config: Equatable {
    var intervalSeconds: Double
    var timeoutSeconds: Double
    var cycleSeconds: Double
    var historyHours: Double
    var goodMs: Int
    var warnMs: Int
    var verifyTls: Bool
    var trustEnv: Bool
    var alwaysOnTop: Bool
    var opacity: Double
    var mihomoSocket: String
    var mihomoApi: String
    var mihomoSecret: String
    var targets: [Target]
}

extension Config {
    static let defaultTargets: [Target] = [
        Target(name: "内网", url: "https://xxx.com"),
        Target(name: "外网", url: "https://www.xxx.com/"),
        Target(name: "跳板机", url: "https://xxx.com/login"),
    ]

    static let `default` = Config(
        intervalSeconds: 3,
        timeoutSeconds: 5,
        cycleSeconds: 2,
        historyHours: 2,
        goodMs: 150,
        warnMs: 400,
        verifyTls: true,
        trustEnv: true,
        alwaysOnTop: true,
        opacity: 0.94,
        mihomoSocket: "",
        mihomoApi: "",
        mihomoSecret: "",
        targets: defaultTargets
    )

    static let orderedKeys = [
        "interval_seconds", "timeout_seconds", "cycle_seconds", "history_hours",
        "good_ms", "warn_ms", "verify_tls", "trust_env", "always_on_top", "opacity",
        "mihomo_socket", "mihomo_api", "mihomo_secret", "targets",
    ]

    static func defaultDictionary() -> [String: Any] {
        [
            "interval_seconds": `default`.intervalSeconds,
            "timeout_seconds": `default`.timeoutSeconds,
            "cycle_seconds": `default`.cycleSeconds,
            "history_hours": `default`.historyHours,
            "good_ms": `default`.goodMs,
            "warn_ms": `default`.warnMs,
            "verify_tls": `default`.verifyTls,
            "trust_env": `default`.trustEnv,
            "always_on_top": `default`.alwaysOnTop,
            "opacity": `default`.opacity,
            "mihomo_socket": `default`.mihomoSocket,
            "mihomo_api": `default`.mihomoApi,
            "mihomo_secret": `default`.mihomoSecret,
            "targets": `default`.targets.map { ["name": $0.name, "url": $0.url] },
        ]
    }

    /// 首次启动写入的默认配置：手写模板，保证字段顺序与数字不出现浮点精度噪声。
    static func defaultJSONText() -> String {
        let config = `default`
        let targets = config.targets
            .map { "    {\n      \"name\": \"\($0.name)\",\n      \"url\": \"\($0.url)\"\n    }" }
            .joined(separator: ",\n")
        return """
        {
          \"interval_seconds\": \(numberText(config.intervalSeconds)),
          \"timeout_seconds\": \(numberText(config.timeoutSeconds)),
          \"cycle_seconds\": \(numberText(config.cycleSeconds)),
          \"history_hours\": \(numberText(config.historyHours)),
          \"good_ms\": \(config.goodMs),
          \"warn_ms\": \(config.warnMs),
          \"verify_tls\": \(config.verifyTls),
          \"trust_env\": \(config.trustEnv),
          \"always_on_top\": \(config.alwaysOnTop),
          \"opacity\": \(numberText(config.opacity)),
          \"mihomo_socket\": \"\(config.mihomoSocket)\",
          \"mihomo_api\": \"\(config.mihomoApi)\",
          \"mihomo_secret\": \"\(config.mihomoSecret)\",
          \"targets\": [
        \(targets)
          ]
        }

        """
    }

    private static func numberText(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%g", value)
    }
}

enum ConfigLoader {
    static func defaultDirectory() -> URL {
        if Bundle.main.bundleIdentifier != nil {
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/net-monitor", isDirectory: true)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    }

    static func defaultPath() -> URL {
        if let override = ProcessInfo.processInfo.environment["NET_MONITOR_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath).standardizedFileURL
        }
        return defaultDirectory().appendingPathComponent("config.json")
    }

    static func load(path: URL? = nil) throws -> (config: Config, path: URL) {
        let configPath = path ?? defaultPath()
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: configPath.path) {
            try fileManager.createDirectory(
                at: configPath.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Config.defaultJSONText().write(to: configPath, atomically: true, encoding: .utf8)
        }

        let data: Data
        do {
            data = try Data(contentsOf: configPath)
        } catch {
            throw ConfigError.message("无法读取 \(configPath.path)：\(error.localizedDescription)")
        }

        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ConfigError.message("\(configPath.path) 不是合法 JSON：\(error.localizedDescription)")
        }
        guard let object = raw as? [String: Any] else {
            throw ConfigError.message("\(configPath.path) 顶层必须是 JSON 对象")
        }

        let unknown = object.keys.filter { !Config.orderedKeys.contains($0) }.sorted()
        if !unknown.isEmpty {
            throw ConfigError.message("未知配置项：\(unknown.joined(separator: ", "))")
        }

        var merged = Config.defaultDictionary()
        for (key, value) in object { merged[key] = value }
        return (try build(from: merged), configPath)
    }

    private static func build(from data: [String: Any]) throws -> Config {
        let goodMs = Int(try number(data, "good_ms", minimum: 0))
        let warnMs = Int(try number(data, "warn_ms", minimum: 0))
        if warnMs < goodMs {
            throw ConfigError.message("`warn_ms` 不能小于 `good_ms`")
        }
        let opacity = try number(data, "opacity", minimum: 0.2)
        if opacity > 1.0 {
            throw ConfigError.message("`opacity` 不能大于 1")
        }
        return Config(
            intervalSeconds: try number(data, "interval_seconds", minimum: 0.2),
            timeoutSeconds: try number(data, "timeout_seconds", minimum: 0.5),
            cycleSeconds: try number(data, "cycle_seconds", minimum: 0.5),
            historyHours: try number(data, "history_hours", minimum: 0.1),
            goodMs: goodMs,
            warnMs: warnMs,
            verifyTls: try boolean(data, "verify_tls"),
            trustEnv: try boolean(data, "trust_env"),
            alwaysOnTop: try boolean(data, "always_on_top"),
            opacity: opacity,
            mihomoSocket: try text(data, "mihomo_socket"),
            mihomoApi: try optionalURL(data, "mihomo_api"),
            mihomoSecret: try text(data, "mihomo_secret"),
            targets: try targets(try value(data, "targets"))
        )
    }

    private static func value(_ data: [String: Any], _ key: String) throws -> Any {
        guard let value = data[key] else {
            throw ConfigError.message("缺少配置项：`\(key)`")
        }
        return value
    }

    private static func number(_ data: [String: Any], _ key: String, minimum: Double) throws -> Double {
        guard let value = try value(data, key) as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else {
            throw ConfigError.message("`\(key)` 必须是数字")
        }
        let number = value.doubleValue
        if number < minimum {
            throw ConfigError.message("`\(key)` 不能小于 \(formatted(minimum))")
        }
        return number
    }

    private static func boolean(_ data: [String: Any], _ key: String) throws -> Bool {
        guard let value = try value(data, key) as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else {
            throw ConfigError.message("`\(key)` 必须是 true 或 false")
        }
        return value.boolValue
    }

    private static func text(_ data: [String: Any], _ key: String) throws -> String {
        guard let value = try value(data, key) as? String else {
            throw ConfigError.message("`\(key)` 必须是字符串")
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func optionalURL(_ data: [String: Any], _ key: String) throws -> String {
        let url = try text(data, key)
        if !url.isEmpty && !url.hasPrefix("http://") && !url.hasPrefix("https://") {
            throw ConfigError.message("`\(key)` 留空或以 http:// 、https:// 开头")
        }
        return url
    }

    private static func targets(_ raw: Any) throws -> [Target] {
        guard let items = raw as? [Any], !items.isEmpty else {
            throw ConfigError.message("`targets` 必须是非空数组")
        }
        var targets: [Target] = []
        for (offset, item) in items.enumerated() {
            let index = offset + 1
            guard let object = item as? [String: Any] else {
                throw ConfigError.message("`targets[\(index)]` 必须是对象")
            }
            guard let name = object["name"] as? String,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ConfigError.message("`targets[\(index)].name` 必须是非空字符串")
            }
            guard let url = object["url"] as? String,
                  url.hasPrefix("http://") || url.hasPrefix("https://") else {
                throw ConfigError.message("`targets[\(index)].url` 必须以 http:// 或 https:// 开头")
            }
            targets.append(Target(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                url: url.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        if Set(targets.map(\.name)).count != targets.count {
            throw ConfigError.message("`targets` 中的 name 不能重复")
        }
        return targets
    }

    private static func formatted(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}
