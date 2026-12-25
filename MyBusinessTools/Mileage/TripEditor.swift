import MapKit
import SwiftUI

/// Adds or edits a trip: where from, where to, how many miles, and who it's for.
struct TripEditor: View {
    private enum End: Identifiable {
        case start, finish
        var id: Self { self }
    }

    private struct Leg: Hashable {
        let start: TripPlace?
        let end: TripPlace?
    }

    @Environment(TaxBook.self) private var book
    @Environment(\.dismiss) private var dismiss

    @State private var entry: TaxEntry
    @State private var start: TripPlace?
    @State private var end: TripPlace?
    @State private var isRoundTrip: Bool
    @State private var isReimbursed: Bool
    @State private var milesText: String
    @State private var rateText: String
    @State private var oneWay: Double?
    @State private var autoMiles: String?
    @State private var route: MKRoute?
    @State private var isMeasuring = false
    @State private var measureFailed = false
    @State private var picking: End?
    @State private var confirmDelete = false
    @FocusState private var typing: Bool

    private let isNew: Bool
    private let savedLeg: Leg
    private let onSave: () -> Void

    init(entry: TaxEntry, onSave: @escaping () -> Void = {}) {
        let trip = entry.trip
        _entry = State(initialValue: entry)
        _start = State(initialValue: trip?.start)
        _end = State(initialValue: trip?.end)
        _isRoundTrip = State(initialValue: trip?.isRoundTrip ?? false)
        _isReimbursed = State(initialValue: entry.isReimbursed ?? false)
        let miles = entry.amount == 0 ? "" : Self.plain(entry.amount)
        _milesText = State(initialValue: miles)
        _oneWay = State(initialValue: trip?.oneWayMiles)
        _autoMiles = State(initialValue: trip?.oneWayMiles.map { Self.plain($0 * (trip!.isRoundTrip ? 2 : 1)) })
        isNew = entry.amount == 0
        let custom = entry.customRate ?? (entry.amount == 0 ? UserDefaults.standard.double(forKey: "tripCustomRate") : 0)
        _rateText = State(initialValue: custom > 0 ? Self.plain(custom, digits: 3) : "")
        savedLeg = Leg(start: trip?.start, end: trip?.end)
        self.onSave = onSave
    }

