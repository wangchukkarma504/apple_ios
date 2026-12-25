import CoreMotion

/// Steps and activity from the phone's motion chip. iOS keeps the last 7 days.
@MainActor
enum MotionTools {
    static let all: [Tool] = [
        Tool(name: "steps", group: .motion,
             description: "Steps, walking distance and floors climbed per day, for up to 7 days.",
             schema: object(["days": number("1 to 7, default 1 for today only")]),
             run: steps),
        Tool(name: "recent_activity", group: .motion,
             description: "Whether the owner was still, walking, running, cycling or in a vehicle over the last hours.",
             schema: object(["hours": number("1 to 24, default 3")]),
             run: activity),
    ]

    private static let pedometer = CMPedometer()
    private static let activities = CMMotionActivityManager()

    static func requestAccess() async -> Bool {
        guard CMPedometer.isStepCountingAvailable() else { return false }
        _ = try? await query(from: Date().addingTimeInterval(-60), to: Date()) // the first query shows the question
        return CMPedometer.authorizationStatus() == .authorized
    }

    private static func query(from: Date, to: Date) async throws -> CMPedometerData {
        try await withCheckedThrowingContinuation { continuation in
            pedometer.queryPedometerData(from: from, to: to) { @Sendable data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? ToolError("No step data."))
                }
            }
        }
    }

    private static func steps(_ args: Args) async throws -> ToolOutput {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var days: [[String: Any]] = []
        for back in 0..<args.int("days", default: 1, in: 1...7) {
            guard let start = calendar.date(byAdding: .day, value: -back, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            let data = try await query(from: start, to: min(next, Date()))
            days.append([
                "date": String(Dates.text(start).prefix(10)),
                "steps": data.numberOfSteps.intValue,
                "distance_m": data.distance?.intValue ?? 0,
                "floors_up": data.floorsAscended?.intValue ?? 0,
            ])
        }
        return .json(days)
    }

    private static func activity(_ args: Args) async throws -> ToolOutput {
        guard CMMotionActivityManager.isActivityAvailable() else { throw ToolError("This phone does not record activity.") }
        let from = Date().addingTimeInterval(TimeInterval(-3600 * args.int("hours", default: 3, in: 1...24)))
        let found: [[String: Any]] = try await withCheckedThrowingContinuation { continuation in
            activities.queryActivityStarting(from: from, to: Date(), to: .main) { @Sendable samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                var changes: [[String: Any]] = []
                var last = ""
                for sample in samples ?? [] {
                    let kind = name(sample)
                    if kind != last, kind != "unknown" { changes.append(["from": Dates.text(sample.startDate), "activity": kind]) }
                    if kind != "unknown" { last = kind }
                }
                continuation.resume(returning: changes)
            }
        }
        return .json(Array(found.suffix(100)))
    }

    private nonisolated static func name(_ sample: CMMotionActivity) -> String {
        if sample.automotive { return "in a vehicle" }
        if sample.cycling { return "cycling" }
        if sample.running { return "running" }
        if sample.walking { return "walking" }
        if sample.stationary { return "still" }
        return "unknown"
    }
}
