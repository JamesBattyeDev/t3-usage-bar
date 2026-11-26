import Foundation
import Network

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
    private var socket: Socket?
    private var nextID = 0
    private var lastRefresh = Date.distantPast
    private var pendingRefresh: String?
    private var wentLive = false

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
        guard let socket, providers != nil, Date().timeIntervalSince(lastRefresh) >= minimumGap else { return }
        lastRefresh = Date()
        nextID += 1
        pendingRefresh = String(nextID)
        socket.send(["_tag": "Request", "id": nextID, "tag": "server.refreshProviders", "payload": ["workspaceSnapshotsOnDemand": true], "headers": [Any]()])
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
        let socket = Socket(
            url: url.url!,
            onPush: { [weak self] in self?.pushed($0) },
            onReply: { [weak self] in self?.replied(id: $0, providers: $1) },
            onRefreshDue: { [weak self] in self?.refreshProviders(minimumGap: 0) }
        )
        self.socket = socket
        wentLive = false
        await withTaskCancellationHandler { await socket.run() } onCancel: { socket.cancel() }
        status = .offline
        pendingRefresh = nil
        return wentLive
    }

    private func pushed(_ next: [ProviderUsage]) {
        publish(next)
        guard !wentLive else { return }
        wentLive = true
        status = .live
        refreshProviders(minimumGap: 0)
    }

    private func replied(id: String, providers list: [ProviderUsage]?) {
        guard id == pendingRefresh else { return }
        pendingRefresh = nil
        if let list { publish(list) }
        onRefreshed(list != nil)
    }

    private func publish(_ next: [ProviderUsage]?) {
        let changed = next != providers
        providers = next
        if changed { onChange() }
    }
}

private final class Socket: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "T3UsageBar.live")
    private let onPush: @MainActor ([ProviderUsage]) -> Void
    private let onReply: @MainActor (String, [ProviderUsage]?) -> Void
    private let onRefreshDue: @MainActor () -> Void
    private var lastMessage = Date()
    private var seen: [ProviderUsage]?
    private var ticks = 0
    private var closed = false

    init(url: URL, onPush: @escaping @MainActor ([ProviderUsage]) -> Void, onReply: @escaping @MainActor (String, [ProviderUsage]?) -> Void, onRefreshDue: @escaping @MainActor () -> Void) {
        let options = NWProtocolWebSocket.Options()
        options.maximumMessageSize = 16 << 20
        options.autoReplyPing = true
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        connection = NWConnection(to: .url(url), using: parameters)
        self.onPush = onPush
        self.onReply = onReply
        self.onRefreshDue = onRefreshDue
    }

    func run() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            connection.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    send(["_tag": "Request", "id": 0, "tag": "subscribeServerConfig", "payload": ["usageLimitSources": true, "workspaceSnapshotsOnDemand": true, "providerCatalogsOnDemand": true], "headers": [Any]()])
                    receive()
                case .waiting, .failed:
                    connection.cancel()
                case .cancelled:
                    closed = true
                    connection.stateUpdateHandler = nil
                    done.resume()
                default:
                    break
                }
            }
            connection.start(queue: queue)
            tick()
        }
    }

    func cancel() {
        connection.cancel()
    }

    func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { [connection] error in
            if error != nil { connection.cancel() }
        })
    }

    private func receive() {
        connection.receiveMessage { [self] data, context, _, error in
            let opcode = (context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata)?.opcode
            guard error == nil, opcode != .close else { return connection.cancel() }
            lastMessage = Date()
            if let data, opcode == .text || opcode == .binary { handle(data) }
            receive()
        }
    }

    private func tick() {
        queue.asyncAfter(deadline: .now() + 15) { [self] in
            guard !closed else { return }
            if Date().timeIntervalSince(lastMessage) > 45 { return connection.cancel() }
            send(["_tag": "Ping"])
            ticks += 1
            if ticks % 20 == 0 { main(onRefreshDue) }
            tick()
        }
    }

    private func handle(_ data: Data) {
        let decoder = JSONDecoder()
        let frames = data.first == UInt8(ascii: "[") ? (try? decoder.decode([Frame].self, from: data)) ?? [] : (try? decoder.decode(Frame.self, from: data)).map { [$0] } ?? []
        for frame in frames where frame.tag == "Exit" {
            guard let id = frame.requestId, id != "0" else { continue }
            let exit = frame.exit?.value
            let list = exit?.tag == "Success" ? exit?.value?.providers.map(liveProviders) : nil
            main { [onReply] in onReply(id, list) }
        }
        for frame in frames where frame.requestId == "0" {
            if frame.tag == "Exit" { return connection.cancel() }
            guard frame.tag == "Chunk" else { continue }
            for case let event? in (frame.values ?? []).map(\.value) where event.version == 1 {
                let list = event.type == "snapshot" ? event.config?.providers : event.type == "providerStatuses" ? event.payload?.providers : nil
                guard let next = list.map(liveProviders), next != seen else { continue }
                seen = next
                main { [onPush] in onPush(next) }
            }
            send(["_tag": "Ack", "requestId": 0])
        }
    }

    private func main(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }
}

private func liveProviders(from list: [Lossy<CacheFile>]) -> [ProviderUsage] {
    sortedProviders(list.compactMap(\.value).compactMap { file in
        file.instanceId?.value.flatMap { usage(from: file, id: $0) }
    })
}
