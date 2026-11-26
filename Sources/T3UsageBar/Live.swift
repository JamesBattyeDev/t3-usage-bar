import Foundation

private let home = FileManager.default.homeDirectoryForCurrentUser
let tokenFile = home.appendingPathComponent("Library/Application Support/T3 Usage Bar/token")
private let runtimeFile = home.appendingPathComponent(".t3/userdata/server-runtime.json")
private let t3CLI = home.appendingPathComponent(".t3/bin/t3")

enum LiveStatus { case connecting, live, offline, notPaired, rejected }

private struct Frame: Decodable {
    struct Providers: Decodable { let providers: [Lossy<CacheFile>]? }
    struct Event: Decodable {
        let version: Int?
        let type: String?
        let config: Providers?
        let payload: Providers?
    }
    struct Exit: Decodable {
        let tag: String?
        let value: Providers?
        private enum CodingKeys: String, CodingKey { case tag = "_tag", value }
    }

    let tag: String?
    let requestId: String?
    let values: [Lossy<Event>]?
    let exit: Lossy<Exit>?

    private enum CodingKeys: String, CodingKey { case tag = "_tag", requestId, values, exit }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tag = try? container.decode(String.self, forKey: .tag)
        requestId = (try? container.decode(String.self, forKey: .requestId))
            ?? (try? container.decode(Int.self, forKey: .requestId)).map(String.init)
        values = try? container.decode([Lossy<Event>].self, forKey: .values)
        exit = try? container.decode(Lossy<Exit>.self, forKey: .exit)
    }
}

func issueToken() -> Bool {
    let process = Process()
    process.executableURL = t3CLI
    process.arguments = ["auth", "session", "issue", "--scope", "orchestration:read", "--label", "T3 Usage Bar", "--ttl", "365d", "--token-only", "--log-level", "none"]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return false }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard process.terminationStatus == 0, !token.isEmpty, !token.contains(where: \.isWhitespace) else { return false }
    let manager = FileManager.default
    try? manager.createDirectory(at: tokenFile.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return manager.createFile(atPath: tokenFile.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
}

@MainActor
final class LiveConnection {
    private(set) var status = LiveStatus.connecting
    private(set) var providers: [ProviderUsage]?
    var onChange: () -> Void = {}
    var onRefreshed: (Bool) -> Void = { _ in }
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var nextID = 0
    private var lastRefresh = Date.distantPast
    private var pendingRefresh: String?
    private var lastMessage = Date()

    func start() {
        loop?.cancel()
        status = .connecting
        loop = Task { [weak self] in
            var delay: UInt64 = 2
            while !Task.isCancelled {
                guard let self else { return }
                let wentLive = await self.session()
                self.socket = nil
                self.publish(nil)
                delay = wentLive ? 2 : self.status == .notPaired || self.status == .rejected ? 60 : min(delay * 2, 60)
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            }
        }
    }

    func refreshProviders(minimumGap: TimeInterval = 60) {
        guard socket != nil, providers != nil, Date().timeIntervalSince(lastRefresh) >= minimumGap else { return }
        lastRefresh = Date()
        nextID += 1
        pendingRefresh = String(nextID)
        send(["_tag": "Request", "id": nextID, "tag": "server.refreshProviders", "payload": [String: Any](), "headers": [Any]()])
    }

    private func session() async -> Bool {
        guard let token = (try? String(contentsOf: tokenFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            status = .notPaired
            return false
        }
        guard let runtime = try? Data(contentsOf: runtimeFile),
              let port = (try? JSONSerialization.jsonObject(with: runtime) as? [String: Any])?["port"] as? Int,
              (1...65535).contains(port)
        else {
            status = .offline
            return false
        }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/auth/websocket-ticket/rpc")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let code = (response as? HTTPURLResponse)?.statusCode
        else {
            status = .offline
            return false
        }
        if code == 401 || code == 403 {
            status = .rejected
            return false
        }
        guard code == 200, let ticket = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["ticket"] as? String else {
            status = .offline
            return false
        }

        var url = URLComponents(string: "ws://127.0.0.1:\(port)/ws")!
        url.queryItems = [URLQueryItem(name: "wsTicket", value: ticket), URLQueryItem(name: "orchestrationProtocol", value: "2")]
        let socket = URLSession.shared.webSocketTask(with: url.url!)
        socket.maximumMessageSize = 16 << 20
        socket.resume()
        self.socket = socket
        lastMessage = Date()
        send(["_tag": "Request", "id": 0, "tag": "subscribeServerConfig", "payload": ["usageLimitSources": true, "workspaceSnapshotsOnDemand": true], "headers": [Any]()])

        let ticker = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                ticks += 1
                guard let self else { return }
                if Date().timeIntervalSince(self.lastMessage) > 45 {
                    socket.cancel(with: .goingAway, reason: nil)
                    return
                }
                self.send(["_tag": "Ping"])
                if ticks % 20 == 0 { self.refreshProviders(minimumGap: 0) }
            }
        }
        defer {
            ticker.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }

        var wentLive = false
        while let message = try? await socket.receive() {
            lastMessage = Date()
            switch message {
            case .string(let text): handle(Data(text.utf8))
            case .data(let data): handle(data)
            @unknown default: break
            }
            if !wentLive, providers != nil {
                wentLive = true
                status = .live
                refreshProviders(minimumGap: 0)
            }
        }
        status = .offline
        pendingRefresh = nil
        return wentLive
    }

    private func handle(_ data: Data) {
        let decoder = JSONDecoder()
        let frames = data.first == UInt8(ascii: "[") ? (try? decoder.decode([Frame].self, from: data)) ?? [] : (try? decoder.decode(Frame.self, from: data)).map { [$0] } ?? []
        for frame in frames where frame.tag == "Exit" && frame.requestId != nil && frame.requestId == pendingRefresh {
            pendingRefresh = nil
            let exit = frame.exit?.value
            let list = exit?.tag == "Success" ? exit?.value?.providers : nil
            if let list { publish(providers(from: list)) }
            onRefreshed(list != nil)
        }
        for frame in frames where frame.requestId == "0" {
            if frame.tag == "Exit" {
                socket?.cancel(with: .normalClosure, reason: nil)
                return
            }
            guard frame.tag == "Chunk" else { continue }
            for case let event? in (frame.values ?? []).map(\.value) where event.version == 1 {
                let list = event.type == "snapshot" ? event.config?.providers : event.type == "providerStatuses" ? event.payload?.providers : nil
                guard let list else { continue }
                publish(providers(from: list))
            }
            send(["_tag": "Ack", "requestId": 0])
        }
    }

    private func providers(from list: [Lossy<CacheFile>]) -> [ProviderUsage] {
        sortedProviders(list.compactMap(\.value).compactMap { file in
            file.instanceId?.value.flatMap { usage(from: file, id: $0) }
        })
    }

    private func publish(_ next: [ProviderUsage]?) {
        guard next != providers else { return }
        providers = next
        onChange()
    }

    private func send(_ message: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { error in
            if error != nil { socket.cancel(with: .goingAway, reason: nil) }
        }
    }
}
