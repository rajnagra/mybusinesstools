import Foundation

enum FilingStatus: String, Codable, CaseIterable, Identifiable {
    case single, joint, separate, head

    var id: Self { self }

    var title: String {
        switch self {
        case .single: "Single"
        case .joint: "Married Filing Jointly"
        case .separate: "Married Filing Separately"
        case .head: "Head of Household"
        }
    }
}

/// Federal figures for one tax year. Only years whose IRS numbers are published are built in;
/// later years fall back to the newest table (and the app says so).
struct TaxYearRules {
    let year: Int
    let standardDeduction: [FilingStatus: Double]
    /// Upper edge of each bracket and its rate; the last bracket has no edge.
    let brackets: [FilingStatus: [(upTo: Double, rate: Double)]]
    let socialSecurityWageBase: Double
    let additionalMedicareThreshold: [FilingStatus: Double]
    /// The qualified business income deduction is applied in full only below this taxable income.
    let qbiThreshold: [FilingStatus: Double]
    /// Business standard mileage rate, which can change mid-year.
    let mileageRates: [(from: DateComponents, rate: Double)]
    /// False while the IRS hasn't announced the year's mileage rate and the last known rate stands in.
    var mileageAnnounced = true

    func mileageRate(on date: Date) -> Double {
        let cal = Calendar(identifier: .gregorian)
        var rate = mileageRates.first?.rate ?? 0
        for step in mileageRates {
            if let start = cal.date(from: step.from), date >= start { rate = step.rate }
        }
        return rate
    }

    /// 2026 figures: IRS Rev. Proc. 2025-32 (brackets, standard deduction), SSA wage base,
    /// Notice 2026-10 and Announcement 2026-11 (72.5¢ a mile, then 76¢ from July 1).
    static let y2026 = TaxYearRules(
        year: 2026,
        standardDeduction: [.single: 16_100, .separate: 16_100, .joint: 32_200, .head: 24_150],
        brackets: [
            .single: [(12_400, 0.10), (50_400, 0.12), (105_700, 0.22), (201_775, 0.24), (256_225, 0.32), (640_600, 0.35), (.infinity, 0.37)],
            .separate: [(12_400, 0.10), (50_400, 0.12), (105_700, 0.22), (201_775, 0.24), (256_225, 0.32), (384_350, 0.35), (.infinity, 0.37)],
            .joint: [(24_800, 0.10), (100_800, 0.12), (211_400, 0.22), (403_550, 0.24), (512_450, 0.32), (768_700, 0.35), (.infinity, 0.37)],
            .head: [(17_700, 0.10), (67_450, 0.12), (105_700, 0.22), (201_750, 0.24), (256_200, 0.32), (640_600, 0.35), (.infinity, 0.37)],
        ],
        socialSecurityWageBase: 184_500,
        additionalMedicareThreshold: [.single: 200_000, .head: 200_000, .joint: 250_000, .separate: 125_000],
        qbiThreshold: [.single: 201_750, .head: 201_750, .separate: 201_750, .joint: 403_500],
        mileageRates: [
            (DateComponents(year: 2026, month: 1, day: 1), 0.725),
            (DateComponents(year: 2026, month: 7, day: 1), 0.76),
        ]
    )

    /// 2027 figures: IRS Rev. Proc. 2026-35 (brackets, standard deduction, § 199A thresholds) and
    /// the SSA wage base. The 2027 mileage rate wasn't announced as of Dec 17, 2026, so the
    /// late-2026 rate of 76¢ stands in until it is.
    static let y2027 = TaxYearRules(
        year: 2027,
        standardDeduction: [.single: 16_600, .separate: 16_600, .joint: 33_200, .head: 24_925],
        brackets: [
            .single: [(12_800, 0.10), (52_025, 0.12), (109_125, 0.22), (208_325, 0.24), (264_550, 0.32), (661_375, 0.35), (.infinity, 0.37)],
            .separate: [(12_800, 0.10), (52_025, 0.12), (109_125, 0.22), (208_325, 0.24), (264_550, 0.32), (396_825, 0.35), (.infinity, 0.37)],
            .joint: [(25_600, 0.10), (104_050, 0.12), (218_250, 0.22), (416_650, 0.24), (529_100, 0.32), (793_650, 0.35), (.infinity, 0.37)],
            .head: [(18_250, 0.10), (69_650, 0.12), (109_100, 0.22), (208_300, 0.24), (264_550, 0.32), (661_350, 0.35), (.infinity, 0.37)],
        ],
        socialSecurityWageBase: 192_300,
        additionalMedicareThreshold: [.single: 200_000, .head: 200_000, .joint: 250_000, .separate: 125_000],
        qbiThreshold: [.single: 208_300, .head: 208_300, .separate: 208_325, .joint: 416_600],
        mileageRates: [(DateComponents(year: 2027, month: 1, day: 1), 0.76)],
        mileageAnnounced: false
    )

    static let known: [TaxYearRules] = [.y2026, .y2027]

    static func forYear(_ year: Int) -> TaxYearRules {
        known.last { $0.year <= year } ?? known[0]
    }

    static func isExact(_ year: Int) -> Bool { known.contains { $0.year == year } }

    func incomeTax(_ taxable: Double, _ status: FilingStatus) -> Double {
        var tax = 0.0, lower = 0.0
        for (upTo, rate) in brackets[status] ?? [] {
            guard taxable > lower else { break }
            tax += (min(taxable, upTo) - lower) * rate
            lower = upTo
        }
        return tax
    }
}

