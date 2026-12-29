import PDFKit
import SwiftUI
import VisionKit

/// Apple's document camera: finds the page edges, straightens it and handles several pages.
struct DocumentCamera: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    static var isAvailable: Bool { VNDocumentCameraViewController.isSupported }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentCamera
        init(_ parent: DocumentCamera) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onFinish((0..<scan.pageCount).map(scan.imageOfPage(at:)))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onCancel()
        }
    }
}

/// Shows a PDF with zooming, page scrolling and, when allowed, the system find bar.
struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    var canFind = false
    /// Set to true to open the find bar; goes back to false once it's open.
    @Binding var isFinding: Bool

    func makeUIView(context: Context) -> PDFView {
        let view = RoomyPDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = true
        view.backgroundColor = .secondarySystemBackground
        view.document = document
        view.isFindInteractionEnabled = canFind
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
        if view.isFindInteractionEnabled != canFind { view.isFindInteractionEnabled = canFind }
        guard isFinding else { return }
        // Wait for the menu that asked for it to close, or the find bar can't take the keyboard.
        DispatchQueue.main.async {
            isFinding = false
            view.findInteraction.presentFindNavigator(showingReplace: false)
        }
    }
}

/// PDFView puts a search match right at the top edge, where it's cut off. This leaves room above it.
private final class RoomyPDFView: PDFView {
    // The find bar scrolls to each match with this.
    override func go(to rect: CGRect, on page: PDFPage) {
        guard !bounds.insetBy(dx: 0, dy: 40).contains(convert(rect, from: page)) else { return }
        let room = bounds.height / 4 / scaleFactor
        go(to: PDFDestination(page: page, at: CGPoint(x: kPDFDestinationUnspecifiedValue, y: rect.maxY + room)))
    }
}

/// The system share sheet (Mail, Messages, AirDrop, Save to Files, Print…).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A small picture of a PDF's first page.
struct PDFThumbnail: View {
    let url: URL
    var version = Date.distantPast
    var size = CGSize(width: 54, height: 70)
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.fill.tertiary)
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: "\(url.path)|\(version.timeIntervalSince1970)") {
            let target = CGSize(width: size.width * 3, height: size.height * 3)
            image = await Task.detached { PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: target, for: .cropBox) }.value
        }
    }
}
