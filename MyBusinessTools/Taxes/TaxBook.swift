import Foundation
import Observation

enum EntryKind: String, Codable, CaseIterable, Identifiable {
    case income, expense, mileage

    var id: Self { self }

    var title: String {
        switch self {
        case .income: "Income"
        case .expense: "Expense"
        case .mileage: "Mileage"
        }
    }

    var symbol: String {
        switch self {
        case .income: "arrow.down.circle.fill"
        case .expense: "arrow.up.circle.fill"
        case .mileage: "car.fill"
        }
    }
}

/// Write-off categories, following the expense lines of Schedule C.
enum ExpenseCategory: String, Codable, CaseIterable, Identifiable {
    case advertising, car, fees, contractLabor, insurance, legal, office, rent, repairs, supplies
    case taxesLicenses, travel, meals, utilities, phone, software, homeOffice, other

    var id: Self { self }

    var title: String {
        switch self {
        case .advertising: "Advertising"
        case .car: "Car & Truck (actual costs)"
        case .fees: "Commissions & Fees"
        case .contractLabor: "Contract Labor"
        case .insurance: "Insurance"
        case .legal: "Legal & Professional"
        case .office: "Office Expenses"
        case .rent: "Rent & Leases"
        case .repairs: "Repairs & Maintenance"
        case .supplies: "Supplies"
        case .taxesLicenses: "Taxes & Licenses"
        case .travel: "Travel"
        case .meals: "Business Meals"
        case .utilities: "Utilities"
        case .phone: "Phone & Internet"
        case .software: "Software & Subscriptions"
        case .homeOffice: "Home Office"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .advertising: "megaphone"
        case .car: "fuelpump"
        case .fees: "creditcard"
        case .contractLabor: "person.2"
        case .insurance: "shield"
        case .legal: "building.columns"
        case .office: "paperclip"
        case .rent: "building.2"
        case .repairs: "wrench.and.screwdriver"
        case .supplies: "shippingbox"
        case .taxesLicenses: "doc.text"
        case .travel: "airplane"
        case .meals: "fork.knife"
        case .utilities: "bolt"
        case .phone: "wifi"
        case .software: "app.badge"
        case .homeOffice: "house"
        case .other: "ellipsis.circle"
        }
    }

    /// Share of the cost that's deductible.
    var deductibleShare: Double { self == .meals ? 0.5 : 1 }
}

struct TaxEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: EntryKind
    var date: Date
    /// Dollars, or miles for mileage.
    var amount: Double
    var category: ExpenseCategory = .other
    var note = ""
    /// A scan in the Scans library kept as the receipt.
    var receiptID: UUID?
    /// Where a mileage record started and ended. Older records only have miles and a note.
    var trip: Trip?
    /// Who an expense was paid to.
    var merchant: String?
    /// True when someone pays the user back for this expense or trip, so it isn't a write-off.
    var isReimbursed: Bool?
    /// Dollars a mile agreed with whoever pays the user back. Nil uses the IRS rate.
    var customRate: Double?

    var year: Int { Calendar(identifier: .gregorian).component(.year, from: date) }

    /// What this entry takes off profit.
    func deduction(_ rules: TaxYearRules) -> Double {
        if isReimbursed == true { return 0 }
        return switch kind {
        case .income: 0
        case .expense: amount * category.deductibleShare
        case .mileage: amount * rules.mileageRate(on: date)
        }
    }

    var useTitle: String { isReimbursed == true ? "Reimbursement" : "Tax write-off" }

    static func receiptName(merchant: String?, date: Date) -> String {
        let day = date.formatted(.dateTime.month(.abbreviated).day().year())
        return merchant.flatMap { $0.isEmpty ? nil : "\($0) receipt, \(day)" } ?? "Receipt, \(day)"
    }

    /// Dollars a mile for a mileage record.
    var mileageRate: Double {
        (isReimbursed == true ? customRate : nil) ?? TaxYearRules.forYear(year).mileageRate(on: date)
    }

    /// What a mileage record is worth, to the cent. The nudge makes exact half cents round up, as
    /// Excel does, though binary fractions store some of them a hair low (43.8 mi × 72.5¢ = $31.755).
    var mileageValue: Double { (amount * mileageRate * 100 + 1e-6).rounded() / 100 }
}

/// One line of the write-offs summary.
struct WriteOff: Identifiable {
    let category: ExpenseCategory
    let amount: Double
    let isMileage: Bool
    var id: String { isMileage ? "mileage" : category.rawValue }
}

