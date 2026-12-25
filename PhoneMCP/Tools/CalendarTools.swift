import EventKit

/// Calendar events and reminders.
@MainActor
enum CalendarTools {
    static let store = EKEventStore()

    static let all: [Tool] = [
        Tool(name: "list_events", group: .calendar,
             description: "Lists calendar events between two times, at most 200.",
             schema: object([
                 "from": text("Start such as 2026-12-31T00:00. Default: now"),
                 "to": text("End. Default: 7 days after the start"),
                 "search": text("Only events with this text in the title, place or notes"),
             ]),
             run: listEvents),
        Tool(name: "create_event", group: .calendar,
             description: "Adds an event to the owner's default calendar.",
             schema: object([
                 "title": text("Title"),
                 "start": text("Start such as 2026-12-31T09:00"),
                 "end": text("End. Default: one hour after the start"),
                 "all_day": flag("true for an all-day event"),
                 "place": text("Place"),
                 "notes": text("Notes"),
                 "alert_minutes": number("Alert this many minutes before the start"),
             ], required: ["title", "start"]),
             asks: true,
             run: createEvent),
        Tool(name: "delete_event", group: .calendar,
             description: "Deletes one event. For a repeating event, only that one occurrence.",
             schema: object(["id": text("id from list_events"), "start": text("start from list_events")], required: ["id", "start"]),
             asks: true,
             run: deleteEvent),
        Tool(name: "list_reminders", group: .reminders,
             description: "Lists reminders, at most 200.",
             schema: object(["completed": flag("true for completed ones. Default: open ones")]),
             run: listReminders),
        Tool(name: "create_reminder", group: .reminders,
             description: "Adds a reminder to the owner's default list, with an alert if it has a due time.",
             schema: object(["title": text("Title"), "due": text("Due time such as 2026-12-31T09:00"), "notes": text("Notes")], required: ["title"]),
             asks: true,
             run: createReminder),
        Tool(name: "complete_reminder", group: .reminders,
             description: "Marks a reminder as done.",
             schema: object(["id": text("id from list_reminders")], required: ["id"]),
             asks: true,
             run: completeReminder),
        Tool(name: "delete_reminder", group: .reminders,
             description: "Deletes a reminder.",
             schema: object(["id": text("id from list_reminders")], required: ["id"]),
             asks: true,
             run: deleteReminder),
    ]

    // MARK: Events

    private static func listEvents(_ args: Args) async throws -> ToolOutput {
        let from = try args.date("from") ?? Date()
        let to = try args.date("to") ?? from.addingTimeInterval(7 * 86_400)
        guard to > from else { throw ToolError("\"to\" must be after \"from\".") }
        var events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
        if let search = args.string("search") {
            events = events.filter { event in
                [event.title, event.location, event.notes].contains { $0?.localizedCaseInsensitiveContains(search) == true }
            }
        }
        return .json(events.prefix(200).map { event -> [String: Any] in
            [
                "id": event.eventIdentifier ?? "",
                "title": event.title ?? "",
                "start": Dates.text(event.startDate),
                "end": Dates.text(event.endDate),
                "all_day": event.isAllDay,
                "place": event.location ?? "",
                "notes": String((event.notes ?? "").prefix(500)),
                "calendar": event.calendar?.title ?? "",
            ]
        })
    }

    private static func createEvent(_ args: Args) async throws -> ToolOutput {
        guard let calendar = store.defaultCalendarForNewEvents else { throw ToolError("The phone has no default calendar.") }
        let start = try args.needDate("start")
        let end = try args.date("end") ?? start.addingTimeInterval(3600)
        guard end >= start else { throw ToolError("\"end\" is before \"start\".") }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = try args.need("title")
        event.startDate = start
        event.endDate = end
        event.isAllDay = args.bool("all_day", default: false)
        event.location = args.string("place")
        event.notes = args.string("notes")
        if args.double("alert_minutes") != nil {
            event.addAlarm(EKAlarm(relativeOffset: TimeInterval(-60 * args.int("alert_minutes", default: 10, in: 0...40_320))))
        }
        try store.save(event, span: .thisEvent)
        return .text("Added to \(calendar.title). id: \(event.eventIdentifier ?? "")")
    }

    private static func deleteEvent(_ args: Args) async throws -> ToolOutput {
        let id = try args.need("id")
        let start = try args.needDate("start")
        // A repeating event shares one id, so find the occurrence on that day
        let day = store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: start.addingTimeInterval(86_400), calendars: nil)
        guard let event = store.events(matching: day).first(where: { $0.eventIdentifier == id && abs($0.startDate.timeIntervalSince(start)) < 60 }) else {
            throw ToolError("No event with that id and start.")
        }
        let title = event.title ?? ""
        try store.remove(event, span: .thisEvent)
        return .text("Deleted \"\(title)\".")
    }

    // MARK: Reminders

    private static func listReminders(_ args: Args) async throws -> ToolOutput {
        let predicate = args.bool("completed", default: false)
            ? store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: nil)
            : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let found: [[String: Any]] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { @Sendable reminders in
                continuation.resume(returning: (reminders ?? []).prefix(200).map(describe))
            }
        }
        return .json(found)
    }

    private nonisolated static func describe(_ reminder: EKReminder) -> [String: Any] {
        [
            "id": reminder.calendarItemIdentifier,
            "title": reminder.title ?? "",
            "due": Dates.text(reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }),
            "notes": String((reminder.notes ?? "").prefix(500)),
            "list": reminder.calendar?.title ?? "",
            "completed": reminder.isCompleted,
        ]
    }

    private static func createReminder(_ args: Args) async throws -> ToolOutput {
        guard let list = store.defaultCalendarForNewReminders() else { throw ToolError("The phone has no default reminder list.") }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = try args.need("title")
        reminder.notes = args.string("notes")
        if let due = try args.date("due") {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        try store.save(reminder, commit: true)
        return .text("Added to \(list.title). id: \(reminder.calendarItemIdentifier)")
    }

    private static func reminder(_ args: Args) throws -> EKReminder {
        guard let reminder = store.calendarItem(withIdentifier: try args.need("id")) as? EKReminder else {
            throw ToolError("No reminder with that id.")
        }
        return reminder
    }

    private static func completeReminder(_ args: Args) async throws -> ToolOutput {
        let reminder = try Self.reminder(args)
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
        return .text("Marked \"\(reminder.title ?? "")\" as done.")
    }

    private static func deleteReminder(_ args: Args) async throws -> ToolOutput {
        let reminder = try Self.reminder(args)
        let title = reminder.title ?? ""
        try store.remove(reminder, commit: true)
        return .text("Deleted \"\(title)\".")
    }
}
