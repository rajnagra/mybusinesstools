import MapKit
import SwiftUI

/// Address and business suggestions as the user types.
@MainActor
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { completer.cancel(); results = [] } else { completer.queryFragment = query }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated { results = self.completer.results }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { results = [] }
    }
}

/// Chooses where a trip starts or ends: GPS, a search, the map, a recent place, or just typing.
struct PlacePicker: View {
    let title: String
    let current: TripPlace?
    let onPick: (TripPlace) -> Void

    @Environment(TaxBook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var search = PlaceSearch()
    @State private var query = ""
    @State private var isWorking = false
    @State private var message: String?

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if typed.isEmpty {
                    Section {
                        Button { useCurrentLocation() } label: {
                            HStack {
                                Label("Use Current Location", systemImage: "location.fill")
                                if isWorking { Spacer(); ProgressView() }
                            }
                        }
                        NavigationLink {
                            MapPicker(start: current?.coordinate, onPick: pick)
                        } label: {
                            Label("Choose on Map", systemImage: "map")
                        }
                    }
                    let recent = book.recentPlaces.prefix(8)
                    if !recent.isEmpty {
                        Section("Recent") {
                            ForEach(recent, id: \.self) { place in
                                Button { pick(place) } label: { row(place.name, place.address) }.tint(.primary)
                            }
                        }
                    }
                } else {
                    Section {
                        ForEach(search.results, id: \.self) { result in
                            Button { choose(result) } label: { row(result.title, result.subtitle) }.tint(.primary)
                        }
                        Button { pick(TripPlace(name: typed)) } label: { Label("Use “\(typed)” as typed", systemImage: "text.cursor") }
                    } footer: {
                        Text("Pick a suggestion to have the miles worked out. A place used as typed needs its miles entered by hand.")
                    }
                }
            }
            .disabled(isWorking)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Address or business")
            .autocorrectionDisabled()
            .onChange(of: query) { search.update(query) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Location", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if !detail.isEmpty && detail != title { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func pick(_ place: TripPlace) {
        onPick(place)
        dismiss()
    }

    private func useCurrentLocation() {
        work { try await LocationFinder.shared.currentPlace() }
    }

    private func choose(_ result: MKLocalSearchCompletion) {
        work {
            guard let item = try? await MKLocalSearch(request: .init(completion: result)).start().mapItems.first else {
                throw LookupFailed()
            }
            return TripMaps.place(item)
        }
    }

    private struct LookupFailed: LocalizedError {
        var errorDescription: String? { "That place couldn't be looked up. Check your connection, or use the address as typed." }
    }

    private func work(_ find: @escaping () async throws -> TripPlace) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            do { pick(try await find()) } catch is CancellationError {} catch { message = error.localizedDescription }
            isWorking = false
        }
    }
}

/// Moves the map under a fixed pin to tag an exact spot.
struct MapPicker: View {
    let start: CLLocationCoordinate2D?
    let onPick: (TripPlace) -> Void

    @State private var camera: MapCameraPosition
    @State private var spot: CLLocationCoordinate2D?
    @State private var span = 180.0
    @State private var place: TripPlace?

    init(start: CLLocationCoordinate2D?, onPick: @escaping (TripPlace) -> Void) {
        self.start = start
        self.onPick = onPick
        _camera = State(initialValue: start.map { .region(MKCoordinateRegion(center: $0, latitudinalMeters: 800, longitudinalMeters: 800)) }
                        ?? .userLocation(fallback: .automatic))
    }

    /// A pin dropped while zoomed far out wouldn't mean much.
    private var isClose: Bool { span < 0.2 }

    var body: some View {
        MapReader { proxy in
            GeometryReader { geo in
                let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                Map(position: $camera) { UserAnnotation() }
                    .mapControls { MapUserLocationButton(); MapCompass() }
                    .onMapCameraChange(frequency: .onEnd) { context in
                        span = context.region.span.latitudeDelta
                        spot = proxy.convert(center, from: .local)
                    }
                    .overlay {
                        Image(systemName: "mappin")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(.red)
                            .shadow(radius: 2)
                            .alignmentGuide(VerticalAlignment.center) { $0[.bottom] }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Text(!isClose ? "Move and zoom the map to put the pin on the spot" : (place?.text ?? "Finding the address…"))
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                Button { if let place { onPick(place) } } label: {
                    Text("Use This Place").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(place == nil || !isClose)
            }
            .padding()
            .background(.bar)
        }
        .task(id: spot.map { [$0.latitude, $0.longitude] }) {
            place = nil
            guard let spot, isClose else { return }
            // Wait for the map to settle; Apple limits how often addresses can be looked up.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let found = await TripMaps.place(at: CLLocation(latitude: spot.latitude, longitude: spot.longitude))
            if !Task.isCancelled { place = found }
        }
        .navigationTitle("Choose on Map")
        .navigationBarTitleDisplayMode(.inline)
    }
}