struct TaxPayment: Codable, Identifiable, Hashable {
    var id = UUID()
    var year: Int
    var quarter: Int
    var date: Date
    var amount: Double
    var note = ""
}

/// Income, expenses, mileage and estimated payments, kept only on this iPhone in one file using
/// iOS Data Protection's strongest class (encrypted whenever the phone is locked).
@MainActor
@Observable
final class TaxBook {
    private(set) var entries: [TaxEntry] = []
    private(set) var payments: [TaxPayment] = []
    var profile = TaxProfile() { didSet { if profile != oldValue { save() } } }
    /// A trip that's been started but not finished.
    private(set) var tripUnderway: StartedTrip?
    var lastError: String?

    private struct Saved: Codable {
        var entries: [TaxEntry]
        var payments: [TaxPayment]
        var profile: TaxProfile
        var tripUnderway: StartedTrip?
    }

    @ObservationIgnored private let fileURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("Taxes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        fileURL = folder.appendingPathComponent("book.json")
        load()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoTaxes") { addDemoData() }
        #endif
    }

    // MARK: - Queries

    func entries(in year: Int) -> [TaxEntry] {
        entries.filter { $0.year == year }.sorted { $0.date > $1.date }
    }

    func payments(in year: Int) -> [TaxPayment] {
        payments.filter { $0.year == year }.sorted { $0.date > $1.date }
    }

    func income(_ year: Int, through end: Date = .distantFuture) -> Double {
        entries.filter { $0.year == year && $0.kind == .income && $0.date <= end }.reduce(0) { $0 + $1.amount }
    }

    func deductions(_ year: Int, through end: Date = .distantFuture) -> Double {
        let rules = TaxYearRules.forYear(year)
        return entries.filter { $0.year == year && $0.date <= end }.reduce(0) { $0 + $1.deduction(rules) }
    }

    func netProfit(_ year: Int, through end: Date = .distantFuture) -> Double {
        income(year, through: end) - deductions(year, through: end)
    }

    func paid(_ year: Int, quarter: Int? = nil) -> Double {
        payments.filter { $0.year == year && (quarter == nil || $0.quarter == quarter) }.reduce(0) { $0 + $1.amount }
    }

    /// Deductions by category for the year, largest first. Mileage is reported as Car & Truck.
    func writeOffs(_ year: Int) -> [WriteOff] {
        let rules = TaxYearRules.forYear(year)
        var totals: [ExpenseCategory: Double] = [:]
        var mileage = 0.0
        for e in entries where e.year == year && e.isReimbursed != true {
            switch e.kind {
            case .expense: totals[e.category, default: 0] += e.deduction(rules)
            case .mileage: mileage += e.deduction(rules)
            case .income: break
            }
        }
        var rows = totals.map { WriteOff(category: $0.key, amount: $0.value, isMileage: false) }
        if mileage > 0 { rows.append(WriteOff(category: .car, amount: mileage, isMileage: true)) }
        return rows.sorted { $0.amount > $1.amount }
    }

    /// Deductible business miles.
    func miles(_ year: Int) -> Double {
        entries.filter { $0.year == year && $0.kind == .mileage && $0.isReimbursed != true }.reduce(0) { $0 + $1.amount }
    }

    /// Mileage records, newest first.
    var trips: [TaxEntry] {
        entries.filter { $0.kind == .mileage }.sorted { $0.date > $1.date }
    }

    /// Expense records, newest first.
    var expenses: [TaxEntry] {
        entries.filter { $0.kind == .expense }.sorted { $0.date > $1.date }
    }

    /// Places used before, most recent first.
    var recentPlaces: [TripPlace] {
        var seen = Set<String>()
        return trips.compactMap(\.trip).flatMap { [$0.end, $0.start] }.filter { seen.insert($0.text).inserted }
    }

    // MARK: - Estimates

    /// What should have been paid in by each quarter's due date, building up through the year.
    /// Finished periods use the income actually earned in them, annualized as the IRS does;
    /// periods still under way use this year's pace so far.
    func cumulativeTargets(_ year: Int, now: Date = .now) -> [Int: Double] {
        let rules = TaxYearRules.forYear(year)
        let cal = Calendar(identifier: .gregorian)
        let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        let end = cal.date(from: DateComponents(year: year + 1, month: 1, day: 1))!
        let elapsed = min(max(now.timeIntervalSince(start), 0), end.timeIntervalSince(start))
        let pace = elapsed > 0 ? netProfit(year, through: now) * end.timeIntervalSince(start) / elapsed : 0

        var result: [Int: Double] = [:]
        var previous = 0.0
        for q in TaxQuarter.all(for: year) {
            let endOfPeriod = cal.date(byAdding: .day, value: 1, to: q.periodEnd)!
            let annual = endOfPeriod <= now ? netProfit(year, through: q.periodEnd) * q.factor : pace
            let tax = TaxMath.estimate(netProfit: annual, profile: profile, rules: rules).total
            previous = max(previous, tax * Double(q.number) / 4)
            result[q.number] = previous
        }
        return result
    }

