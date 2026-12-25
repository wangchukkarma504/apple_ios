import AVFoundation
import MediaPlayer
import Photos
import Speech
import UIKit

/// Camera, photos, microphone and the Music app.
@MainActor
enum MediaTools {
    static let all: [Tool] = [
        Tool(name: "take_photo", group: .camera,
             description: "Takes a photo and shows it in the chat. The owner has to leave the chat for this, so first suggest the camera button "
                 + "in the Claude app itself. The photo is not saved on the phone.",
             schema: object(["camera": choice(["back", "front"], "Default: back")]),
             asks: true,
             needsScreen: { _ in true },
             run: takePhoto),
        Tool(name: "list_photos", group: .photos,
             description: "Lists photos and videos, newest first, with id, time, size and place.",
             schema: object([
                 "limit": number("1 to 100, default 20"),
                 "from": text("Only taken after this time"),
                 "to": text("Only taken before this time"),
                 "kind": choice(["photo", "video", "screenshot"], "Default: all"),
             ]),
             run: listPhotos),
        Tool(name: "view_photo", group: .photos,
             description: "Shows one photo in the chat, made smaller. For a video, one frame. Without an id, the newest photo.",
             schema: object(["id": text("id from list_photos. Leave out for the newest photo")]),
             run: viewPhoto),
        Tool(name: "delete_photo", group: .photos,
             description: "Moves one photo to Recently Deleted. iOS also asks the owner itself.",
             schema: object(["id": text("id from list_photos")], required: ["id"]),
             asks: true,
             run: deletePhoto),
        Tool(name: "listen", group: .microphone,
             description: "Records from the microphone for some seconds and returns what was said as text. The recording is then deleted.",
             schema: object(["seconds": number("2 to 50, default 8"), "language": text("Language code such as en-US or ja-JP. Default: the phone's")]),
             asks: true,
             run: listen),
        Tool(name: "music_status", group: .music,
             description: "What the Music app is playing.",
             run: musicStatus),
        Tool(name: "music_control", group: .music,
             description: "Controls the Music app.",
             schema: object(["action": choice(["play", "pause", "next", "previous"], "What to do")], required: ["action"]),
             run: musicControl),
        Tool(name: "play_music", group: .music,
             description: "Plays songs from the phone's own music library whose title, artist or album contains the text.",
             schema: object(["search": text("Title, artist or album")], required: ["search"]),
             run: playMusic),
    ]

    // MARK: Camera

    private static func takePhoto(_ args: Args) async throws -> ToolOutput {
        guard UIApplication.shared.applicationState == .active else { throw ToolError("Open Phone MCP on the phone first.") }
        let data = try await PhotoShot().take(front: args.string("camera") == "front")
        guard let image = UIImage(data: data) else { throw ToolError("The photo could not be read.") }
        return try small(image)
    }

    private static func small(_ image: UIImage) throws -> ToolOutput {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { throw ToolError("The picture is empty.") }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var data = Data()
        for (side, quality) in [(1280, 0.6), (1024, 0.5), (900, 0.4), (640, 0.4), (480, 0.3)] as [(CGFloat, CGFloat)] {
            let scale = min(1, side / longest)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: quality) { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if data.count <= maxPhotoBytes { break }
        }
        return .image(data, mimeType: "image/jpeg")
    }

    /// Claude passes on tool results only up to about 150,000 characters. This becomes about 130,000 as text.
    private static let maxPhotoBytes = 97_000

    // MARK: Photos

