import Foundation

/// Writes a small Excel workbook (.xlsx): sheets of text, dates, numbers and formulas.
/// An .xlsx file is a zip of XML parts, so this needs no outside library.
struct Workbook {
    /// Cell looks, in the order `styles.xml` lists them.
    enum Style: Int {
        case plain, title, header, date, text, miles, rate, money, totalText, totalMiles, totalMoney
    }

    enum Cell {
        case text(String, Style = .plain)
        case number(Double, Style)
        /// A formula with its value worked out, so previews that don't calculate still show it.
        case formula(String, value: Double, Style)
        case date(Date)
        case empty
    }

    struct Sheet {
        var name: String
        var columnWidths: [Double]
        var rows: [[Cell]]
        /// 1-based row holding the column titles; it stays put while scrolling and repeats when printed.
        var headerRow: Int?
    }

    var sheets: [Sheet]

    func data() -> Data {
        var zip = ZipWriter()
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rels = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let package = "http://schemas.openxmlformats.org/package/2006"
        let kind = "application/vnd.openxmlformats-officedocument.spreadsheetml"
        let numbered = Array(Swift.zip(1..., sheets))
        let parts = numbered.map { "<Override PartName=\"/xl/worksheets/sheet\($0.0).xml\" ContentType=\"\(kind).worksheet+xml\"/>" }.joined()
        let list = numbered.map { "<sheet name=\"\(Self.escape($0.1.name))\" sheetId=\"\($0.0)\" r:id=\"rId\($0.0)\"/>" }.joined()
        let titles = numbered.compactMap { n, sheet in
            sheet.headerRow.map { "<definedName name=\"_xlnm.Print_Titles\" localSheetId=\"\(n - 1)\">'\(Self.escape(sheet.name))'!$\($0):$\($0)</definedName>" }
        }.joined()
        let links = numbered.map { "<Relationship Id=\"rId\($0.0)\" Type=\"\(rels)/worksheet\" Target=\"worksheets/sheet\($0.0).xml\"/>" }.joined()
        zip.add("[Content_Types].xml", head + "<Types xmlns=\"\(package)/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(kind).sheet.main+xml\"/>\(parts)<Override PartName=\"/xl/styles.xml\" ContentType=\"\(kind).styles+xml\"/></Types>")
        zip.add("_rels/.rels", head + "<Relationships xmlns=\"\(package)/relationships\"><Relationship Id=\"rId1\" Type=\"\(rels)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        zip.add("xl/workbook.xml", head + "<workbook xmlns=\"\(main)\" xmlns:r=\"\(rels)\"><sheets>\(list)</sheets>\(titles.isEmpty ? "" : "<definedNames>\(titles)</definedNames>")</workbook>")
        zip.add("xl/_rels/workbook.xml.rels", head + "<Relationships xmlns=\"\(package)/relationships\">\(links)<Relationship Id=\"rId\(sheets.count + 1)\" Type=\"\(rels)/styles\" Target=\"styles.xml\"/></Relationships>")
        zip.add("xl/styles.xml", head + Self.styles(main))
        for (n, sheet) in numbered { zip.add("xl/worksheets/sheet\(n).xml", head + Self.xml(sheet, main)) }
        return zip.finish()
    }

    private static func xml(_ sheet: Sheet, _ main: String) -> String {
        var x = "<worksheet xmlns=\"\(main)\"><sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr>"
        x += "<sheetViews><sheetView workbookViewId=\"0\">"
        if let row = sheet.headerRow { x += "<pane ySplit=\"\(row)\" topLeftCell=\"A\(row + 1)\" activePane=\"bottomLeft\" state=\"frozen\"/>" }
        x += "</sheetView></sheetViews><cols>"
        for (i, w) in sheet.columnWidths.enumerated() { x += "<col min=\"\(i + 1)\" max=\"\(i + 1)\" width=\"\(w)\" customWidth=\"1\"/>" }
        x += "</cols><sheetData>"
        for (r, row) in sheet.rows.enumerated() {
            x += "<row r=\"\(r + 1)\">"
            for (c, cell) in row.enumerated() {
                let ref = "\(Self.column(c))\(r + 1)"
                switch cell {
                case .text(let s, let style):
                    x += "<c r=\"\(ref)\" s=\"\(style.rawValue)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(Self.escape(s))</t></is></c>"
                case .number(let v, let style): x += "<c r=\"\(ref)\" s=\"\(style.rawValue)\"><v>\(v)</v></c>"
                case .formula(let f, let v, let style): x += "<c r=\"\(ref)\" s=\"\(style.rawValue)\"><f>\(Self.escape(f))</f><v>\(v)</v></c>"
                case .date(let d): x += "<c r=\"\(ref)\" s=\"\(Style.date.rawValue)\"><v>\(Self.serial(d))</v></c>"
                case .empty: break
                }
            }
            x += "</row>"
        }
        return x + "</sheetData><pageMargins left=\"0.5\" right=\"0.5\" top=\"0.5\" bottom=\"0.5\" header=\"0.3\" footer=\"0.3\"/><pageSetup orientation=\"landscape\" fitToWidth=\"1\" fitToHeight=\"0\"/></worksheet>"
    }

