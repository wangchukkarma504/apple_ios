import Foundation

/// Keeps a connection open to the online relay and answers what Claude asks through it.
@MainActor
final class OnlineLink {
    struct Settings: Codable {
        let url: URL
        let key: String
    }

    private static let pingSeconds = 30.0

    private let handle: (Data) async -> Data
    private let onStatus: (String) -> Void
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var lastPong = Date()
    private var tools: [[String: Any]] = []

    init(handle: @escaping (Data) async -> Data, onStatus: @escaping (String) -> Void) {
        self.handle = handle
        self.onStatus = onStatus
    }

    var isRunning: Bool { loop != nil }

    func start(_ settings: Settings) {
        guard loop == nil else { return }
        onStatus("Connecting")
        loop = Task { [weak self] in
            var wait = 1.0
            while !Task.isCancelled {
                let started = Date()
                do {
                    try await self?.listen(settings)
                } catch {
                    if Task.isCancelled { return }
                    self?.onStatus("Trying again: \(error.localizedDescription)")
                }
                wait = Date().timeIntervalSince(started) > 60 ? 1 : min(wait * 2, 60)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        onStatus("Off")
    }

    /// Claude sees this list even while the phone is away.
    func publish(tools: [[String: Any]]) {
        self.tools = tools
        guard socket != nil else { return }
        Task { try? await send(["type": "tools", "tools": tools]) }
    }

    private func listen(_ settings: Settings) async throws {
        var address = URLComponents(url: settings.url.appendingPathComponent("phone"), resolvingAgainstBaseURL: false)
        address?.scheme = settings.url.scheme == "http" ? "ws" : "wss"
        guard let url = address?.url else { throw ToolError("the relay's address is not valid") }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(settings.key)", forHTTPHeaderField: "Authorization")

        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        lastPong = Date()
        socket.resume()
        let pings = Task { [weak self] in await self?.keepAlive(socket) }
        defer {
            pings.cancel()
            socket.cancel(with: .goingAway, reason: nil)
            if self.socket === socket { self.socket = nil }
        }
        do {
            try await send(["type": "tools", "tools": tools])
            while !Task.isCancelled {
                guard case .string(let text) = try await socket.receive() else { continue }
                if text == "pong" {
                    lastPong = Date()
                    onStatus("Online")
                } else {
                    received(Data(text.utf8))
                }
            }
        } catch {
            if (socket.response as? HTTPURLResponse)?.statusCode == 401 { throw ToolError("the relay refused this phone's key") }
            throw error
        }
    }

    /// Mobile networks drop quiet connections, and a dead one gives no error by itself.
    private func keepAlive(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            if Date().timeIntervalSince(lastPong) > Self.pingSeconds * 2.5 {
                socket.cancel(with: .abnormalClosure, reason: nil)
                return
            }
            try? await socket.send(.string("ping"))
            try? await Task.sleep(for: .seconds(Self.pingSeconds))
        }
    }

    private func received(_ data: Data) {
        guard let call = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = call["id"] as? String, let message = call["message"] as? String else { return }
        Task {
            // Without this Claude is told the phone is away, so nothing may happen here either
            guard (try? await send(["type": "started", "id": id])) != nil else { return }
            guard let answer = try? JSONSerialization.jsonObject(with: await handle(Data(message.utf8))) else { return }
            for _ in 0..<5 { // the connection may be changing between Wi-Fi and mobile just now
                if (try? await send(["type": "answer", "id": id, "answer": answer])) != nil { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func send(_ value: [String: Any]) async throws {
        guard let socket else { throw ToolError("Not online") }
        let data = try JSONSerialization.data(withJSONObject: value)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }
}
