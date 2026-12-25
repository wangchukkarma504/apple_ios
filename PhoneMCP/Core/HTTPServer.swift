import Foundation
import Network

/// A very small HTTP/1.1 server: one request per connection, which is all MCP needs.
final class HTTPServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        var body = Data()
    }

    struct Response: Sendable {
        let status: Int
        var body = Data()
    }

    private static let maxHeader = 16 * 1024
    private static let maxBody = 1024 * 1024
    private static let maxConnections = 16
    private static let readTimeout: TimeInterval = 15

    private let queue = DispatchQueue(label: "phone-mcp.http")
    private let handler: @Sendable (Request) async -> Response
    private var listener: NWListener?
    private var open = 0
    private let allowsWiFi: Bool

    init(allowsWiFi: Bool, handler: @escaping @Sendable (Request) async -> Response) {
        self.allowsWiFi = allowsWiFi
        self.handler = handler
    }

    func start(port: UInt16, onState: @escaping @Sendable (NWListener.State) -> Void) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let endpoint = NWEndpoint.Port(rawValue: port) else { throw ToolError("Invalid port.") }
        let listener = try NWListener(using: parameters, on: endpoint)
        listener.stateUpdateHandler = onState
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        listener.start(queue: queue)
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
    }

    // Everything below runs on `queue`.

    private func accept(_ connection: NWConnection) {
        guard open < Self.maxConnections, allowsWiFi || Self.isFromCable(connection) else {
            connection.cancel()
            return
        }
        open += 1
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed:
                connection.cancel()
            case .cancelled:
                connection.stateUpdateHandler = nil
                self?.open -= 1
            default:
                break
            }
        }
        connection.start(queue: queue)
        let timeout = DispatchWorkItem { connection.cancel() }
        queue.asyncAfter(deadline: .now() + Self.readTimeout, execute: timeout)
        read(connection, buffer: Data(), timeout: timeout)
    }

    /// The USB cable arrives as a connection from the phone itself.
    private static func isFromCable(_ connection: NWConnection) -> Bool {
        guard case .hostPort(let host, _) = connection.endpoint else { return false }
        switch host {
        case .ipv4(let address): return address.isLoopback
        case .ipv6(let address): return address.isLoopback || address.asIPv4?.isLoopback == true
        default: return false
        }
    }

    private func read(_ connection: NWConnection, buffer: Data, timeout: DispatchWorkItem) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }

            switch Self.parse(buffer) {
            case .request(let request):
                timeout.cancel()
                Task {
                    let response = await self.handler(request)
                    self.send(response, on: connection)
                }
            case .invalid(let status):
                timeout.cancel()
                self.send(Response(status: status), on: connection)
            case .incomplete:
                if error != nil || isComplete {
                    timeout.cancel()
                    connection.cancel()
                } else {
                    self.read(connection, buffer: buffer, timeout: timeout)
                }
            }
        }
    }

    private enum Parsed {
        case incomplete
        case invalid(Int)
        case request(Request)
    }

    private static func parse(_ buffer: Data) -> Parsed {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count > maxHeader ? .invalid(431) : .incomplete
        }
        guard end.lowerBound <= maxHeader, let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else {
            return .invalid(400)
        }
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count == 3 else { return .invalid(400) }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(400) }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if headers["transfer-encoding"] != nil { return .invalid(411) }
        guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return .invalid(400) }
        guard length <= maxBody else { return .invalid(413) }

        let body = buffer[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        let path = String(start[1].split(separator: "?", maxSplits: 1).first ?? "/")
        return .request(Request(method: String(start[0]), path: path, headers: headers, body: Data(body.prefix(length))))
    }

    private func send(_ response: Response, on connection: NWConnection) {
        var head = "HTTP/1.1 \(response.status) \(Self.reason(response.status))\r\n"
        head += "Content-Length: \(response.body.count)\r\n"
        if !response.body.isEmpty { head += "Content-Type: application/json\r\n" }
        head += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + response.body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 202: return "Accepted"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        default: return "Error"
        }
    }
}
