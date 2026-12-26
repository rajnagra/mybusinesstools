import UIKit

extension MeetingNote {
    private var heading: String {
        date.formatted(date: .long, time: .shortened) + (attendees.isEmpty ? "" : "\nAttendees: \(attendees)")
    }

    private func sections(transcript includesTranscript: Bool) -> [(title: String, text: String)] {
        let list = actions.filter { !$0.text.isEmpty }.map { "\($0.isDone ? "☑" : "☐") \($0.text)" }.joined(separator: "\n")
        return [("Summary", summary ?? ""), ("Action Items", list), ("Notes", text), ("Transcript", includesTranscript ? transcript ?? "" : "")]
            .filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var plainText: String {
        ([displayTitle + "\n" + heading] + sections(transcript: summary == nil).map { "\($0.title.uppercased())\n\($0.text)" }).joined(separator: "\n\n")
    }

    /// A US Letter PDF in the folder for shared copies.
    @MainActor
    func pdfFile(transcript: Bool) throws -> URL {
        let body = NSMutableAttributedString()
        func add(_ text: String, _ size: CGFloat, bold: Bool = false, color: UIColor = .black, before: CGFloat = 0, after: CGFloat = 0) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            style.paragraphSpacingBefore = before
            style.paragraphSpacing = after
            body.append(NSAttributedString(string: text + "\n", attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: color, .paragraphStyle: style,
            ]))
        }
        add(displayTitle, 20, bold: true, after: 4)
        add(heading, 11, color: .darkGray)
        for section in sections(transcript: transcript) {
            add(section.title, 13, bold: true, before: 16, after: 4)
            for line in section.text.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let isLabel = section.title == "Summary" && ["Decisions", "Open Questions"].contains(line)
                add(line, 11, bold: isLabel, before: isLabel ? 6 : 0, after: 4)
            }
        }

        let page = CGRect(x: 0, y: 0, width: 612, height: 792), area = page.insetBy(dx: 54, dy: 54)
        let storage = NSTextStorage(attributedString: body), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: displayTitle, kCGPDFContextCreator as String: "My Business Tools"]
        let data = UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { context in
            var drawn = 0, number = 0
            while drawn < layout.numberOfGlyphs {
                let container = NSTextContainer(size: area.size)
                container.lineFragmentPadding = 0
                layout.addTextContainer(container)
                let glyphs = layout.glyphRange(for: container)
                guard glyphs.length > 0 else { break }
                context.beginPage()
                number += 1
                layout.drawGlyphs(forGlyphRange: glyphs, at: area.origin)
                let footer = NSAttributedString(string: "Page \(number)", attributes: [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.gray])
                footer.draw(at: CGPoint(x: area.maxX - footer.size().width, y: page.maxY - 34))
                drawn = NSMaxRange(glyphs)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(ScanLibrary.fileName(displayTitle))
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}
