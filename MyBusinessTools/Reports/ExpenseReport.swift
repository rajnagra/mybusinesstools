import PDFKit
import SwiftUI
import UIKit

/// Expenses and trips in a period, ready to export as a PDF or an Excel workbook. The PDF can end
/// with the scanned receipts, numbered to match the list.
struct ExpenseReport: Sendable {
    enum Scope: String, CaseIterable, Identifiable {
        case reimbursed, writeOffs, all
        var id: Self { self }

        var title: String {
            switch self {
            case .reimbursed: "Reimbursement"
            case .writeOffs: "Tax Write-offs"
            case .all: "Everything"
            }
        }

        func includes(_ entry: TaxEntry) -> Bool {
            switch self {
            case .reimbursed: entry.isReimbursed == true
            case .writeOffs: entry.isReimbursed != true
            case .all: true
            }
        }
    }

    struct Receipt: Sendable {
        let number: Int
        let url: URL
        let caption: String
    }

    let expenses: [TaxEntry]
    let trips: [TaxEntry]
    /// By scan. Two expenses on the same scan share its number.
    let receipts: [UUID: Receipt]
    let from: Date
    let to: Date
    let scope: Scope
    let name: String
    let showsExpenses: Bool
    let showsMileage: Bool

    /// Includes records on both end dates, oldest first. `receiptFile` finds a receipt's PDF.
    init(entries: [TaxEntry], expenses: Bool, mileage: Bool, from: Date, to: Date, scope: Scope, name: String, receiptFile: (UUID) -> URL?) {
        let cal = Calendar.current
        let start = cal.startOfDay(for: min(from, to))
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: max(from, to)))!
        let included = entries.filter { $0.date >= start && $0.date < end && scope.includes($0) }.sorted { $0.date < $1.date }
        self.expenses = expenses ? included.filter { $0.kind == .expense } : []
        trips = mileage ? included.filter { $0.kind == .mileage } : []
        showsExpenses = expenses
        showsMileage = mileage
        self.from = min(from, to)
        self.to = max(from, to)
        self.scope = scope
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)

        var receipts: [UUID: Receipt] = [:]
        for e in self.expenses {
            guard let id = e.receiptID, receipts[id] == nil, let url = receiptFile(id) else { continue }
            let what = [e.merchant ?? "", e.note, e.category.title].first { !$0.isEmpty } ?? ""
            receipts[id] = Receipt(number: receipts.count + 1, url: url,
                                   caption: "\(what)  ·  \(Self.day(e.date))  ·  \(e.amount.dollars)")
        }
        self.receipts = receipts
    }

    var isEmpty: Bool { expenses.isEmpty && trips.isEmpty }
    var expenseTotal: Double { expenses.reduce(0) { $0 + $1.amount } }
    var totalMiles: Double { trips.reduce(0) { $0 + $1.amount } }
    var mileageTotal: Double { trips.reduce(0) { $0 + $1.mileageValue } }
    var total: Double { expenseTotal + mileageTotal }
    var withoutReceipt: Int { expenses.filter { receipt($0) == nil }.count }

    var period: String { "\(Self.day(from)) – \(Self.day(to))" }

    var title: String {
        if showsExpenses { return "Expense Report" }
        switch scope {
        case .reimbursed: return "Mileage Reimbursement"
        case .writeOffs: return "Business Mileage Log"
        case .all: return "Mileage Report"
        }
    }

    private static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day().year()) }

    private func receipt(_ e: TaxEntry) -> Receipt? { e.receiptID.flatMap { receipts[$0] } }

    private var pendingRateNote: String? {
        let years = Set(trips.filter { $0.isReimbursed != true || $0.customRate == nil }.map(\.year))
            .filter { !TaxYearRules.forYear($0).mileageAnnounced }.sorted()
        guard let year = years.first else { return nil }
        return "The IRS hadn't announced the \(String(year)) mileage rate when this was made, so the previous rate was used."
    }

    // MARK: - Files

    func excelFile() throws -> URL { try write(workbook().data(), "xlsx") }
    func pdfFile(receiptPages: Bool) throws -> URL { try write(pdf(receiptPages: receiptPages), "pdf") }

    private func write(_ data: Data, _ kind: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let url = folder.appendingPathComponent("\(title) \(day.string(from: from)) to \(day.string(from: to)).\(kind)")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    // MARK: - Excel

    private func workbook() -> Workbook {
        var heading: [[Workbook.Cell]] = [[.text(title, .title)]]
        if !name.isEmpty { heading.append([.text("Name: \(name)")]) }
        heading.append([.text("Period: \(period)")])

        var sheets: [Workbook.Sheet] = []
        var totals: (expenses: String, miles: String, mileage: String) = ("", "", "")
        let both = !expenses.isEmpty && !trips.isEmpty

        /// Adds a sheet of rows under column titles, with a total row, and returns the total row's number.
        func addSheet(_ name: String, widths: [Double], titles: [String], entries: [TaxEntry], note: String? = nil,
                      row: (TaxEntry, Int) -> [Workbook.Cell], total: (String) -> [Workbook.Cell]) -> Int {
            var rows = both ? [[.text(name, .title)]] : heading
            if let note { rows.append([.text(note)]) }
            rows.append([])
            rows.append(titles.map { .text($0, .header) })
            let header = rows.count
            for e in entries { rows.append(row(e, rows.count + 1)) }
            rows.append(total("\(header + 1):#\(rows.count)"))
            sheets.append(.init(name: name, columnWidths: widths, rows: rows, headerRow: header))
            return rows.count
        }
        /// "5:#9" for column K becomes SUM(K5:K9).
        func sum(_ column: String, _ range: String) -> String { "SUM(\(column)\(range.replacingOccurrences(of: "#", with: column)))" }
        func blank(_ count: Int) -> [Workbook.Cell] { Array(repeating: .text("", .totalText), count: count) }

        if !expenses.isEmpty {
            let last = addSheet("Expenses", widths: [14, 28, 26, 36, 16, 10, 13],
                                titles: ["Date", "Merchant", "Category", "Purpose", "Type", "Receipt", "Amount"], entries: expenses) { e, _ in
                [.date(e.date), .text(e.merchant ?? "", .text), .text(e.category.title, .text), .text(e.note, .text), .text(e.useTitle, .text),
                 .text(receipt(e).map { "#\($0.number)" } ?? "None", .text), .number(e.amount, .money)]
            } total: { range in
                [.text("Total", .totalText)] + blank(5) + [.formula(sum("G", range), value: expenseTotal, .totalMoney)]
            }
            totals.expenses = "Expenses!G\(last)"
        }
        if !trips.isEmpty {
            let last = addSheet("Mileage", widths: [14, 24, 34, 24, 34, 11, 30, 16, 10, 13, 13],
                                titles: ["Date", "From", "From Address", "To", "To Address", "Round Trip", "Purpose", "Type", "Miles", "Rate per Mile", "Amount"],
                                entries: trips, note: pendingRateNote) { e, r in
                [.date(e.date),
                 .text(e.trip?.start.name ?? "", .text), .text(e.trip?.start.address ?? "", .text),
                 .text(e.trip?.end.name ?? "", .text), .text(e.trip?.end.address ?? "", .text),
                 .text(e.trip.map { $0.isRoundTrip ? "Yes" : "No" } ?? "", .text),
                 .text(e.note, .text), .text(e.useTitle, .text),
                 .number(e.amount, .miles), .number(e.mileageRate, .rate),
                 .formula("ROUND(I\(r)*J\(r),2)", value: e.mileageValue, .money)]
            } total: { range in
                [.text("Total", .totalText)] + blank(7)
                    + [.formula(sum("I", range), value: totalMiles, .totalMiles), .text("", .totalText), .formula(sum("K", range), value: mileageTotal, .totalMoney)]
            }
            totals.miles = "Mileage!I\(last)"
            totals.mileage = "Mileage!K\(last)"
        }
        if both {
            let first = heading.count + 3
            let rows = heading + [
                [],
                [.text("", .header), .text("Records", .header), .text("Miles", .header), .text("Amount", .header)],
                [.text("Expenses"), .number(Double(expenses.count), .plain), .empty, .formula(totals.expenses, value: expenseTotal, .money)],
                [.text("Mileage"), .number(Double(trips.count), .plain), .formula(totals.miles, value: totalMiles, .miles),
                 .formula(totals.mileage, value: mileageTotal, .money)],
                [.text("Total", .totalText), .text("", .totalText), .text("", .totalText),
                 .formula("SUM(D\(first):D\(first + 1))", value: total, .totalMoney)],
            ]
            sheets.insert(.init(name: "Summary", columnWidths: [30, 12, 12, 14], rows: rows, headerRow: nil), at: 0)
        }
        return Workbook(sheets: sheets)
    }

    // MARK: - PDF

    private struct Column {
        let title: String
        let width: CGFloat
        var isNumber = false
    }

    private func pdf(receiptPages: Bool) -> Data {
        let page = CGRect(x: 0, y: 0, width: 792, height: 612) // US Letter, landscape
        let margin: CGFloat = 40, bottom = page.height - 50
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "My Business Tools"]

        func styled(_ s: String, size: CGFloat = 9.5, bold: Bool = false, color: UIColor = .black, right: Bool = false) -> NSAttributedString {
            let p = NSMutableParagraphStyle()
            p.alignment = right ? .right : .left
            return NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
                                                              .foregroundColor: color, .paragraphStyle: p])
        }
        /// Main text with smaller gray text under it.
        func stacked(_ main: String, _ detail: String) -> NSAttributedString {
            let s = NSMutableAttributedString(attributedString: styled(main))
            if !detail.isEmpty { s.append(styled((main.isEmpty ? "" : "\n") + detail, size: 8, color: .darkGray)) }
            return s
        }
        func place(_ p: TripPlace?) -> NSAttributedString { stacked(p?.name ?? "", p.map { $0.address == $0.name ? "" : $0.address } ?? "") }
        func purpose(_ e: TaxEntry) -> NSAttributedString {
            stacked(e.note, [e.trip?.isRoundTrip == true ? "Round trip" : "", scope == .all ? e.useTitle : ""].filter { !$0.isEmpty }.joined(separator: " · "))
        }
        func height(_ s: NSAttributedString, _ width: CGFloat) -> CGFloat {
            ceil(s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        }
        let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1...2))
        let rateFormat = FloatingPointFormatStyle<Double>.Currency(code: "USD").precision(.fractionLength(2...3))

        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { context in
            var y: CGFloat = 0, pageNumber = 0

            func pageFooter(_ size: CGSize) {
                pageNumber += 1
                styled("Page \(pageNumber)", size: 8, color: .gray, right: true)
                    .draw(in: CGRect(x: margin, y: size.height - 34, width: size.width - margin * 2, height: 12))
            }
            func beginPage() {
                context.beginPage()
                pageFooter(page.size)
                y = margin
            }
            func line(_ y: CGFloat, _ color: UIColor, _ width: CGFloat) {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: margin, y: y))
                path.addLine(to: CGPoint(x: page.width - margin, y: y))
                path.lineWidth = width
                color.setStroke()
                path.stroke()
            }
            func table(_ heading: String?, _ columns: [Column], _ rows: [[NSAttributedString]], total: [String], note: String? = nil) {
                func draw(_ cells: [NSAttributedString], _ height: CGFloat) {
                    var x = margin
                    for (cell, column) in zip(cells, columns) {
                        cell.draw(with: CGRect(x: x + 3, y: y, width: column.width - 6, height: height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                        x += column.width
                    }
                }
                func columnTitles() {
                    UIColor(red: 0.86, green: 0.91, blue: 0.98, alpha: 1).setFill()
                    UIRectFill(CGRect(x: margin, y: y, width: page.width - margin * 2, height: 20))
                    y += 4
                    draw(columns.map { styled($0.title, bold: true, right: $0.isNumber) }, 14)
                    y += 22
                }
                // Keep the heading with at least a couple of rows.
                if y + 110 > bottom { beginPage() }
                if let heading {
                    styled(heading, size: 13, bold: true).draw(at: CGPoint(x: margin, y: y))
                    y += 22
                }
                columnTitles()
                for cells in rows {
                    let tallest = zip(cells, columns).map { height($0, $1.width - 6) }.max() ?? 12
                    // A row can't be taller than a page; a very long purpose is cut off there.
                    let rowHeight = min(tallest, bottom - margin - 40)
                    if y + rowHeight + 8 > bottom { beginPage(); columnTitles() }
                    draw(cells, rowHeight)
                    y += rowHeight + 4
                    line(y, UIColor(white: 0.82, alpha: 1), 0.5)
                    y += 4
                }
                if y + 40 > bottom { beginPage(); columnTitles() }
                line(y, .black, 1)
                y += 5
                draw(zip(total, columns).map { styled($0, bold: true, right: $1.isNumber) }, 14)
                y += 20
                if let note {
                    styled(note, size: 8, color: .darkGray).draw(at: CGPoint(x: margin, y: y))
                    y += 14
                }
                y += 16
            }

            beginPage()
            styled(title, size: 20, bold: true).draw(at: CGPoint(x: margin, y: y))
            y += 28
            for text in [name, period] where !text.isEmpty {
                styled(text, size: 11, color: .darkGray).draw(at: CGPoint(x: margin, y: y))
                y += 16
            }
            y += 4
            var parts: [String] = []
            if !expenses.isEmpty { parts.append("\(expenses.count) expense\(expenses.count == 1 ? "" : "s"), \(expenseTotal.dollars)") }
            if !trips.isEmpty { parts.append("\(trips.count) trip\(trips.count == 1 ? "" : "s"), \(totalMiles.formatted(number)) miles, \(mileageTotal.dollars)") }
            styled(parts.joined(separator: "  ·  "), size: 11).draw(at: CGPoint(x: margin, y: y))
            y += 18
            styled("Total \(total.dollars)", size: 14, bold: true).draw(at: CGPoint(x: margin, y: y))
            y += 30

            let both = !expenses.isEmpty && !trips.isEmpty
            if !expenses.isEmpty {
                table(both ? "Expenses" : nil, [
                    Column(title: "Date", width: 72), Column(title: "Merchant", width: 150), Column(title: "Category", width: 140),
                    Column(title: "Purpose", width: 220), Column(title: "Receipt", width: 54), Column(title: "Amount", width: 76, isNumber: true),
                ], expenses.map { e in
                    [styled(Self.day(e.date)), styled(e.merchant ?? ""), styled(e.category.title), purpose(e),
                     styled(receipt(e).map { "#\($0.number)" } ?? "None"), styled(e.amount.dollars, right: true)]
                }, total: ["Total", "", "", "", "", expenseTotal.dollars])
            }
            if !trips.isEmpty {
                table(both ? "Mileage" : nil, [
                    Column(title: "Date", width: 72), Column(title: "From", width: 168), Column(title: "To", width: 168), Column(title: "Purpose", width: 134),
                    Column(title: "Miles", width: 50, isNumber: true), Column(title: "Rate", width: 50, isNumber: true), Column(title: "Amount", width: 70, isNumber: true),
                ], trips.map { e in
                    [styled(Self.day(e.date)), place(e.trip?.start), place(e.trip?.end), purpose(e),
                     styled(e.amount.formatted(number), right: true), styled(e.mileageRate.formatted(rateFormat), right: true), styled(e.mileageValue.dollars, right: true)]
                }, total: ["Total", "", "", "", totalMiles.formatted(number), "", mileageTotal.dollars], note: pendingRateNote)
            }

            guard receiptPages else { return }
            var sheet = CGRect(x: 0, y: 0, width: 612, height: 792) // Receipts go on upright pages.
            // Without this, the PDF keeps the first page's size and cuts these pages off.
            let sheetInfo = [kCGPDFContextMediaBox as String: Data(bytes: &sheet, count: MemoryLayout<CGRect>.size)]
            for receipt in receipts.values.sorted(by: { $0.number < $1.number }) {
                let document = PDFDocument(url: receipt.url)
                let isReadable = document.map { !$0.isLocked && $0.pageCount > 0 } ?? false
                let count = isReadable ? document!.pageCount : 1
                for index in 0..<count {
                    context.beginPage(withBounds: sheet, pageInfo: sheetInfo)
                    pageFooter(sheet.size)
                    let suffix = count > 1 ? "  (page \(index + 1) of \(count))" : ""
                    styled("Receipt #\(receipt.number)\(suffix)", size: 13, bold: true).draw(at: CGPoint(x: margin, y: 30))
                    styled(receipt.caption, size: 10, color: .darkGray).draw(in: CGRect(x: margin, y: 48, width: sheet.width - margin * 2, height: 14))
                    let area = CGRect(x: margin, y: 72, width: sheet.width - margin * 2, height: sheet.height - 72 - 44)
                    guard isReadable, let scan = document?.page(at: index) else {
                        styled("This receipt is locked or can't be read, so it isn't shown here.", size: 11).draw(at: area.origin)
                        continue
                    }
                    var size = scan.bounds(for: .cropBox).size
                    if scan.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
                    guard size.width > 0, size.height > 0 else { continue }
                    let scale = min(area.width / size.width, area.height / size.height)
                    let cg = context.cgContext
                    cg.saveGState()
                    // PDF pages draw from the bottom up.
                    cg.translateBy(x: area.midX - size.width * scale / 2, y: area.minY + size.height * scale)
                    cg.scaleBy(x: scale, y: -scale)
                    scan.draw(with: .cropBox, to: cg)
                    cg.restoreGState()
                }
            }
        }
    }
}
