import AudioToolbox
import AVFoundation
import UIKit
import UserNotifications

/// Device info, brightness, notifications, clipboard, light, vibration, speech and links.
@MainActor
enum DeviceTools {
    static let all: [Tool] = [
        Tool(name: "device_info", group: .device,
             description: "Battery, charging, free storage, iOS version, language, time zone and screen brightness.",
             run: info),
        Tool(name: "set_brightness", group: .device,
             description: "Sets the screen brightness.",
             schema: object(["percent": number("0 to 100")], required: ["percent"]),
             run: setBrightness),
        Tool(name: "send_notification", group: .notifications,
             description: "Shows a notification on the phone now, after some seconds, or at a set time. Works even if the app is closed by then.",
             schema: object([
                 "title": text("Short title"),
                 "body": text("Message"),
                 "in_seconds": number("Delay in seconds"),
                 "at": text("Time such as 2026-12-31T09:00, in the phone's time zone"),
             ], required: ["title"]),
             run: notify),
        Tool(name: "list_notifications", group: .notifications,
             description: "Lists the notifications this app has scheduled.",
             run: listNotifications),
        Tool(name: "cancel_notification", group: .notifications,
             description: "Cancels a scheduled notification.",
             schema: object(["id": text("id from list_notifications")], required: ["id"]),
             run: cancelNotification),
        Tool(name: "read_clipboard", group: .clipboard,
             description: "Reads the copied text. iOS may ask the owner first. The owner has to open the app for it.",
             asks: true,
             needsScreen: { _ in true },
             run: readClipboard),
        Tool(name: "write_clipboard", group: .clipboard,
             description: "Replaces the copied text.",
             schema: object(["text": text("Text to copy")], required: ["text"]),
             run: writeClipboard),
        Tool(name: "flashlight", group: .flashlight,
             description: "Turns the flashlight on or off. To turn it on, the owner has to open the app.",
             schema: object(["on": flag("true for on"), "percent": number("Brightness 1 to 100, default 100")], required: ["on"]),
             needsScreen: { $0.bool("on", default: true) },
             run: flashlight),
        Tool(name: "vibrate", group: .flashlight,
             description: "Vibrates the phone once.",
             run: vibrate),
        Tool(name: "speak", group: .speech,
             description: "Says text aloud through the phone.",
             schema: object(["text": text("What to say"), "language": text("Language code such as en-US or ja-JP")], required: ["text"]),
             run: speak),
        Tool(name: "open_link", group: .links,
             description: "Opens a web page or an app link on the phone (https, tel, sms, mailto, maps and other app schemes). "
                 + "The owner gets one question, and then the link opens.",
             schema: object(["url": text("Full address, including its scheme")], required: ["url"]),
             asks: true,
             needsScreen: { _ in true },
             run: openLink),
        Tool(name: "run_shortcut", group: .links,
             description: "Runs one of the owner's shortcuts from the Shortcuts app by its exact name. Its result is not returned. iOS does not let any app create or edit shortcuts.",
             schema: object(["name": text("Exact name of the shortcut"), "input": text("Text to give the shortcut")], required: ["name"]),
             asks: true,
             needsScreen: { _ in true },
             run: runShortcut),
        Tool(name: "compose_message", group: .links,
             description: "Opens LINE, Messages, WhatsApp or Mail with the text already written. The owner checks it and taps Send; "
                 + "it is never sent by itself. In LINE the owner also picks the chat.",
             schema: object([
                 "app": choice(["line", "sms", "whatsapp", "mail"], "Where to write it"),
                 "text": text("The message"),
                 "to": text("Phone number for sms, full international number for whatsapp, or email address. Not used for line."),
             ], required: ["app", "text"]),
             asks: true,
             needsScreen: { _ in true },
             run: composeMessage),
    ]

    private static let voice = AVSpeechSynthesizer()