    private static func listPhotos(_ args: Args) async throws -> ToolOutput {
        var rules: [NSPredicate] = []
        if let from = try args.date("from") { rules.append(NSPredicate(format: "creationDate >= %@", from as NSDate)) }
        if let to = try args.date("to") { rules.append(NSPredicate(format: "creationDate <= %@", to as NSDate)) }
        switch args.string("kind") {
        case "photo": rules.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue))
        case "video": rules.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue))
        case "screenshot": rules.append(NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue))
        default: break
        }
        let options = PHFetchOptions()
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: rules)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = args.int("limit", default: 20, in: 1...100)
        var found: [[String: Any]] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            var item: [String: Any] = [
                "id": asset.localIdentifier,
                "time": Dates.text(asset.creationDate),
                "kind": asset.mediaType == .video ? "video" : "photo",
                "size": "\(asset.pixelWidth)x\(asset.pixelHeight)",
                "favorite": asset.isFavorite,
            ]
            if let place = asset.location?.coordinate { item["place"] = "\(place.latitude), \(place.longitude)" }
            if asset.mediaType == .video { item["seconds"] = Int(asset.duration) }
            found.append(item)
        }
        return .json(found)
    }

    private static func asset(_ args: Args) throws -> PHAsset {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [try args.need("id")], options: nil).firstObject else {
            throw ToolError("No photo with that id.")
        }
        return asset
    }

    private static func newestPhoto() throws -> PHAsset {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(with: .image, options: options).firstObject else {
            throw ToolError("No photos. iOS may only let Phone MCP see some of them.")
        }
        return asset
    }

    private static func viewPhoto(_ args: Args) async throws -> ToolOutput {
        let asset = try args.string("id") == nil ? newestPhoto() : Self.asset(args)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true // the original may only be in iCloud
        let once = Once()
        let image: UIImage? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1280, height: 1280), contentMode: .aspectFit, options: options) { @Sendable image, _ in
                if once.first() { continuation.resume(returning: image) }
            }
        }
        guard let image else { throw ToolError("The photo could not be loaded.") }
        return try small(image)
    }

    private static func deletePhoto(_ args: Args) async throws -> ToolOutput {
        let asset = try Self.asset(args)
        try await PHPhotoLibrary.shared().performChanges { @Sendable in
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }
        return .text("Moved to Recently Deleted.")
    }

    // MARK: Microphone

    private static func listen(_ args: Args) async throws -> ToolOutput {
        let locale = args.string("language").map(Locale.init(identifier:)) ?? .current
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw ToolError("Speech recognition is not available for \(locale.identifier) right now.")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: file) }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, options: [.defaultToSpeaker])
        try session.setActive(true)
        defer { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        let recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
        ])
        guard recorder.record() else { throw ToolError("The microphone is busy.") }
        try? await Task.sleep(for: .seconds(args.int("seconds", default: 8, in: 2...50)))
        recorder.stop()

        let request = SFSpeechURLRecognitionRequest(url: file)
        request.shouldReportPartialResults = false
        let once = Once()
        let said: String = try await withCheckedThrowingContinuation { continuation in
            recognizer.recognitionTask(with: request) { @Sendable result, error in
                if let result, result.isFinal {
                    if once.first() { continuation.resume(returning: result.bestTranscription.formattedString) }
                } else if let error {
                    if once.first() { continuation.resume(throwing: error) }
                }
            }
        }
        return .text(said.isEmpty ? "Nothing was heard." : said)
    }

    // MARK: Music

    private static var player: MPMusicPlayerController { MPMusicPlayerController.systemMusicPlayer }

    private static func musicStatus(_ args: Args) async throws -> ToolOutput {
        let item = player.nowPlayingItem
        return .json([
            "playing": player.playbackState == .playing,
            "title": item?.title ?? "",
            "artist": item?.artist ?? "",
            "album": item?.albumTitle ?? "",
        ] as [String: Any])
    }

    private static func musicControl(_ args: Args) async throws -> ToolOutput {
        let action = try args.need("action")
        switch action {
        case "play": player.play()
        case "pause": player.pause()
        case "next": player.skipToNextItem()
        case "previous": player.skipToPreviousItem()
        default: throw ToolError("Unknown action.")
        }
        let state = await playerState()
        return .text("Sent \"\(action)\" to the Music app. \(state)")
    }

    /// What the Music app really does after a command, which can differ from what was asked.
    private static func playerState() async -> String {
        try? await Task.sleep(for: .seconds(1))
        let title = player.nowPlayingItem?.title ?? "nothing"
        return player.playbackState == .playing ? "It is now playing \"\(title)\"." : "It is not playing now."
    }

    private static func playMusic(_ args: Args) async throws -> ToolOutput {
        let search = try args.need("search")
        let songs = (MPMediaQuery.songs().items ?? []).filter { item in
            [item.title, item.artist, item.albumTitle].contains { $0?.localizedCaseInsensitiveContains(search) == true }
        }
        guard !songs.isEmpty else { throw ToolError("Nothing in the phone's music library matches that.") }
        player.setQueue(with: MPMediaItemCollection(items: Array(songs.prefix(200))))
        player.play()
        let state = await playerState()
        return .text("Queued \(min(songs.count, 200)) songs in the Music app. \(state)")
    }
}

/// Takes one photo without showing the camera on screen.
private final class PhotoShot: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let once = Once()
    private var continuation: CheckedContinuation<Data, Error>?

    func take(front: Bool) async throws -> Data {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back) else {
            throw ToolError("This phone does not have that camera.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            throw ToolError("The camera is busy.")
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning() // blocking, but this method does not run on the main thread
        defer { session.stopRunning() }
        guard session.isRunning else { throw ToolError("The camera could not start.") }
        try await Task.sleep(for: .seconds(1)) // lets focus and exposure settle
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard once.first() else { return }
        if let data = photo.fileDataRepresentation() {
            continuation?.resume(returning: data)
        } else {
            continuation?.resume(throwing: error ?? ToolError("The photo failed."))
        }
        continuation = nil
    }
}
