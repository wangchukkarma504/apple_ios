import CoreLocation
import MapKit

/// Gives the current location, and can keep the app awake in the background.
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    static let shared = LocationService()

    private let manager = CLLocationManager()
    private var permission: [CheckedContinuation<Bool, Never>] = []
    private var fixes: [UUID: CheckedContinuation<CLLocation?, Never>] = [:]
    private var keepsAlive = false

    override private init() {
        super.init()
        manager.delegate = self
    }

    private var isAllowed: Bool {
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
    }

    func requestAccess() async -> Bool {
        guard manager.authorizationStatus == .notDetermined else { return isAllowed }
        return await withCheckedContinuation { continuation in
            permission.append(continuation)
            manager.requestWhenInUseAuthorization()
        }
    }

    /// iOS pauses an app in the background unless it is doing something like following the location.
    func keepAlive(_ on: Bool) {
        let on = on && isAllowed
        guard on != keepsAlive else { return }
        keepsAlive = on
        manager.allowsBackgroundLocationUpdates = on
        if on {
            manager.pausesLocationUpdatesAutomatically = false
            manager.showsBackgroundLocationIndicator = true
            manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers // rough is enough, and easy on the battery
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
        }
    }

    func current() async throws -> CLLocation {
        guard isAllowed else { throw ToolError("Location access is off in the phone's Settings.") }
        if let last = manager.location, last.timestamp.timeIntervalSinceNow > -60, last.horizontalAccuracy <= 200 { return last }
        let id = UUID()
        let location: CLLocation? = await withCheckedContinuation { continuation in
            fixes[id] = continuation
            manager.stopUpdatingLocation()
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.startUpdatingLocation()
            Task {
                try? await Task.sleep(for: .seconds(15))
                fixes.removeValue(forKey: id)?.resume(returning: nil)
            }
        }
        if fixes.isEmpty {
            if keepsAlive { manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers } else { manager.stopUpdatingLocation() }
        }
        guard let location else { throw ToolError("The phone could not find its location in time.") }
        return location
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard self.manager.authorizationStatus != .notDetermined else { return }
            let waiting = permission
            permission = []
            waiting.forEach { $0.resume(returning: isAllowed) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last, location.timestamp.timeIntervalSinceNow > -60 else { return }
            let waiting = fixes
            fixes = [:]
            waiting.values.forEach { $0.resume(returning: location) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Temporary failures are common; current() gives up by itself after 15 seconds
    }
}

@MainActor
enum PlaceTools {
    static let all: [Tool] = [
        Tool(name: "current_location", group: .location,
             description: "Where the phone is now: coordinates, accuracy in metres and address.",
             run: currentLocation),
        Tool(name: "find_places", group: .maps,
             description: "Searches Apple Maps near the phone, or near a given point.",
             schema: object([
                 "query": text("What to find, such as ramen or pharmacy"),
                 "latitude": number("Search near this latitude"),
                 "longitude": number("Search near this longitude"),
             ], required: ["query"]),
             run: findPlaces),
        Tool(name: "travel_time", group: .maps,
             description: "Distance and travel time from the phone to a place.",
             schema: object(["to": text("Address or place name"), "by": choice(["car", "walk"], "Default: car")], required: ["to"]),
             run: travelTime),
    ]

    private static func currentLocation(_ args: Args) async throws -> ToolOutput {
        let location = try await LocationService.shared.current()
        let place = try? await CLGeocoder().reverseGeocodeLocation(location).first
        let address = [place?.name, place?.locality, place?.administrativeArea, place?.country].compactMap { $0 }
        return .json([
            "latitude": location.coordinate.latitude,
            "longitude": location.coordinate.longitude,
            "accuracy_m": Int(max(location.horizontalAccuracy, 0)),
            "address": address.joined(separator: ", "),
            "time": Dates.text(location.timestamp),
        ] as [String: Any])
    }

    private static func search(_ query: String, near center: CLLocationCoordinate2D) async throws -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: 5000, longitudinalMeters: 5000)
        return try await MKLocalSearch(request: request).start().mapItems
    }

    private static func findPlaces(_ args: Args) async throws -> ToolOutput {
        let center: CLLocationCoordinate2D
        if let latitude = args.double("latitude"), let longitude = args.double("longitude") {
            center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            guard CLLocationCoordinate2DIsValid(center) else { throw ToolError("Those coordinates are not valid.") }
        } else {
            center = try await LocationService.shared.current().coordinate
        }
        let origin = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let items = try await search(try args.need("query"), near: center)
        return .json(items.prefix(15).map { item -> [String: Any] in
            let coordinate = item.placemark.coordinate
            let distance = origin.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
            return [
                "name": item.name ?? "",
                "address": item.placemark.title ?? "",
                "distance_m": Int(distance),
                "phone": item.phoneNumber ?? "",
                "website": item.url?.absoluteString ?? "",
                "latitude": coordinate.latitude,
                "longitude": coordinate.longitude,
            ]
        })
    }

    private static func travelTime(_ args: Args) async throws -> ToolOutput {
        let here = try await LocationService.shared.current()
        guard let destination = try await search(try args.need("to"), near: here.coordinate).first else {
            throw ToolError("Apple Maps could not find that place.")
        }
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: here.coordinate))
        request.destination = destination
        request.transportType = args.string("by") == "walk" ? .walking : .automobile
        guard let route = try await MKDirections(request: request).calculate().routes.first else {
            throw ToolError("Apple Maps found no route.")
        }
        return .json([
            "to": destination.name ?? "",
            "address": destination.placemark.title ?? "",
            "minutes": Int((route.expectedTravelTime / 60).rounded(.up)),
            "distance_km": (route.distance / 100).rounded() / 10,
        ] as [String: Any])
    }
}
