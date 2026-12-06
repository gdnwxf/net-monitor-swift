import Foundation

/// `--check`：不开窗口跑一轮探测，用于命令行验证与冒烟测试。
enum SelfCheck {
    static func run() -> Int32 {
        do {
            let loaded = try ConfigLoader.load()
            let config = loaded.config
            print("config: \(loaded.path.path)")
            let history = HistoryStore(
                url: loaded.path.deletingLastPathComponent().appendingPathComponent("history.db")
            )
            history.prune(retentionHours: config.historyHours)
            let results = ProbeRunner.probeAll(config: config)
            history.append(results, historyHours: config.historyHours)
            history.close()
            for result in results {
                let latency = result.latencyMs.map { String(format: "%.1f", $0) } ?? "-"
                print("\(result.name)\tok=\(result.ok)\tlatency=\(latency)\troute=\(result.route ?? "-")\t\(result.detail)")
            }
            return results.contains(where: { $0.ok }) ? 0 : 1
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 2
        }
    }
}