/// The user's situation, used to place business income in the right bracket.
struct TaxProfile: Codable, Equatable {
    var filing: FilingStatus = .single
    /// W-2 wages (or a spouse's, when filing jointly). Their own withholding covers their tax.
    var wages: Double = 0
    /// Other taxable income, such as interest.
    var otherIncome: Double = 0
    /// State income tax as a flat percentage of business profit.
    var statePercent: Double = 0
    /// Last year's total tax, for the safe-harbor amount. Zero hides it.
    var lastYearTax: Double = 0
    /// Last year's AGI was over $150,000 ($75,000 if married filing separately), so safe harbor is 110%.
    var lastYearHighIncome = false
}

struct TaxEstimate: Equatable {
    var netProfit = 0.0
    var selfEmploymentTax = 0.0
    var incomeTax = 0.0
    var stateTax = 0.0
    var total: Double { selfEmploymentTax + incomeTax + stateTax }

    /// Share of profit to set aside.
    var rate: Double { netProfit > 0 ? total / netProfit : 0 }
}

enum TaxMath {
    /// Tax caused by `netProfit` of self-employment income for a whole year: self-employment tax,
    /// the extra federal income tax it adds on top of other income, and state tax.
    static func estimate(netProfit: Double, profile p: TaxProfile, rules r: TaxYearRules) -> TaxEstimate {
        var e = TaxEstimate(netProfit: netProfit)
        guard netProfit > 0 else { return e }

        let seBase = netProfit * 0.9235
        var halfSE = 0.0
        if seBase >= 400 {
            let ssRoom = max(0, r.socialSecurityWageBase - p.wages)
            let socialSecurity = min(seBase, ssRoom) * 0.124
            let medicare = seBase * 0.029
            let threshold = r.additionalMedicareThreshold[p.filing] ?? 200_000
            let extraMedicare = max(0, min(seBase, seBase + p.wages - threshold)) * 0.009
            e.selfEmploymentTax = socialSecurity + medicare + extraMedicare
            // Half of self-employment tax (not the extra Medicare) is deducted from income.
            halfSE = (socialSecurity + medicare) / 2
        }
        let deduction = r.standardDeduction[p.filing] ?? 0
        let otherTaxable = max(0, p.wages + p.otherIncome - deduction)

        var taxable = max(0, p.wages + p.otherIncome + netProfit - halfSE - deduction)
        // Qualified business income deduction: 20%, in full below the threshold. Above it the
        // rules depend on the kind of business, so it's left out (the estimate runs high, not low).
        if taxable <= r.qbiThreshold[p.filing] ?? 0 {
            taxable -= min(0.2 * max(0, netProfit - halfSE), 0.2 * taxable)
        }
        e.incomeTax = max(0, r.incomeTax(taxable, p.filing) - r.incomeTax(otherTaxable, p.filing))
        e.stateTax = netProfit * p.statePercent / 100
        return e
    }
}

/// One of the four estimated-tax payments for a tax year.
struct TaxQuarter: Identifiable, Equatable {
    let number: Int
    /// Last day of the income period it covers (IRS annualization periods).
    let periodEnd: Date
    let due: Date
    /// Annualization factor for income through `periodEnd`.
    let factor: Double

    var id: Int { number }
    var title: String { "Q\(number)" }

    static func all(for year: Int) -> [TaxQuarter] {
        let cal = Calendar(identifier: .gregorian)
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
        return [
            TaxQuarter(number: 1, periodEnd: day(year, 3, 31), due: dueDate(year, 4), factor: 4),
            TaxQuarter(number: 2, periodEnd: day(year, 5, 31), due: dueDate(year, 6), factor: 2.4),
            TaxQuarter(number: 3, periodEnd: day(year, 8, 31), due: dueDate(year, 9), factor: 1.5),
            TaxQuarter(number: 4, periodEnd: day(year, 12, 31), due: dueDate(year + 1, 1), factor: 1),
        ]
    }

    /// The 15th of the month, moved past weekends and federal holidays that fall on it
    /// (Martin Luther King Jr. Day, and DC's Emancipation Day for April).
    static func dueDate(_ year: Int, _ month: Int) -> Date {
        let cal = Calendar(identifier: .gregorian)
        var date = cal.date(from: DateComponents(year: year, month: month, day: 15))!
        while cal.isDateInWeekend(date) || isHoliday(date, cal) {
            date = cal.date(byAdding: .day, value: 1, to: date)!
        }
        return date
    }

    private static func isHoliday(_ date: Date, _ cal: Calendar) -> Bool {
        let c = cal.dateComponents([.year, .month, .day, .weekday, .weekdayOrdinal], from: date)
        // MLK Day: third Monday of January.
        if c.month == 1, c.weekday == 2, c.weekdayOrdinal == 3 { return true }
        // Emancipation Day: April 16, observed Friday the 15th or Monday the 17th.
        if c.month == 4 {
            let sixteenth = cal.date(from: DateComponents(year: c.year, month: 4, day: 16))!
            var observed = sixteenth
            switch cal.component(.weekday, from: sixteenth) {
            case 7: observed = cal.date(byAdding: .day, value: -1, to: sixteenth)!
            case 1: observed = cal.date(byAdding: .day, value: 1, to: sixteenth)!
            default: break
            }
            return cal.isDate(date, inSameDayAs: observed)
        }
        return false
    }
}
