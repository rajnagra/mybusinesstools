import SwiftUI

extension Double {
    var dollars: String { formatted(.currency(code: "USD")) }
    var wholeDollars: String { formatted(.currency(code: "USD").precision(.fractionLength(0))) }
}

/// Parses money or miles typed by hand ("$1,250.50", "38.5").
func parseAmount(_ text: String) -> Double? {
    let cleaned = text.filter { $0.isNumber || $0 == "." || $0 == "," }
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    return formatter.number(from: cleaned)?.doubleValue ?? Double(cleaned.replacingOccurrences(of: ",", with: ""))
}

enum TaxSheet: Identifiable {
    case entry(TaxEntry)
    case payment(TaxPayment)
    case paywall

    var id: String {
        switch self {
        case .entry(let e): "e\(e.id)"
        case .payment(let p): "p\(p.id)"
        case .paywall: "paywall"
        }
    }
}

/// Business income, write-offs and quarterly estimated taxes for one tax year.
struct TaxesView: View {
    @Environment(TaxBook.self) private var book
    @Environment(ScanLibrary.self) private var library
    @Environment(Store.self) private var store
    @AppStorage("taxYear") private var year = Calendar(identifier: .gregorian).component(.year, from: .now)

    @State private var sheet: TaxSheet?
    @State private var shared: SharedFile?

    private var entries: [TaxEntry] { book.entries(in: year) }
    private var quarters: [TaxQuarter] { TaxQuarter.all(for: year) }