    private static func info(_ args: Args) async throws -> ToolOutput {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let charging: String
        switch device.batteryState {
        case .charging: charging = "charging"
        case .full: charging = "full"
        case .unplugged: charging = "on battery"
        default: charging = "unknown"
        }
        let disk = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey,
        ])
        return .json([
            "battery_percent": device.batteryLevel < 0 ? -1 : Int((device.batteryLevel * 100).rounded()),
            "battery_state": charging,
            "low_power_mode": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "ios_version": device.systemVersion,
            "model": device.model,
            "free_storage_gb": Int((disk?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000),
            "total_storage_gb": (disk?.volumeTotalCapacity ?? 0) / 1_000_000_000,
            "brightness_percent": Int((UIScreen.main.brightness * 100).rounded()),
            "language": Locale.preferredLanguages.first ?? "",
            "time_zone": TimeZone.current.identifier,
            "time": Dates.text(Date()),
        ] as [String: Any])
    }

    private static func setBrightness(_ args: Args) async throws -> ToolOutput {
        guard args.double("percent") != nil else { throw ToolError("Missing \"percent\".") }
        let percent = args.int("percent", default: 50, in: 0...100)
        UIScreen.main.brightness = CGFloat(percent) / 100
        return .text("Brightness is now \(percent)%.")
    }

    // MARK: Notifications

    private static func notify(_ args: Args) async throws -> ToolOutput {
        let content = UNMutableNotificationContent()
        content.title = try args.need("title")
        content.body = args.string("body") ?? ""
        content.sound = .default

        var trigger: UNNotificationTrigger?
        var when = "now"
        if let date = try args.date("at") {
            guard date > Date() else { throw ToolError("\"at\" is in the past.") }
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            when = "at \(Dates.text(date))"
        } else if args.double("in_seconds") != nil {
            let seconds = args.int("in_seconds", default: 1, in: 1...31_536_000)
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
            when = "in \(seconds) seconds"
        }
        let id = UUID().uuidString
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        return .text("Notification set for \(when). id: \(id)")
    }

    private static func listNotifications(_ args: Args) async throws -> ToolOutput {
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return .json(requests.map { request -> [String: Any] in
            let next = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                ?? (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
            return ["id": request.identifier, "title": request.content.title, "body": request.content.body, "time": Dates.text(next)]
        })
    }

    private static func cancelNotification(_ args: Args) async throws -> ToolOutput {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [try args.need("id")])
        return .text("Cancelled.")
    }

    // MARK: Clipboard

    private static func readClipboard(_ args: Args) async throws -> ToolOutput {
        guard UIApplication.shared.applicationState == .active else { throw ToolError("Open Phone MCP on the phone first.") }
        guard UIPasteboard.general.hasStrings else { return .text("No text is copied.") }
        guard let copied = UIPasteboard.general.string else { throw ToolError("The owner did not allow pasting.") }
        return .text(copied)
    }

    private static func writeClipboard(_ args: Args) async throws -> ToolOutput {
        UIPasteboard.general.string = try args.need("text")
        return .text("Copied on the phone.")
    }

    // MARK: Light, vibration, speech

    private static func flashlight(_ args: Args) async throws -> ToolOutput {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { throw ToolError("This phone has no flashlight.") }
        let on = args.bool("on", default: true)
        // In the background iOS accepts the command without an error, but the light stays off
        guard !on || UIApplication.shared.applicationState == .active else {
            throw ToolError("The flashlight was not turned on. iOS only allows it while Phone MCP is on screen, so the owner has to open it first.")
        }
        try device.lockForConfiguration()
        do {
            defer { device.unlockForConfiguration() }
            if on {
                try device.setTorchModeOn(level: Float(args.int("percent", default: 100, in: 1...100)) / 100)
            } else {
                device.torchMode = .off
            }
        }
        try? await Task.sleep(for: .milliseconds(500)) // the light takes a moment to change
        guard device.isTorchActive == on else {
            throw ToolError("iOS did not turn the flashlight \(on ? "on. The phone may be too hot, or the camera may be in use" : "off").")
        }
        return .text("The flashlight is \(on ? "on. It may go off when Phone MCP leaves the screen" : "off").")
    }

    private static func vibrate(_ args: Args) async throws -> ToolOutput {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        return .text("Vibrated.")
    }

    private static func speak(_ args: Args) async throws -> ToolOutput {
        let utterance = AVSpeechUtterance(string: try args.need("text"))
        if let language = args.string("language") {
            guard let voice = AVSpeechSynthesisVoice(language: language) else { throw ToolError("The phone has no voice for \(language).") }
            utterance.voice = voice
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, options: [.duckOthers])
        do {
            try session.setActive(true) // fails when iOS does not let the app make sound now
        } catch {
            throw ToolError("Nothing was said. iOS does not let Phone MCP make sound right now; opening it on screen may help.")
        }
        voice.speak(utterance)
        try? await Task.sleep(for: .milliseconds(500))
        // A very short text can already be finished, so this is not an error
        return .text(voice.isSpeaking ? "Speaking." : "Sent to the voice, but it is not speaking now. It may have finished, or iOS may have blocked it.")
    }

    // MARK: Links

    private static func open(_ url: URL) async throws {
        guard UIApplication.shared.applicationState == .active else { throw ToolError("Open Phone MCP on the phone first.") }
        guard await UIApplication.shared.open(url) else { throw ToolError("Nothing on this phone can open that link.") }
    }

    private static func openLink(_ args: Args) async throws -> ToolOutput {
        guard let url = URL(string: try args.need("url")), url.scheme != nil else { throw ToolError("That is not a full address.") }
        try await open(url)
        return .text("Opened.")
    }

    private static func composeMessage(_ args: Args) async throws -> ToolOutput {
        // Stricter than URLComponents, which leaves + and & readable as something else
        func safe(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
        let app = try args.need("app")
        let message = safe(try args.need("text"))
        let to = args.string("to") ?? ""
        let digits = to.filter { $0.isASCII && $0.isNumber }
        let link: String
        switch app {
        case "line": link = "https://line.me/R/share?text=\(message)"
        case "sms": link = "sms:\(to.hasPrefix("+") ? "+" : "")\(digits)&body=\(message)"
        case "whatsapp": link = "https://wa.me/\(digits)?text=\(message)"
        case "mail": link = "mailto:\(to.split(separator: "@").map { safe(String($0)) }.joined(separator: "@"))?body=\(message)"
        default: throw ToolError("Unknown app.")
        }
        guard let url = URL(string: link) else { throw ToolError("That message can't be used.") }
        try await open(url)
        return .text("The message is written but not sent. The owner has to check it and tap Send.")
    }

    private static func runShortcut(_ args: Args) async throws -> ToolOutput {
        var link = URLComponents()
        link.scheme = "shortcuts"
        link.host = "run-shortcut"
        link.queryItems = [URLQueryItem(name: "name", value: try args.need("name"))]
        if let input = args.string("input") {
            link.queryItems? += [URLQueryItem(name: "input", value: "text"), URLQueryItem(name: "text", value: input)]
        }
        guard let url = link.url else { throw ToolError("That name can't be used.") }
        try await open(url)
        return .text("Started the shortcut.")
    }
}
