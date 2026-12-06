import Foundation

enum AppInfo {
    static let name = "网络监控"
    static let identifier = "io.github.gdnwxf.net-monitor-swift"

    static var version: String {
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            return version
        }
        return "0.0.0"
    }
}
