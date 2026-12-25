import Foundation

/// One thing Claude can do on the phone.
struct Tool {
    let name: String
    let group: ToolGroup
    let description: String
    var schema: [String: Any] = object()
    /// Asks for a tap on the phone first: changes, deletions, and anything that uses the camera or microphone.
    var asks = false
    /// iOS allows this only while the app is on screen, so the owner is asked to open it.
    var needsScreen: (Args) -> Bool = { _ in false }
    let run: @MainActor (Args) async throws -> ToolOutput
}

enum ToolOutput {
    case text(String)
    case json(Any)
    case image(Data, mimeType: String)
}

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The arguments Claude sent. They are untrusted, so every read checks the type.
struct Args {
    let raw: [String: Any]

    func string(_ key: String) -> String? {
        guard let value = raw[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    func need(_ key: String) throws -> String {
        guard let value = string(key) else { throw ToolError("Missing \"\(key)\".") }
        return value
    }

    func int(_ key: String, default fallback: Int, in range: ClosedRange<Int>) -> Int {
        guard let number = double(key), number.isFinite else { return fallback }
        return Int(min(max(number, Double(range.lowerBound)), Double(range.upperBound)))
    }

    func double(_ key: String) -> Double? { (raw[key] as? NSNumber)?.doubleValue }

    func bool(_ key: String, default fallback: Bool) -> Bool { (raw[key] as? NSNumber)?.boolValue ?? fallback }

    func date(_ key: String) throws -> Date? {
        guard let text = string(key) else { return nil }
        guard let date = Dates.parse(text) else {
            throw ToolError("\"\(key)\" is not a date. Use a form like 2026-12-31T09:00.")
        }
        return date
    }

    func needDate(_ key: String) throws -> Date {
        guard let date = try date(key) else { throw ToolError("Missing \"\(key)\".") }
        return date
    }
}

/// Dates without a time zone mean the phone's own time zone.
enum Dates {
    static func parse(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return date }
        iso.formatOptions.insert(.withFractionalSeconds)
        if let date = iso.date(from: text) { return date }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            local.dateFormat = format
            if let date = local.date(from: text) { return date }
        }
        return nil
    }

    static func text(_ date: Date?) -> String {
        guard let date else { return "" }
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        return iso.string(from: date)
    }
}

// JSON Schema helpers

func object(_ properties: [String: [String: Any]] = [:], required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": properties, "required": required]
}

func text(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
func number(_ description: String) -> [String: Any] { ["type": "number", "description": description] }
func flag(_ description: String) -> [String: Any] { ["type": "boolean", "description": description] }
func choice(_ values: [String], _ description: String) -> [String: Any] {
    ["type": "string", "enum": values, "description": description]
}

/// Lets a callback that may fire more than once resume its continuation only the first time.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func first() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}