    var body: some View {
        NavigationStack {
            List {
                if !TaxYearRules.isExact(year) {
                    Section {
                        Label("\(String(year)) federal tax rates aren't built in yet, so estimates use \(String(TaxYearRules.forYear(year).year)) rates.",
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                }
                summary
                setAside
                payments
                records
                Section {
                    NavigationLink { WriteOffsView(year: year) } label: {
                        Label("Write-offs by Category", systemImage: "chart.pie")
                    }
                    NavigationLink { TaxSettingsView() } label: {
                        Label("Your Tax Situation", systemImage: "person.text.rectangle")
                    }
                    Button { export() } label: {
                        HStack {
                            Label("Export Spreadsheet", systemImage: "tablecells")
                            if !store.isPro {
                                Spacer()
                                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(entries.isEmpty && book.payments(in: year).isEmpty)
                } footer: {
                    Text("Estimates only, not tax advice. They use federal \(String(TaxYearRules.forYear(year).year)) rates, self-employment tax, the standard deduction and the 20% business income deduction, plus the state rate you set. Check with a tax professional before filing.")
                }
            }
            .navigationTitle("Taxes")
            .settingsButton()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { yearMenu }
                ToolbarItem(placement: .topBarTrailing) { addMenu }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .entry(let entry): EntryEditor(entry: entry)
                case .payment(let payment): TaxPaymentEditor(payment: payment)
                case .paywall: PaywallView()
                }
            }
            .sheet(item: $shared) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
            .alert("Taxes", isPresented: Binding(get: { book.lastError != nil }, set: { if !$0 { book.lastError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(book.lastError ?? "")
            }
            .onAppear { book.forgetReceipts(notIn: Set(library.docs.map(\.id))) }
        }
    }

    // MARK: - Sections

    private var summary: some View {
        Section("\(String(year)) So Far") {
            row("Income", book.income(year).dollars)
            row("Write-offs", book.deductions(year).dollars)
            row("Net Profit", book.netProfit(year).dollars, bold: true)
        }
    }

    @ViewBuilder
    private var setAside: some View {
        let estimate = book.estimateSoFar(year)
        Section {
            if store.isPro {
                VStack(alignment: .leading, spacing: 4) {
                    Text(estimate.total.wholeDollars)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .contentTransition(.numericText())
                    Text(estimate.netProfit > 0
                         ? "About \(estimate.rate.formatted(.percent.precision(.fractionLength(0)))) of your profit so far"
                         : "Add income to see an estimate")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                row("Self-Employment Tax", estimate.selfEmploymentTax.wholeDollars)
                row("Federal Income Tax", estimate.incomeTax.wholeDollars)
                if book.profile.statePercent > 0 { row("State Income Tax", estimate.stateTax.wholeDollars) }
            } else {
                lockedRow("See how much to set aside for taxes")
            }
        } header: {
            Text("Set Aside for Taxes")
        } footer: {
            if store.isPro { Text("Tax on your profit so far, on top of what's withheld from any paycheck.") }
        }
    }

    @ViewBuilder
    private var payments: some View {
        Section {
            if store.isPro {
                let targets = book.cumulativeTargets(year)
                ForEach(quarters) { q in
                    let paidBefore = (1..<q.number).reduce(0.0) { $0 + book.paid(year, quarter: $1) }
                    let paid = book.paid(year, quarter: q.number)
                    let suggested = max(0, (targets[q.number] ?? 0) - paidBefore)
                    Button { sheet = .payment(newPayment(q, amount: max(0, suggested - paid))) } label: {
                        quarterRow(q, paid: paid, suggested: suggested)
                    }
                    .tint(.primary)
                }
            } else {
                if let next = quarters.first(where: { $0.due >= Calendar.current.startOfDay(for: .now) }) {
                    row("Next Payment Due", next.due.formatted(.dateTime.month(.abbreviated).day().year()))
                }
                lockedRow("Get quarterly payment amounts and track what you've paid")
            }
        } header: {
            Text("Quarterly Estimated Payments")
        } footer: {
            if store.isPro {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tap a quarter to record a payment. Pay the IRS at irs.gov/payments.")
                    if let safe = book.safeHarborPayment {
                        Text("Safe harbor: paying \(safe.wholeDollars) each quarter (\(book.profile.lastYearHighIncome ? "110" : "100")% of last year's tax) avoids underpayment penalties even if you earn more this year.")
                    }
                }
            }
        }
    }

    private var records: some View {
        Section {
            if entries.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No records for \(String(year)) yet").font(.headline)
                    Text("Add income when you're paid, and expenses and business miles as they happen. Attach a scanned receipt to any expense.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                ForEach(entries.prefix(5)) { entry in
                    Button { sheet = .entry(entry) } label: { TaxEntryRow(entry: entry) }
                        .tint(.primary)
                }
                if entries.count > 5 {
                    NavigationLink("All \(entries.count) Records") { TaxRecordsView(year: year) }
                }
            }
        } header: {
            Text("Recent Records")
        }
    }

    // MARK: - Pieces

    private func quarterRow(_ q: TaxQuarter, paid: Double, suggested: Double) -> some View {
        let isPast = q.due < Calendar.current.startOfDay(for: .now)
        // Within 5% (or $50) counts as on track; estimates aren't exact.
        let short = suggested - paid
        let done = paid > 0 && short <= max(50, suggested * 0.05)
        let behind = isPast && !done && short > 0
        return HStack {
            Image(systemName: done ? "checkmark.circle.fill" : (behind ? "exclamationmark.circle.fill" : "circle"))
                .foregroundStyle(done ? .green : (behind ? .orange : .secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(q.title) · due \(q.due.formatted(.dateTime.month(.abbreviated).day()))").font(.body)
                Text(paid > 0 ? "Paid \(paid.wholeDollars)" + (behind ? " · \(short.wholeDollars) short" : "") : (behind ? "Not paid" : "Not paid yet"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(suggested.wholeDollars).font(.body.monospacedDigit())
                Text("suggested").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ title: String, _ value: String, bold: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(bold ? .primary : .secondary)
        }
        .fontWeight(bold ? .semibold : .regular)
    }

    private func lockedRow(_ text: String) -> some View {
        Button { sheet = .paywall } label: {
            HStack {
                Text(text).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
            }
        }
    }

    private var yearMenu: some View {
        let current = Calendar(identifier: .gregorian).component(.year, from: .now)
        let years = Set(book.entries.map(\.year) + book.payments.map(\.year) + [current, current - 1, year]).sorted(by: >)
        return Menu {
            Picker("Tax Year", selection: $year) {
                ForEach(years, id: \.self) { Text(String($0)).tag($0) }
            }
        } label: {
            Text(String(year)).fontWeight(.semibold)
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(EntryKind.allCases) { kind in
                Button { sheet = .entry(newEntry(kind)) } label: { Label("Add \(kind.title)", systemImage: kind.symbol) }
            }
            Divider()
            Button {
                if store.isPro {
                    let next = quarters.first { $0.due >= Calendar.current.startOfDay(for: .now) } ?? quarters[3]
                    sheet = .payment(newPayment(next, amount: 0))
                } else {
                    sheet = .paywall
                }
            } label: {
                Label("Record Estimated Payment", systemImage: "building.columns")
            }
        } label: {
            Image(systemName: "plus")
        }
    }

    /// New records default to today when viewing this year, otherwise to the end of that year.
    private func defaultDate() -> Date {
        let cal = Calendar(identifier: .gregorian)
        if cal.component(.year, from: .now) == year { return .now }
        return cal.date(from: DateComponents(year: year, month: year < cal.component(.year, from: .now) ? 12 : 1,
                                             day: year < cal.component(.year, from: .now) ? 31 : 1))!
    }

    private func newEntry(_ kind: EntryKind) -> TaxEntry {
        TaxEntry(kind: kind, date: defaultDate(), amount: 0, category: .supplies)
    }

    private func newPayment(_ q: TaxQuarter, amount: Double) -> TaxPayment {
        TaxPayment(year: year, quarter: q.number, date: .now, amount: amount.rounded())
    }

    private func export() {
        guard store.isPro else { sheet = .paywall; return }
        if let url = book.csv(year) { shared = SharedFile(url: url) }
    }
}

/// Opens the right editor for a record.
struct EntryEditor: View {
    let entry: TaxEntry

    var body: some View {
        if entry.kind == .mileage { TripEditor(entry: entry) } else { TaxEntryEditor(entry: entry) }
    }
}

struct TaxEntryRow: View {
    let entry: TaxEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.kind == .expense ? entry.category.symbol : entry.kind.symbol)
                .foregroundStyle(entry.kind == .income ? .green : .accentColor)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                HStack(spacing: 4) {
                    Text(entry.date.formatted(.dateTime.month(.abbreviated).day()))
                    if entry.isReimbursed == true { Text("· Reimbursed") }
                    if entry.receiptID != nil { Image(systemName: "paperclip") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text(amount)
                .monospacedDigit()
                .foregroundStyle(entry.kind == .income ? .green : .primary)
        }
    }

    private var title: String {
        if let merchant = entry.merchant, !merchant.isEmpty { return merchant }
        if !entry.note.isEmpty { return entry.note }
        switch entry.kind {
        case .income: return "Income"
        case .expense: return entry.category.title
        case .mileage: return entry.trip?.summary ?? "Business miles"
        }
    }

    private var amount: String {
        switch entry.kind {
        case .income: "+\(entry.amount.dollars)"
        case .expense: entry.amount.dollars
        case .mileage: "\(entry.amount.formatted(.number.precision(.fractionLength(0...1)))) mi"
        }
    }
}

/// Every record for a year, by month, with search.
struct TaxRecordsView: View {
    let year: Int

    @Environment(TaxBook.self) private var book
    @State private var query = ""
    @State private var editing: TaxEntry?

    private var months: [(month: Date, entries: [TaxEntry])] {
        let cal = Calendar(identifier: .gregorian)
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = book.entries(in: year).filter {
            q.isEmpty || $0.note.localizedCaseInsensitiveContains(q) || ($0.merchant?.localizedCaseInsensitiveContains(q) ?? false) || ($0.trip?.summary.localizedCaseInsensitiveContains(q) ?? false) || ($0.kind == .expense && $0.category.title.localizedCaseInsensitiveContains(q))
        }
        let groups = Dictionary(grouping: list) { cal.date(from: cal.dateComponents([.year, .month], from: $0.date))! }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!) }
    }

    var body: some View {
        List {
            ForEach(months, id: \.month) { group in
                Section(group.month.formatted(.dateTime.month(.wide))) {
                    ForEach(group.entries) { entry in
                        Button { editing = entry } label: { TaxEntryRow(entry: entry) }
                            .tint(.primary)
                    }
                    .onDelete { offsets in offsets.map { group.entries[$0] }.forEach(book.delete) }
                }
            }
        }
        .navigationTitle("\(String(year)) Records")
        .searchable(text: $query)
        .sheet(item: $editing) { EntryEditor(entry: $0) }
    }
}

/// Deductions grouped the way Schedule C lists them.
struct WriteOffsView: View {
    let year: Int
    @Environment(TaxBook.self) private var book

    var body: some View {
        let rows = book.writeOffs(year)
        List {
            if rows.isEmpty {
                Text("No expenses or mileage recorded for \(String(year)).").foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(rows) { row in
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.isMileage ? "Car & Truck (mileage)" : row.category.title)
                                    if row.isMileage {
                                        Text("\(book.miles(year).formatted(.number.precision(.fractionLength(0...1)))) business miles")
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else if row.category == .meals {
                                        Text("50% of the cost").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: row.isMileage ? "car.fill" : row.category.symbol)
                            }
                            Spacer()
                            Text(row.amount.dollars).monospacedDigit()
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Amounts are what you can deduct. Mileage uses the IRS business rate for the date of each trip. If you deduct mileage for a car, don't also deduct its gas and repairs. Reimbursed trips and expenses aren't included.")
                        if !TaxYearRules.forYear(year).mileageAnnounced && book.miles(year) > 0 {
                            Text("The IRS hasn't announced the \(String(year)) mileage rate yet, so mileage uses the last rate for now.")
                        }
                    }
                }
                Section {
                    HStack {
                        Text("Total Write-offs").fontWeight(.semibold)
                        Spacer()
                        Text(book.deductions(year).dollars).monospacedDigit().fontWeight(.semibold)
                    }
                }
            }
        }
        .navigationTitle("Write-offs")
    }
}
