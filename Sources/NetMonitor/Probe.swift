import Foundation

struct ProbeResult {
    let name: String
    let url: String
    let ok: Bool
    let latencyMs: Double?
    let detail: String
    let route: String?

    var tooltipLine: String {
        route.map { "\n线路：\($0)" } ?? ""
    }
}

enum ProbeRunner {
    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        let networkDomains = [NSURLErrorDomain, "kCFErrorDomainCFNetwork"]
        guard networkDomains.contains(nsError.domain) else {
            let text = nsError.localizedDescription
            return text.isEmpty ? "连接失败" : String(text.prefix(80))
        }
        switch nsError.code {
        case NSURLErrorTimedOut:
            return "超时"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
             NSURLErrorClientCertificateRequired:
            return "TLS 握手/证书失败"
        case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed,
             NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet,
             NSURLErrorCannotLoadFromNetwork:
            return "连接失败"
        case -1002, -310, -311:
            // kCFURLErrorCannotConnectToProxy / HTTPSProxyConnectionFailure / SOCKSProxyConnectionFailure
            return "代理连接失败"
        case NSURLErrorBadURL, NSURLErrorUnsupportedURL:
            return "URL 无效"
        default:
            return "连接失败"
        }
    }

    /// 并发探测全部目标，返回顺序与配置一致。
    static func probeAll(config: Config) -> [ProbeResult] {
        let lock = NSLock()
        var results = [ProbeResult?](repeating: nil, count: config.targets.count)
        let group = DispatchGroup()
        for (index, target) in config.targets.enumerated() {
            group.enter()
            DispatchQueue.global().async {
                let result = SessionProbe(config: config, target: target).run()
                lock.lock()
                results[index] = result
                lock.unlock()
                group.leave()
            }
        }
        group.wait()
        return results.compactMap { $0 }
    }
}

/// 同步探测单个目标：计时到收到响应头为止，并在连接关闭前查询 mihomo 线路。
private final class SessionProbe: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate {
    private let config: Config
    private let target: Target
    private let semaphore = DispatchSemaphore(value: 0)
    private var session: URLSession?
    private var started = DispatchTime.now()
    private var latencyMs: Double?
    private var statusCode: Int?
    private var failure: Error?
    private var route: String?

    init(config: Config, target: Target) {
        self.config = config
        self.target = target
        super.init()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = config.timeoutSeconds
        configuration.timeoutIntervalForResource = config.timeoutSeconds
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.connectionProxyDictionary = SessionProbe.proxyDictionary(for: config)
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func run() -> ProbeResult {
        guard let url = URL(string: target.url) else {
            return failureResult("URL 无效")
        }
        started = DispatchTime.now()
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("net-monitor/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        session?.dataTask(with: request).resume()

        if semaphore.wait(timeout: .now() + config.timeoutSeconds + 0.5) == .timedOut {
            session?.invalidateAndCancel()
            return failureResult("超时")
        }
        session?.invalidateAndCancel()
        if let failure {
            return failureResult(ProbeRunner.describe(failure))
        }
        guard let latencyMs, let statusCode else {
            return failureResult("超时")
        }
        return ProbeResult(
            name: target.name,
            url: target.url,
            ok: true,
            latencyMs: latencyMs,
            detail: "HTTP \(statusCode)",
            route: route
        )
    }

    private func failureResult(_ detail: String) -> ProbeResult {
        ProbeResult(name: target.name, url: target.url, ok: false, latencyMs: nil, detail: detail, route: nil)
    }

    private func elapsedMs() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
    }

    private static func proxyDictionary(for config: Config) -> [AnyHashable: Any]? {
        guard config.trustEnv else { return [:] }
        var dictionary: [AnyHashable: Any] = [:]
        let environment = ProcessInfo.processInfo.environment
        if let http = environment["HTTP_PROXY"] ?? environment["http_proxy"], let proxy = parseProxy(http) {
            dictionary["HTTPEnable"] = 1
            dictionary["HTTPProxy"] = proxy.host
            dictionary["HTTPPort"] = proxy.port
        }
        let https = environment["HTTPS_PROXY"] ?? environment["https_proxy"]
            ?? environment["ALL_PROXY"] ?? environment["all_proxy"]
        if let https, let proxy = parseProxy(https) {
            dictionary["HTTPSEnable"] = 1
            dictionary["HTTPSProxy"] = proxy.host
            dictionary["HTTPSPort"] = proxy.port
        }
        return dictionary.isEmpty ? nil : dictionary
    }

    private static func parseProxy(_ raw: String) -> (host: String, port: Int)? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "://") {
            text = String(text[range.upperBound...])
        }
        if let at = text.lastIndex(of: "@") {
            text = String(text[text.index(after: at)...])
        }
        text = text.split(separator: "/").first.map(String.init) ?? text
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let host = parts.first, !host.isEmpty else { return nil }
        let port = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        return (String(host), port)
    }

    // MARK: - URLSession delegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        latencyMs = elapsedMs()
        statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        let host = (response.url ?? URL(string: target.url))?.host ?? ""
        route = RouteResolver(config: config).route(forHost: host)
        completionHandler(.cancel)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard !config.verifyTls,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, statusCode == nil, failure == nil, (error as? URLError)?.code != .cancelled {
            failure = error
        }
        semaphore.signal()
    }
}
