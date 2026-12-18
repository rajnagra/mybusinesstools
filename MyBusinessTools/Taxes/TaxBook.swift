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

    var year: Int { Calendar(identifier: .gregorian).component(.year, from: date) }

    /// What this entry takes off profit.
    func deduction(_ rules: TaxYearRules) -> Double {
        switch kind {
        case .income: 0
        case .expense: amount * category.deductibleShare
        case .mileage: amount * rules.mileageRate(on: date)
        }
    }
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
    var lastError: String?

    private struct Saved: Codable {
        var entries: [TaxEntry]
        var payments: [TaxPayment]
        var profile: TaxProfile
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
        for e in entries where e.year == year {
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

    func miles(_ year: Int) -> Double {
        entries.filter { $0.year == year && $0.kind == .mileage }.reduce(0) { $0 + $1.amount }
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
            let category = e.kind == .expense ? e.category.title : (e.kind == .mileage ? "Car & Truck (mileage)" : "")
            lines.append([date.string(from: e.date), e.kind.title, field(category), field(e.note), amount, miles,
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
        } catch {
            lastError = "Your tax records couldn't be read."
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(Saved(entries: entries, payments: payments, profile: profile))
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
            TaxEntry(kind: .income, date: day(5, 14), amount: 9_800, note: "App prototype — Northwind"),
            TaxEntry(kind: .income, date: day(8, 3), amount: 7_250, note: "Brand kit — Fern & Co"),
            TaxEntry(kind: .income, date: day(10, 21), amount: 11_400, note: "E-commerce build — Tidewater Goods"),
            TaxEntry(kind: .expense, date: day(1, 5), amount: 599, category: .software, note: "Design tools, yearly"),
            TaxEntry(kind: .expense, date: day(2, 11), amount: 1_299, category: .office, note: "Monitor"),
            TaxEntry(kind: .expense, date: day(4, 18), amount: 86.40, category: .meals, note: "Client lunch"),
            TaxEntry(kind: .expense, date: day(6, 30), amount: 420, category: .insurance, note: "Liability insurance"),
            TaxEntry(kind: .expense, date: day(9, 9), amount: 75, category: .phone, note: "Phone, business share"),
            TaxEntry(kind: .mileage, date: day(3, 2), amount: 38, note: "Harbor Dental kickoff"),
            TaxEntry(kind: .mileage, date: day(8, 3), amount: 52.5, note: "Fern & Co photo shoot"),
        ]
        payments = [
            TaxPayment(year: year, quarter: 1, date: day(4, 14), amount: 1_800, note: "IRS Direct Pay"),
            TaxPayment(year: year, quarter: 2, date: day(6, 12), amount: 2_400, note: "IRS Direct Pay"),
        ]
        save()
    }
    #endif
}
