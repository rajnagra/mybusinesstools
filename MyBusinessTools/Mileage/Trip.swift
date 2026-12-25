import CoreLocation
import MapKit

/// A place a trip starts or ends. It has coordinates when it came from GPS, a search or the map,
/// and none when it was only typed.
struct TripPlace: Codable, Hashable {
    var name: String
    var address = ""
    var latitude: Double?
    var longitude: Double?

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Name and address together, without repeating either.
    var text: String {
        if address.isEmpty || address == name { return name }
        return address.hasPrefix(name) ? address : "\(name), \(address)"
    }
}

struct Trip: Codable, Hashable {
    var start: TripPlace
    var end: TripPlace
    var isRoundTrip = false
    /// Driving distance one way from Apple Maps, if it was measured.
    var oneWayMiles: Double?

    var summary: String { "\(start.name) \(isRoundTrip ? "↔" : "→") \(end.name)" }
}

struct StartedTrip: Codable, Hashable {
    var start: TripPlace
    var date: Date
}

/// Apple Maps lookups. Each one sends only the place being looked up.
enum TripMaps {
    /// The driving route between two places.
    static func route(from: TripPlace, to: TripPlace) async throws -> MKRoute? {
        guard let a = from.coordinate, let b = to.coordinate else { return nil }
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        request.transportType = .automobile
        return try await MKDirections(request: request).calculate().routes.first
    }

    /// Names a spot. Falls back to its coordinates when there's no connection.
    static func place(at location: CLLocation) async -> TripPlace {
        let c = location.coordinate
        var place = TripPlace(name: String(format: "%.5f, %.5f", c.latitude, c.longitude), latitude: c.latitude, longitude: c.longitude)
        if let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            let address = Self.address(mark)
            let street = [mark.subThoroughfare, mark.thoroughfare].compactMap { $0 }.joined(separator: " ")
            place.name = mark.areasOfInterest?.first ?? (street.isEmpty ? (mark.name ?? place.name) : street)
            place.address = address
        }
        return place
    }

    static func place(_ item: MKMapItem) -> TripPlace {
        let address = Self.address(item.placemark)
        let c = item.placemark.coordinate
        return TripPlace(name: item.name ?? address, address: address, latitude: c.latitude, longitude: c.longitude)
    }

    private static func address(_ mark: CLPlacemark) -> String {
        let street = [mark.subThoroughfare, mark.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let region = [mark.administrativeArea, mark.postalCode].compactMap { $0 }.joined(separator: " ")
        return [street, mark.locality ?? "", region].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Reads the location once per tap. Nothing runs in the background.
@MainActor
final class LocationFinder: NSObject, CLLocationManagerDelegate {
    enum Problem: LocalizedError {
        case denied, imprecise, unavailable

        var errorDescription: String? {
            switch self {
            case .denied: "Location is off for My Business Tools. Turn it on in Settings › Privacy & Security › Location Services, or enter the address instead."
            case .imprecise: "Precise Location is off, so the exact address can't be tagged. Turn it on in Settings, or enter the address instead."
            case .unavailable: "Your location couldn't be found. Try again outdoors, or enter the address instead."
            }
        }
    }

    static let shared = LocationFinder()

    private let manager = CLLocationManager()
    private var permission: CheckedContinuation<Void, Never>?
    private var fix: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    /// The place the phone is at now, asking for permission the first time.
    func currentPlace() async throws -> TripPlace {
        guard permission == nil, fix == nil else { throw CancellationError() }
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { permission = $0; manager.requestWhenInUseAuthorization() }
        }
        guard [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) else { throw Problem.denied }
        if manager.accuracyAuthorization == .reducedAccuracy {
            try? await manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "TagTrip")
            guard manager.accuracyAuthorization == .fullAccuracy else { throw Problem.imprecise }
        }
        guard fix == nil else { throw CancellationError() }
        let location = try await withCheckedThrowingContinuation { fix = $0; manager.requestLocation() }
        return await TripMaps.place(at: location)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let decided = manager.authorizationStatus != .notDetermined
        MainActor.assumeIsolated {
            guard decided else { return }
            permission?.resume()
            permission = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last else { return }
            fix?.resume(returning: location)
            fix = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            fix?.resume(throwing: Problem.unavailable)
            fix = nil
        }
    }
}
