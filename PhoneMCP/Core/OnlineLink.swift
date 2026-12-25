import Foundation

/// Receives Claude's requests through the online relay: listens to Firebase and writes the answers back.
@MainActor
final class OnlineLink {
    struct Settings: Codable {
        let url: URL
        let key: String
    }

    private struct Session: Decodable {
        let database: URL
        let token: String
        let seconds: Double
    }

    private static let maxAge: TimeInterval = 15 // Claude has been told the phone is away by then
    private static let web: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60 // Firebase sends a sign of life every 30 seconds
        configuration.timeoutIntervalForResource = 2 * 3600
        return URLSession(configuration: configuration)
    }()

    private let handle: (Data) async -> Data
    private let onStatus: (String) -> Void
    private var loop: Task<Void, Never>?
    private var session: Session?
    private var tools = "[]"
    private var seen: Set<String> = []

    init(handle: @escaping (Data) async -> Data, onStatus: @escaping (String) -> Void) {
        self.handle = handle
        self.onStatus = onStatus
    }

    var isRunning: Bool { loop != nil }

    func start(_ settings: Settings) {
        guard loop == nil else { return }
        onStatus("Connecting")
        loop = Task { [weak self] in
            var wait = 2.0
            while !Task.isCancelled {
                let started = Date()
                do {
                    try await self?.listen(settings)
                } catch {
                    if Task.isCancelled { return }
                    self?.onStatus("Trying again: \(error.localizedDescription)")
                }
                wait = Date().timeIntervalSince(started) > 60 ? 2 : min(wait * 2, 60)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        session = nil
        onStatus("Off")
    }

    /// Claude sees this list even while the phone is away.
    func publish(tools: String) {
        self.tools = tools
        guard session != nil else { return }
        Task { try? await write(tools, to: "tools") }
    }

    private func listen(_ settings: Settings) async throws {
        var request = URLRequest(url: settings.url.appendingPathComponent("session"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(settings.key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await Self.web.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ToolError(status == 401 ? "the relay refused this phone" : "the relay answered \(status)") }
        let session = try JSONDecoder().decode(Session.self, from: data)
        let renewal = Date().addingTimeInterval(session.seconds - 300)
        self.session = session
        defer { self.session = nil }
        try await write(tools, to: "tools")

        var stream = URLRequest(url: address("requests", session))
        stream.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, answer) = try await Self.web.bytes(for: stream)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw ToolError("Firebase refused this phone") }
        onStatus("Online")

        var event = ""
        for try await line in bytes.lines {
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                if event == "cancel" || event == "auth_revoked" { return }
            } else if line.hasPrefix("data:"), event == "put" || event == "patch" {
                received(Data(line.dropFirst(5).utf8))
            }
            if Date() > renewal { return } // signs in again
        }
    }

    /// The first event holds everything waiting at "/"; later ones hold one request at "/<id>".
    private func received(_ data: Data) {
        guard let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let path = event["path"] as? String, let value = event["data"] as? [String: Any] else { return }
        let requests = path == "/" ? value : [String(path.dropFirst()): value]
        for (id, item) in requests {
            guard id.count == 32, id.allSatisfy(\.isHexDigit), !seen.contains(id),
                  let item = item as? [String: Any], let message = item["message"] as? String,
                  let time = (item["time"] as? NSNumber)?.doubleValue,
                  abs(Date().timeIntervalSince1970 - time / 1000) < Self.maxAge else { continue }
            if seen.count > 500 { seen = [] }
            seen.insert(id)
            Task { await answer(id, Data(message.utf8)) }
        }
    }

    private func answer(_ id: String, _ message: Data) async {
        do {
            try await write(["started": true], to: "answers/\(id)")
        } catch {
            return // without this Claude is told the phone is away, so nothing may happen here
        }
        let body = String(decoding: await handle(message), as: UTF8.self)
        for _ in 0..<5 { // the link may be reconnecting just now
            if (try? await write(["body": body], to: "answers/\(id)")) != nil { break }
            try? await Task.sleep(for: .seconds(2))
        }
        // The relay deletes the answer once it has read it. This covers a relay that gave up waiting.
        try? await Task.sleep(for: .seconds(15))
        try? await write(NSNull(), to: "answers/\(id)")
    }

    private func address(_ path: String, _ session: Session) -> URL {
        session.database.appendingPathComponent("\(path).json").appending(queryItems: [URLQueryItem(name: "auth", value: session.token)])
    }

    private func write(_ value: Any, to path: String) async throws {
        guard let session else { throw ToolError("Not online") }
        var request = URLRequest(url: address(path, session))
        request.httpMethod = "PUT" // writing null deletes
        request.httpBody = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
        let (_, response) = try await Self.web.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ToolError("Firebase refused the answer") }
    }
}