    static func column(_ index: Int) -> String { String(UnicodeScalar(UInt8(65 + index))) }

    /// Excel counts days from Dec 30, 1899.
    private static func serial(_ date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        let day = cal.dateComponents([.year, .month, .day], from: date)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let zero = cal.date(from: DateComponents(year: 1899, month: 12, day: 30))!
        return cal.dateComponents([.day], from: zero, to: cal.date(from: day)!).day!
    }

    private static func escape(_ s: String) -> String {
        // XML doesn't allow most control characters at all.
        let allowed = s.unicodeScalars.filter { ($0.value >= 32 || $0 == "\n" || $0 == "\t") && $0.value != 0xFFFE && $0.value != 0xFFFF }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func styles(_ main: String) -> String {
        func xf(_ format: Int, font: Int = 0, fill: Int = 0, border: Int = 0, wrap: Bool = false) -> String {
            "<xf numFmtId=\"\(format)\" fontId=\"\(font)\" fillId=\"\(fill)\" borderId=\"\(border)\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment vertical=\"top\"\(wrap ? " wrapText=\"1\"" : "")/></xf>"
        }
        let formats = [
            xf(0), xf(0, font: 2), xf(0, font: 1, fill: 2, border: 1), xf(164), xf(0, wrap: true),
            xf(165), xf(166), xf(167), xf(0, font: 1, border: 2), xf(165, font: 1, border: 2), xf(167, font: 1, border: 2),
        ]
        let edge = { (side: String) in "<border><left/><right/><top\(side == "top" ? " style=\"thin\"><color auto=\"1\"/></top>" : "/>")<bottom\(side == "bottom" ? " style=\"thin\"><color auto=\"1\"/></bottom>" : "/>")<diagonal/></border>" }
        let font = { (size: Int, bold: Bool) in "<font>\(bold ? "<b/>" : "")<sz val=\"\(size)\"/><name val=\"Calibri\"/></font>" }
        return "<styleSheet xmlns=\"\(main)\"><numFmts count=\"4\"><numFmt numFmtId=\"164\" formatCode=\"mmm\\ d\\,\\ yyyy\"/><numFmt numFmtId=\"165\" formatCode=\"#,##0.0#\"/><numFmt numFmtId=\"166\" formatCode=\"&quot;$&quot;0.00#\"/><numFmt numFmtId=\"167\" formatCode=\"&quot;$&quot;#,##0.00\"/></numFmts>"
            + "<fonts count=\"3\">\(font(11, false))\(font(11, true))\(font(16, true))</fonts>"
            + "<fills count=\"3\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFDCE8FB\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>"
            + "<borders count=\"3\">\(edge(""))\(edge("bottom"))\(edge("top"))</borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"\(formats.count)\">\(formats.joined())</cellXfs></styleSheet>"
    }
}

/// An uncompressed zip archive.
private struct ZipWriter {
    private var body = Data()
    private var directory = Data()
    private var count: UInt16 = 0

    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    mutating func add(_ name: String, _ text: String) {
        let content = Data(text.utf8), path = Data(name.utf8)
        let crc = ~content.reduce(UInt32.max) { Self.table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
        let offset = UInt32(body.count)
        // Version, flags, method (stored), time, date (Jan 1, 1980), checksum and sizes.
        var shared = Data()
        for v in [20, 0, 0, 0, 0x21] as [UInt16] { shared.append(v) }
        for v in [crc, UInt32(content.count), UInt32(content.count)] { shared.append(v) }
        shared.append(UInt16(path.count))
        shared.append(UInt16(0))

        body.append(UInt32(0x0403_4B50))
        body.append(shared)
        body.append(path)
        body.append(content)

        directory.append(UInt32(0x0201_4B50))
        directory.append(UInt16(20))
        directory.append(shared)
        for v in [0, 0, 0] as [UInt16] { directory.append(v) }
        directory.append(UInt32(0))
        directory.append(offset)
        directory.append(path)
        count += 1
    }

    func finish() -> Data {
        var out = body + directory
        out.append(UInt32(0x0605_4B50))
        for v in [0, 0, count, count] as [UInt16] { out.append(v) }
        out.append(UInt32(directory.count))
        out.append(UInt32(body.count))
        out.append(UInt16(0))
        return out
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
