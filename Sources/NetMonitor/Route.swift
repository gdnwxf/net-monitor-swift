import Foundation

/// 通过 mihomo external-controller 查询探测请求当前实际使用的线路。
struct RouteResolver {
    let config: Config

    private static let timeout: TimeInterval = 1.5

    func route(forHost host: String) -> String? {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, let body = fetchConnections() else { return nil }
        guard let payload = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let connections = payload["connections"] as? [[String: Any]] else { return nil }

        var matched: [String: Any]?
        for connection in connections {
            guard let metadata = connection["metadata"] as? [String: Any],
                  let host = metadata["host"] as? String,
                  host.lowercased() == normalized else { continue }
            let start = connection["start"] as? String ?? ""
            if matched == nil || start > ((matched?["start"] as? String) ?? "") {
                matched = connection
            }
        }
        guard let chains = matched?["chains"] as? [String] else { return nil }
        return RouteResolver.format(chains)
    }

    static func format(_ chains: [String]) -> String? {
        let values = chains.filter { !$0.isEmpty }
        guard !values.isEmpty else { return nil }
        if values.allSatisfy({ $0.uppercased() == "DIRECT" }) { return "直连" }
        return values.reversed().joined(separator: " → ")
    }

    private func fetchConnections() -> Data? {
        for socketPath in socketCandidates() where FileManager.default.fileExists(atPath: socketPath) {
            if let body = unixGet(path: "/connections", socketPath: socketPath) {
                return body
            }
        }
        if !config.mihomoApi.isEmpty {
            return tcpGet(path: "/connections")
        }
        return nil
    }

    private func socketCandidates() -> [String] {
        if !config.mihomoSocket.isEmpty { return [config.mihomoSocket] }
        return [
            "/var/run/clash-verge-service/users/\(getuid())/verge-mihomo.sock",
            NSTemporaryDirectory() + "verge-mihomo.sock",
        ]
    }

    private func unixGet(path: String, socketPath: String) -> Data? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let pathBytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count < capacity else { return nil }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { destination in
                for (index, byte) in pathBytes.enumerated() { destination[index] = CChar(bitPattern: byte) }
                destination[pathBytes.count] = 0
            }
        }

        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, size) }
        }
        guard connected == 0 else { return nil }

        var timeval = timeval(tv_sec: 1, tv_usec: 500_000)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeval, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeval, socklen_t(MemoryLayout<timeval>.size))

        let request = "GET \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"
        let sent = request.withCString { send(descriptor, $0, strlen($0), 0) }
        guard sent > 0 else { return nil }

        var raw = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(descriptor, &buffer, buffer.count, 0)
            if count <= 0 { break }
            raw.append(contentsOf: buffer[0..<count])
        }
        return RouteResolver.parseHTTP(raw)
    }

    private func tcpGet(path: String) -> Data? {
        let base = config.mihomoApi.hasSuffix("/") ? String(config.mihomoApi.dropLast()) : config.mihomoApi
        guard let url = URL(string: base + path) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = RouteResolver.timeout
        if !config.mihomoSecret.isEmpty {
            request.setValue("Bearer \(config.mihomoSecret)", forHTTPHeaderField: "Authorization")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var body: Data?
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = RouteResolver.timeout
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                body = data
            }
            semaphore.signal()
        }.resume()
        if semaphore.wait(timeout: .now() + RouteResolver.timeout + 0.5) == .timedOut {
            session.invalidateAndCancel()
            return nil
        }
        session.finishTasksAndInvalidate()
        return body
    }

    private static func parseHTTP(_ raw: Data) -> Data? {
        guard let separator = raw.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = raw.subdata(in: raw.startIndex..<separator.lowerBound)
        guard let headText = String(data: head, encoding: .isoLatin1) else { return nil }
        let statusLine = headText.split(separator: "\r\n").first.map(String.init) ?? ""
        guard statusLine.contains(" 200 ") else { return nil }
        var body = raw.subdata(in: separator.upperBound..<raw.endIndex)
        if headText.lowercased().contains("transfer-encoding: chunked") {
            body = dechunk(body)
        }
        return body
    }

    private static func dechunk(_ body: Data) -> Data {
        var result = Data()
        var index = body.startIndex
        while index < body.endIndex {
            guard let lineEnd = body[index...].range(of: Data("\r\n".utf8)) else { break }
            let sizeLine = String(decoding: body[index..<lineEnd.lowerBound], as: UTF8.self)
            let sizeText = sizeLine.split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            let start = lineEnd.upperBound
            guard let end = body.index(start, offsetBy: size, limitedBy: body.endIndex) else { break }
            result.append(body[start..<end])
            index = body.index(end, offsetBy: 2, limitedBy: body.endIndex) ?? body.endIndex
        }
        return result
    }
}
