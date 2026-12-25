import CoreText
import PDFKit
import UIKit
import Vision

/// How much detail scans keep. Smaller files are easier to email.
enum ScanQuality: String, CaseIterable, Identifiable {
    case small, standard, high

    var id: Self { self }

    var title: String {
        switch self {
        case .small: "Small File"
        case .standard: "Standard"
        case .high: "High Detail"
        }
    }

    var detail: String {
        switch self {
        case .small: "About 150 KB a page. Best for email."
        case .standard: "About 350 KB a page."
        case .high: "About 800 KB a page. Best for fine print."
        }
    }

    /// Longest side of each page image, in pixels.
    var maxPixels: CGFloat {
        switch self {
        case .small: 1400
        case .standard: 2000
        case .high: 3000
        }
    }

    var jpegQuality: CGFloat {
        switch self {
        case .small: 0.45
        case .standard: 0.65
        case .high: 0.82
        }
    }
}

/// Turns page images into a PDF, optionally with an invisible text layer so the PDF can be
/// searched and its text selected (the same idea as "OCR'd" PDFs from desktop scanners).
enum PDFBuilder {
    /// US Letter width in points; each page keeps its image's shape.
    static let pageWidth: CGFloat = 612

    static func makePDF(from images: [CGImage], quality: ScanQuality, searchable: Bool) async -> Data {
        await Task.detached(priority: .userInitiated) {
            let pages = images.map { image -> (CGImage, [RecognizedLine]) in
                let scaled = downscale(image, maxPixels: quality.maxPixels)
                return (scaled, searchable ? recognize(scaled) : [])
            }
            let data = NSMutableData()
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: nil,
                                          [kCGPDFContextCreator: "My Business Tools"] as CFDictionary) else { return Data() }
            for (image, lines) in pages {
                let height = pageWidth * CGFloat(image.height) / CGFloat(max(image.width, 1))
                var bounds = CGRect(x: 0, y: 0, width: pageWidth, height: height)
                let boxData = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
                context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                // A JPEG-backed image stays JPEG-compressed inside the PDF.
                context.draw(jpegImage(image, quality: quality.jpegQuality) ?? image, in: bounds)
                drawInvisibleText(lines, in: bounds, context: context)
                context.endPDFPage()
            }
            context.closePDF()
            return data as Data
        }.value
    }

    /// Re-renders an existing PDF's pages as images and rebuilds it with searchable text.
    static func makeSearchable(_ document: PDFDocument, quality: ScanQuality) async -> Data? {
        var images: [CGImage] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let box = page.bounds(for: .mediaBox)
            let scale = quality.maxPixels / max(box.width, box.height)
            let size = CGSize(width: box.width * scale, height: box.height * scale)
            if let image = page.thumbnail(of: size, for: .mediaBox).cgImage { images.append(image) }
        }
        guard !images.isEmpty else { return nil }
        return await makePDF(from: images, quality: quality, searchable: true)
    }

    // MARK: - Internals

    struct RecognizedLine {
        let text: String
        /// Vision's normalized box (0–1, origin bottom-left).
        let box: CGRect
    }

    private static func recognize(_ image: CGImage) -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
            return RecognizedLine(text: text, box: observation.boundingBox)
        }
    }

    /// Draws each line as invisible text stretched over where it appears on the page.
    private static func drawInvisibleText(_ lines: [RecognizedLine], in bounds: CGRect, context: CGContext) {
        for line in lines {
            let rect = CGRect(x: line.box.minX * bounds.width, y: line.box.minY * bounds.height,
                              width: line.box.width * bounds.width, height: line.box.height * bounds.height)
            guard rect.width > 1, rect.height > 1 else { continue }
            let font = CTFontCreateWithName("Helvetica" as CFString, rect.height * 0.85, nil)
            let text = NSAttributedString(string: line.text, attributes: [.font: font])
            let ctLine = CTLineCreateWithAttributedString(text)
            let width = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
            guard width > 0 else { continue }
            context.saveGState()
            context.setTextDrawingMode(.invisible)
            // PDF space has y going up, like Core Text; sit the baseline just above the box's bottom.
            context.translateBy(x: rect.minX, y: rect.minY + rect.height * 0.15)
            context.scaleBy(x: rect.width / CGFloat(width), y: 1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }
    }

    private static func jpegImage(_ image: CGImage, quality: CGFloat) -> CGImage? {
        guard let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: quality),
              let provider = CGDataProvider(data: jpeg as CFData) else { return nil }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func downscale(_ image: CGImage, maxPixels: CGFloat) -> CGImage {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > maxPixels else { return image }
        let scale = maxPixels / longest
        let size = CGSize(width: (CGFloat(image.width) * scale).rounded(), height: (CGFloat(image.height) * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.cgImage ?? image
    }
}

extension UIImage {
    /// A CGImage with the photo's rotation applied, so scans from the camera aren't sideways.
    var uprightCGImage: CGImage? {
        if imageOrientation == .up, let cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }
}
