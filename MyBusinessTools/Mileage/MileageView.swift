import SwiftUI

/// Business trips: start one where you are, finish it when you arrive, and report the miles.
struct MileageView: View {
    private enum Sheet: Identifiable {
        case trip(TaxEntry), finish(TaxEntry), report, paywall

        var id: String {
            switch self {
            case .trip(let e): "t\(e.id)"
            case .finish(let e): "f\(e.id)"
            case .report: "report"
            case .paywall: "paywall"
            }
        }
    }

    @Environment(TaxBook.self) private var book
    @Environment(Store.self) private var store
    @State private var sheet: Sheet?
    @State private var isLocating = false
    @State private var message: String?
    @State private var confirmDiscard = false

    private var months: [(month: Date, trips: [TaxEntry])] {
        let cal = Calendar(identifier: .gregorian)
        let groups = Dictionary(grouping: book.trips) { cal.date(from: cal.dateComponents([.year, .month], from: $0.date))! }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!) }
    }

    var body: some View {
        NavigationStack {
            List {
                current
                if book.trips.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No trips yet").font(.headline)
                            Text("Tap Start Trip Here when you set off and End Trip Here when you arrive, or tap + to enter a trip's addresses yourself.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    Section {
                        Button { sheet = store.isPro ? .report : .paywall } label: {
                            HStack {
                                Label("Export to Excel or PDF", systemImage: "square.and.arrow.up")
                                if !store.isPro {
                                    Spacer()
                                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    ForEach(months, id: \.month) { group in
                        Section {
                            ForEach(group.trips) { trip in
                                Button { sheet = .trip(trip) } label: { TripRow(entry: trip) }.tint(.primary)
                            }
                            .onDelete { offsets in offsets.map { group.trips[$0] }.forEach(book.delete) }
                        } header: {
                            HStack {
                                Text(group.month.formatted(.dateTime.month(.wide).year()))
                                Spacer()
                                Text("\(group.trips.reduce(0) { $0 + $1.amount }.miles) · \(group.trips.reduce(0) { $0 + $1.mileageValue }.dollars)")
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Mileage")
            .settingsButton()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sheet = .trip(newTrip()) } label: { Label("Add Trip", systemImage: "plus") }
                }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .trip(let entry): TripEditor(entry: entry)
                case .finish(let entry): TripEditor(entry: entry) { book.setTripUnderway(nil) }
                case .report: ExpenseReportView(expenses: false, mileage: true)
                case .paywall: PaywallView()
                }
            }
            .alert("Mileage", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .confirmationDialog("Discard the trip under way?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard Trip", role: .destructive) { book.setTripUnderway(nil) }
            }
        }
    }

    @ViewBuilder
    private var current: some View {
        Section {
            if let trip = book.tripUnderway {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trip under way").font(.headline)
                    Text("From \(trip.start.name)").font(.subheadline)
                    Text("Started \(trip.date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                locationButton("End Trip Here", "flag.checkered") { place in
                    var entry = newTrip()
                    entry.date = trip.date
                    entry.trip = Trip(start: trip.start, end: place)
                    sheet = .finish(entry)
                }
                Button("Discard Trip", role: .destructive) { confirmDiscard = true }
            } else {
                locationButton("Start Trip Here", "location.fill") { place in
                    book.setTripUnderway(StartedTrip(start: place, date: .now))
                }
            }
        } footer: {
            Text(book.tripUnderway == nil
                 ? "Tags where you are as the start. Your location is never tracked in the background."
                 : "Tap when you arrive. Miles are the driving distance between the two places.")
        }
    }

    private func locationButton(_ title: String, _ symbol: String, then use: @escaping (TripPlace) -> Void) -> some View {
        Button {
            isLocating = true
            Task {
                do { use(try await LocationFinder.shared.currentPlace()) } catch is CancellationError {} catch { message = error.localizedDescription }
                isLocating = false
            }
        } label: {
            HStack {
                Label(title, systemImage: symbol).fontWeight(.semibold)
                if isLocating { Spacer(); ProgressView() }
            }
        }
        .disabled(isLocating)
    }

    /// Starts with whatever the last trip was for, or reimbursement the first time.
    private func newTrip() -> TaxEntry {
        TaxEntry(kind: .mileage, date: .now, amount: 0, isReimbursed: UserDefaults.standard.object(forKey: "tripReimbursed") as? Bool ?? true)
    }
}

extension Double {
    var miles: String { "\(formatted(.number.precision(.fractionLength(0...1)))) mi" }
}

struct TripRow: View {
    let entry: TaxEntry

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.trip?.summary ?? (entry.note.isEmpty ? "Business miles" : entry.note)).lineLimit(2)
                if entry.trip != nil && !entry.note.isEmpty {
                    Text(entry.note).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Text("\(entry.date.formatted(.dateTime.month(.abbreviated).day())) · \(entry.useTitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                Text(entry.amount.miles).monospacedDigit()
                Text(entry.mileageValue.dollars).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
    }
}