    /// Estimated tax on the whole year's profit so far.
    func estimateSoFar(_ year: Int) -> TaxEstimate {
        TaxMath.estimate(netProfit: netProfit(year), profile: profile, rules: .forYear(year))
    }

    /// Per-quarter payment that's safe from underpayment penalties, based on last year's tax.
    var safeHarborPayment: Double? {
        guard profile.lastYearTax > 0 else { return nil }
        return profile.lastYearTax * (profile.lastYearHighIncome ? 1.1 : 1) / 4
    }

    // MARK: - Changes

    func setTripUnderway(_ trip: StartedTrip?) {
        tripUnderway = trip
        save()
    }

    func save(_ entry: TaxEntry) {
        if let i = entries.firstIndex(where: { $0.id == entry.id }) { entries[i] = entry } else { entries.append(entry) }
        save()
    }

    func delete(_ entry: TaxEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    func save(_ payment: TaxPayment) {
        if let i = payments.firstIndex(where: { $0.id == payment.id }) { payments[i] = payment } else { payments.append(payment) }
        save()
    }

    func delete(_ payment: TaxPayment) {
        payments.removeAll { $0.id == payment.id }
        save()
    }

    /// Clears a receipt link when its scan is deleted.
    func forgetReceipts(notIn ids: Set<UUID>) {
        var changed = false
        for i in entries.indices where entries[i].receiptID.map({ !ids.contains($0) }) ?? false {
            entries[i].receiptID = nil
            changed = true
        }
        if changed { save() }
    }

    // MARK: - Export

    /// A spreadsheet of the year's entries and payments, for an accountant or tax software.
    func csv(_ year: Int) -> URL? {
        let rules = TaxYearRules.forYear(year)
        let date = DateFormatter()
        date.dateFormat = "yyyy-MM-dd"
        func field(_ s: String) -> String { "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" }
        func money(_ v: Double) -> String { String(format: "%.2f", v) }

        var lines = ["Date,Type,Category,Description,Amount,Miles,Deductible"]
        for e in entries(in: year).reversed() {
            let amount = e.kind == .mileage ? "" : money(e.amount)
            let miles = e.kind == .mileage ? String(format: "%.1f", e.amount) : ""
            let category = e.kind == .expense ? e.category.title + (e.isReimbursed == true ? " (reimbursed, not deductible)" : "")
                : (e.kind == .mileage ? (e.isReimbursed == true ? "Reimbursed mileage (not deductible)" : "Car & Truck (mileage)") : "")
            let description = [e.trip?.summary, e.merchant, e.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": ")
            lines.append([date.string(from: e.date), e.kind.title, field(category), field(description), amount, miles,
                          e.kind == .income ? "" : money(e.deduction(rules))].joined(separator: ","))
        }
        for p in payments(in: year).reversed() {
            lines.append([date.string(from: p.date), "Estimated Payment", "Q\(p.quarter)", field(p.note), money(p.amount), "", ""]
                .joined(separator: ","))
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Business Taxes \(year).csv")
        do {
            try Data(lines.joined(separator: "\n").utf8).write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            lastError = "Couldn't create the spreadsheet."
            return nil
        }
    }

    // MARK: - Storage

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: data)
            entries = saved.entries
            payments = saved.payments
            profile = saved.profile
            tripUnderway = saved.tripUnderway
        } catch {
            lastError = "Your tax records couldn't be read."
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(Saved(entries: entries, payments: payments, profile: profile, tripUnderway: tripUnderway))
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            lastError = "Your change couldn't be saved. Check that the iPhone has free space."
        }
    }

    #if DEBUG
    /// Testing aid: launch with `-demoTaxes YES` to fill the year with sample records.
    private func addDemoData() {
        guard entries.isEmpty else { return }
        let cal = Calendar(identifier: .gregorian)
        let year = cal.component(.year, from: .now)
        func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: year, month: m, day: d))! }
        entries = [
            TaxEntry(kind: .income, date: day(1, 20), amount: 6_500, note: "Website redesign — Lopez Bakery"),
            TaxEntry(kind: .income, date: day(3, 2), amount: 4_200, note: "Monthly retainer — Harbor Dental"),
            TaxEntry(kind: .income, date: day(5, 14), amount: 9_800, note: "App prototype — Brightside Gym"),
            TaxEntry(kind: .income, date: day(8, 3), amount: 7_250, note: "Brand kit — Fern & Co"),
            TaxEntry(kind: .income, date: day(10, 21), amount: 11_400, note: "E-commerce build — Tidewater Goods"),
            TaxEntry(kind: .expense, date: day(1, 5), amount: 599, category: .software, note: "Design tools, yearly"),
            TaxEntry(kind: .expense, date: day(2, 11), amount: 1_299, category: .office, note: "Monitor"),
            TaxEntry(kind: .expense, date: day(4, 18), amount: 86.40, category: .meals, note: "Client lunch", merchant: "Corner Table Kitchen"),
            TaxEntry(kind: .expense, date: day(6, 30), amount: 420, category: .insurance, note: "Liability insurance"),
            TaxEntry(kind: .expense, date: day(9, 9), amount: 75, category: .phone, note: "Phone, business share"),
            TaxEntry(kind: .mileage, date: day(3, 2), amount: 38, note: "Harbor Dental kickoff"),
            TaxEntry(kind: .mileage, date: day(8, 3), amount: 52.5, note: "Fern & Co photo shoot"),
        ]
        let office = TripPlace(name: "Office", address: "1 Ferry Building, San Francisco, CA 94111", latitude: 37.7955, longitude: -122.3937)
        let oakland = TripPlace(name: "Oakland City Hall", address: "1 Frank H Ogawa Plaza, Oakland, CA 94612", latitude: 37.8053, longitude: -122.2727)
        let airport = TripPlace(name: "San Francisco International Airport", address: "San Francisco, CA 94128", latitude: 37.6152, longitude: -122.3899)
        let berkeley = TripPlace(name: "Downtown Berkeley", address: "2180 Milvia St, Berkeley, CA 94704", latitude: 37.8695, longitude: -122.2706)
        func trip(_ m: Int, _ d: Int, _ from: TripPlace, _ to: TripPlace, _ oneWay: Double, round: Bool, _ note: String, reimbursed: Bool = true) -> TaxEntry {
            TaxEntry(kind: .mileage, date: day(m, d), amount: oneWay * (round ? 2 : 1), note: note,
                     trip: Trip(start: from, end: to, isRoundTrip: round, oneWayMiles: oneWay), isReimbursed: reimbursed)
        }
        entries += [
            trip(12, 21, office, oakland, 10.5, round: true, "Permit meeting"),
            trip(12, 17, office, airport, 14.6, round: false, "Flight to client workshop"),
            trip(12, 9, office, berkeley, 13.4, round: true, "Print shop proofs"),
            trip(12, 3, office, oakland, 10.5, round: true, "Plan review"),
            trip(11, 18, office, berkeley, 13.4, round: true, "Supplier meeting"),
        ]
        func expense(_ m: Int, _ d: Int, _ amount: Double, _ category: ExpenseCategory, _ merchant: String, _ note: String) -> TaxEntry {
            TaxEntry(kind: .expense, date: day(m, d), amount: amount, category: category, note: note, merchant: merchant, isReimbursed: true)
        }
        entries += [
            expense(12, 22, 48.60, .supplies, "Paper Crane Supply", "Presentation boards"),
            expense(12, 20, 71.76, .meals, "Corner Table Kitchen", "Lunch with Fern & Co"),
            expense(12, 17, 214.40, .travel, "Bayview Hotel", "Client workshop, one night"),
            expense(12, 9, 132.25, .advertising, "Milvia Print Shop", "Brochure proofs"),
            expense(11, 18, 36.90, .supplies, "Paper Crane Supply", "Sample materials"),
        ]
        payments = [
            TaxPayment(year: year, quarter: 1, date: day(4, 14), amount: 1_800, note: "IRS Direct Pay"),
            TaxPayment(year: year, quarter: 2, date: day(6, 12), amount: 2_400, note: "IRS Direct Pay"),
            TaxPayment(year: year, quarter: 3, date: day(9, 10), amount: 1_650, note: "IRS Direct Pay"),
        ]
        save()
    }
    #endif
}