    private static func plain(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...max(digits, 2))).grouping(.never))
    }

    private var miles: Double { parseAmount(milesText) ?? 0 }
    private var customRate: Double? { parseAmount(rateText).flatMap { $0 > 0 ? $0 : nil } }
    /// Records made before trips had places can still be edited without them.
    private var canSave: Bool { miles > 0 && ((start != nil && end != nil) || (!isNew && entry.trip == nil && start == nil && end == nil)) }

    /// The record as it stands, for working out its value.
    private var draft: TaxEntry {
        var e = entry
        e.amount = miles
        e.isReimbursed = isReimbursed
        e.customRate = isReimbursed ? customRate : nil
        if let start, let end { e.trip = Trip(start: start, end: end, isRoundTrip: isRoundTrip, oneWayMiles: oneWay) }
        return e
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    placeRow("From", start, symbol: "circle.circle", end: .start)
                    placeRow("To", end, symbol: "mappin.circle.fill", end: .finish)
                    if start?.coordinate != nil || end?.coordinate != nil {
                        map.listRowInsets(EdgeInsets())
                    }
                    Toggle("Round Trip", isOn: $isRoundTrip)
                }

                Section {
                    HStack {
                        Text("Total Miles")
                        if isMeasuring { ProgressView().padding(.leading, 4) }
                        TextField("0", text: $milesText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                            .focused($typing)
                    }
                    if let autoMiles, autoMiles != milesText {
                        Button("Use \(autoMiles) mi from Apple Maps") { milesText = autoMiles }
                    }
                    DatePicker("Date", selection: $entry.date, displayedComponents: .date)
                    TextField("Purpose, such as a client meeting", text: $entry.note, axis: .vertical)
                        .focused($typing)
                } footer: {
                    Text(milesNote)
                }

                Section {
                    Picker("Use For", selection: $isReimbursed) {
                        Text("Reimbursement").tag(true)
                        Text("Tax Write-off").tag(false)
                    }
                    if isReimbursed {
                        HStack {
                            Text("Rate per Mile")
                            TextField(irsRate, text: $rateText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .font(.body.monospacedDigit())
                                .focused($typing)
                        }
                    }
                    HStack {
                        Text(isReimbursed ? "Reimbursement" : "Write-off").fontWeight(.semibold)
                        Spacer()
                        Text(draft.mileageValue.dollars).monospacedDigit().fontWeight(.semibold)
                    }
                } footer: {
                    Text(rateNote)
                }

                if !isNew {
                    Section { Button("Delete Trip", role: .destructive) { confirmDelete = true } }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isNew ? "New Trip" : "Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = false }
                }
            }
            .task(id: Leg(start: start, end: end)) { await measure() }
            .onChange(of: isRoundTrip) { applyMeasured() }
            .sheet(item: $picking) { which in
                PlacePicker(title: which == .start ? "Trip Start" : "Trip End", current: which == .start ? start : end) { place in
                    if which == .start { start = place } else { end = place }
                }
            }
            .confirmationDialog("Delete this trip?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    book.delete(entry)
                    dismiss()
                }
            }
        }
    }

    // MARK: - Pieces

    private func placeRow(_ title: String, _ place: TripPlace?, symbol: String, end: End) -> some View {
        Button { picking = end } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(end == .start ? .green : .red).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(place?.name ?? "Choose a place").foregroundStyle(place == nil ? .secondary : .primary)
                    if let address = place?.address, !address.isEmpty, address != place?.name {
                        Text(address).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .tint(.primary)
    }

    private var map: some View {
        Map(initialPosition: .automatic, interactionModes: []) {
            if let c = start?.coordinate { Marker("Start", systemImage: "flag.fill", coordinate: c).tint(.green) }
            if let c = end?.coordinate { Marker("End", systemImage: "flag.checkered", coordinate: c).tint(.red) }
            if let route { MapPolyline(route.polyline).stroke(.blue, lineWidth: 5) }
        }
        // A new map frames the places again when either one changes.
        .id(Leg(start: start, end: end))
        .frame(height: 200)
    }

    private var milesNote: String {
        if measureFailed { return "The driving distance couldn't be found. Enter the miles by hand." }
        if autoMiles != nil { return "Driving distance from Apple Maps. Change it if you went another way." }
        return "Miles fill in by themselves when both places are found on the map."
    }

    private var irsRate: String {
        var e = draft
        e.customRate = nil
        return Self.plain(e.mileageRate, digits: 3)
    }

    private var rateNote: String {
        let rules = TaxYearRules.forYear(entry.year)
        let pending = rules.mileageAnnounced ? "" : " The IRS hasn't announced the \(String(rules.year)) rate yet, so the last one is used for now."
        let cents = (draft.mileageRate * 100).formatted(.number.precision(.fractionLength(0...1)))
        if isReimbursed {
            return customRate == nil
                ? "Uses the IRS rate of \(cents)¢ a mile. Enter another rate if that's what you're paid. Reimbursed trips aren't counted as write-offs.\(pending)"
                : "Clear the rate to use the IRS rate. Reimbursed trips aren't counted as write-offs."
        }
        return "Uses the IRS rate of \(cents)¢ a mile. Commuting to a regular workplace doesn't count.\(pending)"
    }

    // MARK: - Actions

    private func measure() async {
        let leg = Leg(start: start, end: end)
        let unchanged = leg == savedLeg && !isNew
        route = nil
        isMeasuring = false
        measureFailed = false
        if !unchanged { setMeasured(nil) }
        guard let start, let end, start.coordinate != nil, end.coordinate != nil else { return }
        isMeasuring = true
        let found = try? await TripMaps.route(from: start, to: end)
        guard !Task.isCancelled else { return }
        isMeasuring = false
        route = found
        // Opening a saved trip never changes its miles, even if today's best route differs.
        if unchanged { return }
        if let found { setMeasured((found.distance / 1609.344 * 10).rounded() / 10) } else { measureFailed = true }
    }

    private func setMeasured(_ miles: Double?) {
        oneWay = miles
        applyMeasured()
    }

    /// Fills in the measured miles unless the user typed their own.
    private func applyMeasured() {
        let text = oneWay.map { Self.plain($0 * (isRoundTrip ? 2 : 1)) }
        if milesText.isEmpty || milesText == autoMiles { milesText = text ?? "" }
        autoMiles = text
    }

    private func save() {
        if isReimbursed { UserDefaults.standard.set(customRate ?? 0, forKey: "tripCustomRate") }
        UserDefaults.standard.set(isReimbursed, forKey: "tripReimbursed")
        book.save(draft)
        onSave()
        dismiss()
    }
}
