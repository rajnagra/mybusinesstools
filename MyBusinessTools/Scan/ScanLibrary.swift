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
        let samples: [(String, [String], TimeInterval)] = [
            ("INVOICE #1042", ["Northwind Supply Co.", "Bill to: Harbor Design LLC", "Office chairs (4)   $1,196.00",
                              "Standing desk (2)   $1,380.00", "Total due   $2,576.00", "Due by January 15"], -3600),
            ("Lease Agreement", ["This lease is made between", "Maple Street Properties and Harbor Design LLC",
                                 "for Suite 210, 48 Maple Street.", "Term: 24 months", "Monthly rent: $3,250"], -86_400 * 2),
            ("Expense Receipt", ["Blue Bottle Cafe", "Client meeting", "2 Lattes   $11.50", "Pastries   $8.25",
                                 "Total   $19.75", "Paid by card ending 4821"], -86_400 * 5),
            ("Meeting Notes", ["Q1 planning", "Launch dates confirmed", "Budget review on Friday",
                               "Action items: send proposal, book venue"], -86_400 * 9),
        ]
        for (title, lines, age) in samples {
            let image = Self.demoPage(title: title, lines: lines)
            let data = await PDFBuilder.makePDF(from: [image], quality: .standard, searchable: true)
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
                (line as NSString).draw(at: CGPoint(x: 110, y: 300 + CGFloat(i) * 70),
                                        withAttributes: [.font: body, .foregroundColor: UIColor.darkGray])
            }
        }.cgImage!
    }
    #endif
}
