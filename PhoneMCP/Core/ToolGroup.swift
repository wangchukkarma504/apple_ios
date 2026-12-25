import AVFoundation
import Contacts
import MediaPlayer
import Photos
import Speech
import UserNotifications

/// One switch in the app. A group's tools are invisible to Claude while its switch is off.
enum ToolGroup: String, CaseIterable, Identifiable {
    case device, notifications, calendar, reminders, contacts, location, maps, motion
    case camera, photos, microphone, speech, music, clipboard, files, flashlight, bluetooth, links

    var id: String { rawValue }

    var title: String {
        switch self {
        case .device: return "Device info"
        case .notifications: return "Notifications"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        case .location: return "Location"
        case .maps: return "Maps and travel"
        case .motion: return "Steps and activity"
        case .camera: return "Camera"
        case .photos: return "Photos"
        case .microphone: return "Microphone"
        case .speech: return "Speak aloud"
        case .music: return "Music"
        case .clipboard: return "Clipboard"
        case .files: return "Files"
        case .flashlight: return "Flashlight and vibration"
        case .bluetooth: return "Bluetooth"
        case .links: return "Open apps and links"
        }
    }

    var detail: String {
        switch self {
        case .device: return "Battery, storage, iOS version, brightness"
        case .notifications: return "Send, schedule and cancel this app's notifications"
        case .calendar: return "Read, add and delete events"
        case .reminders: return "Read, add, complete and delete reminders"
        case .contacts: return "Search and add contacts"
        case .location: return "Where the phone is now"
        case .maps: return "Find places and travel times"
        case .motion: return "Steps, distance, floors, walking or driving"
        case .camera: return "Take a photo while the app is open"
        case .photos: return "Find, view and delete photos"
        case .microphone: return "Listen briefly and turn speech into text"
        case .speech: return "Say text through the speaker"
        case .music: return "Control and search the Music app"
        case .clipboard: return "Read and replace copied text"
        case .files: return "This app's own folder in the Files app"
        case .flashlight: return "Turn the light on or off, vibrate"
        case .bluetooth: return "See Bluetooth devices nearby"
        case .links: return "Open web pages, apps and your Shortcuts"
        }
    }

    var icon: String {
        switch self {
        case .device: return "iphone"
        case .notifications: return "bell"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .contacts: return "person.crop.circle"
        case .location: return "location"
        case .maps: return "map"
        case .motion: return "figure.walk"
        case .camera: return "camera"
        case .photos: return "photo"
        case .microphone: return "mic"
        case .speech: return "speaker.wave.2"
        case .music: return "music.note"
        case .clipboard: return "doc.on.clipboard"
        case .files: return "folder"
        case .flashlight: return "flashlight.on.fill"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .links: return "arrow.up.forward.app"
        }
    }

    /// Shows iOS's own permission question the first time, and says whether access is allowed.
    @MainActor
    func requestAccess() async -> Bool {
        switch self {
        case .device, .clipboard, .files, .flashlight, .speech, .links:
            return true
        case .notifications:
            return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        case .calendar:
            return (try? await CalendarTools.store.requestFullAccessToEvents()) ?? false
        case .reminders:
            return (try? await CalendarTools.store.requestFullAccessToReminders()) ?? false
        case .contacts:
            return (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
        case .location, .maps:
            return await LocationService.shared.requestAccess()
        case .motion:
            return await MotionTools.requestAccess()
        case .camera:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .photos:
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return status == .authorized || status == .limited
        case .microphone:
            guard await AVAudioApplication.requestRecordPermission() else { return false }
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        case .music:
            return await withCheckedContinuation { continuation in
                MPMediaLibrary.requestAuthorization { @Sendable status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        case .bluetooth:
            return await BluetoothScanner.shared.requestAccess()
        }
    }
}

@MainActor
enum Toolbox {
    static let all: [Tool] = DeviceTools.all + CalendarTools.all + PlaceTools.all + MotionTools.all
        + MediaTools.all + ContactTools.all + FileTools.all + BluetoothScanner.tools
}
