import Foundation
import Observation
import PDFKit
import UIKit

struct ScanDoc: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    let created: Date
    var modified: Date
    var pageCount: Int
    var byteCount: Int
    /// The PDF's text, for searching. Empty when the PDF has no text layer.
    var text: String

    var isSearchable: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Scanned documents, kept only on this iPhone in the app's private folder. Files use iOS Data
/// Protection's strongest class, so they're encrypted whenever the phone is locked.
@MainActor
@Observable
final class ScanLibrary {
    private(set) var docs: [ScanDoc] = []
    var lastError: String?

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let shareFolder: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = support.appendingPathComponent("Scans", isDirectory: true)
        shareFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        // Copies made for sharing are temporary; clear any left from last time.
        try? FileManager.default.removeItem(at: shareFolder)
        load()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoScans") { Task { await addDemoScans() } }
        #endif
    }

    func doc(_ id: UUID) -> ScanDoc? { docs.first { $0.id == id } }

    func fileURL(_ doc: ScanDoc) -> URL { folder.appendingPathComponent("\(doc.id.uuidString).pdf") }

    func pdf(_ doc: ScanDoc) -> PDFDocument? { PDFDocument(url: fileURL(doc)) }

    func data(_ doc: ScanDoc) -> Data? { try? Data(contentsOf: fileURL(doc)) }

    @discardableResult
    func add(_ data: Data, name: String? = nil, date: Date = Date()) -> ScanDoc? {
        guard let document = PDFDocument(data: data) else {
            lastError = "That file isn't a PDF this app can open."
            return nil
        }
        let text = Self.text(of: document)
        let doc = ScanDoc(id: UUID(), name: name ?? Self.suggestedName(text: text, date: date), created: date,
                          modified: date, pageCount: document.pageCount, byteCount: data.count, text: text)
        guard write(data, to: fileURL(doc)) else { return nil }
        docs.insert(doc, at: 0)
        saveIndex()
        return doc
    }

    func replace(_ doc: ScanDoc, with data: Data) {
        guard let document = PDFDocument(data: data), let i = docs.firstIndex(where: { $0.id == doc.id }),
              write(data, to: fileURL(doc)) else { return }
        docs[i].pageCount = document.pageCount
        docs[i].byteCount = data.count
        docs[i].text = Self.text(of: document)
        docs[i].modified = Date()
        saveIndex()
    }

    func rename(_ doc: ScanDoc, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = docs.firstIndex(where: { $0.id == doc.id }) else { return }
        docs[i].name = String(trimmed.prefix(120))
        docs[i].modified = Date()
        saveIndex()
    }

    func delete(_ doc: ScanDoc) {
        try? FileManager.default.removeItem(at: fileURL(doc))
        docs.removeAll { $0.id == doc.id }
        saveIndex()
    }

    /// A temporary copy named after the document, optionally locked with a password, for sharing.
    func shareCopy(_ doc: ScanDoc, password: String? = nil) -> URL? {
        try? FileManager.default.createDirectory(at: shareFolder, withIntermediateDirectories: true)
        let url = shareFolder.appendingPathComponent(Self.fileName(doc.name))
        try? FileManager.default.removeItem(at: url)
        if let password, !password.isEmpty {
            guard let document = pdf(doc) else { return nil }
            // PDFKit encrypts the file with AES; both passwords are the same so it can't
            // be opened, printed or edited without it.
            let options: [PDFDocumentWriteOption: Any] = [.userPasswordOption: password, .ownerPasswordOption: password]
            return document.write(to: url, withOptions: options) ? url : nil
        }
        do {
            try FileManager.default.copyItem(at: fileURL(doc), to: url)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Naming

    static func suggestedName(text: String, date: Date) -> String {
        // The first line that looks like a title, e.g. "INVOICE #1042" or "Lease Agreement".
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.filter(\.isLetter).count >= 4 && $0.count <= 60 }
        if let line { return line }
        return "Scan " + date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
    }

    static func fileName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let clean = name.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return (clean.isEmpty ? "Document" : clean) + ".pdf"
    }

    // MARK: - Storage

    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? JSONDecoder().decode([ScanDoc].self, from: data) else { return }
        docs = saved.filter { FileManager.default.fileExists(atPath: fileURL($0).path) }
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(docs) else { return }
        write(data, to: indexURL)
    }

    @discardableResult
    private func write(_ data: Data, to url: URL) -> Bool {
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            lastError = "Couldn't save: \(error.localizedDescription)"
            return false
        }
    }

    private static func text(of document: PDFDocument) -> String {
        String((document.string ?? "").prefix(50_000))
    }

    #if DEBUG
    /// Testing aid: `-demoScans YES` adds sample documents (simulators have no document camera).
    private func addDemoScans() async {
        guard docs.isEmpty else { return }
        // Everything here is made up. "\t" puts what follows at the right edge.
        let samples: [(String, [[String]], TimeInterval)] = [
            ("Invoice 1042", [["Cedar & Pine Supply", "Bill to: Harbor Design LLC", "", "Office chairs (4)\t$1,196.00",
                               "Standing desks (2)\t$1,380.00", "Desk lamps (3)\t$147.00", "Delivery\t$85.00", "",
                               "Total due\t$2,808.00", "", "Due by January 15"]], -3600),
            ("Lease Agreement", [
                ["Maple Street Properties (Landlord)", "Harbor Design LLC (Tenant)", "", "1. Premises",
                 "Suite 210, 48 Maple Street", "", "2. Term", "24 months, starting February 1", "", "3. Rent", "$3,250 per month, due on the 1st"],
                ["4. Security Deposit", "One month's rent, returned within 30 days", "", "5. Utilities", "Water and trash are included.",
                 "Tenant pays electricity and internet.", "", "6. Parking", "Two reserved spaces"],
                ["7. Repairs", "Landlord maintains the roof and heating.", "", "8. Renewal", "Either party gives 60 days' notice.", "",
                 "Signed", "", "Landlord  ______________________", "", "Tenant  ________________________"],
            ], -86_400 * 2),
            ("Client Lunch Receipt", [["Corner Table Kitchen", "Lunch with Fern & Co", "", "Soup and salad (2)\t$31.00", "Grilled sandwich\t$14.50",
                                       "Iced tea (3)\t$10.50", "Tax\t$4.76", "Tip\t$11.00", "", "Total\t$71.76"]], -86_400 * 5),
            ("Signed Proposal", [["Website redesign for Lopez Bakery", "", "Design and build\t$5,200.00", "Photography\t$800.00", "Training\t$500.00", "",
                                  "Total\t$6,500.00", "", "Approved by M. Lopez"], ["Timeline", "", "Week 1\tKickoff and sitemap", "Weeks 2-3\tDesign",
                                  "Weeks 4-6\tBuild", "Week 7\tLaunch"]], -86_400 * 9),
            ("Insurance Certificate", [["Certificate of Liability Insurance", "", "Insured\tHarbor Design LLC", "Each occurrence\t$1,000,000",
                                        "General aggregate\t$2,000,000", "Expires\tNovember 30, 2027"]], -86_400 * 14),
        ]
        for (title, pages, age) in samples {
            let images = pages.enumerated().map { Self.demoPage(title: $0.offset == 0 ? title : "\(title), page \($0.offset + 1)", lines: $0.element) }
            let data = await PDFBuilder.makePDF(from: images, quality: .standard, searchable: true)
            add(data, name: title, date: Date().addingTimeInterval(age))
        }
        docs.sort { $0.created > $1.created }
        saveIndex()
    }

    private static func demoPage(title: String, lines: [String]) -> CGImage {
        let size = CGSize(width: 1275, height: 1650)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor(white: 0.98, alpha: 1).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            let titleFont = UIFont.systemFont(ofSize: 64, weight: .bold)
            (title as NSString).draw(at: CGPoint(x: 110, y: 140), withAttributes: [.font: titleFont, .foregroundColor: UIColor.black])
            UIColor(white: 0.75, alpha: 1).setFill()
            UIRectFill(CGRect(x: 110, y: 240, width: 1055, height: 4))
            let body = UIFont.systemFont(ofSize: 38)
            for (i, line) in lines.enumerated() {
                let parts = line.components(separatedBy: "\t")
                let attributes: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: UIColor.darkGray]
                let y = 300 + CGFloat(i) * 80
                (parts[0] as NSString).draw(at: CGPoint(x: 110, y: y), withAttributes: attributes)
                if parts.count > 1 {
                    let width = (parts[1] as NSString).size(withAttributes: attributes).width
                    (parts[1] as NSString).draw(at: CGPoint(x: 1165 - width, y: y), withAttributes: attributes)
                }
            }
        }.cgImage!
    }
    #endif
}
