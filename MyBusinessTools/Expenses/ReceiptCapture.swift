import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum ReceiptSource { case camera, photos, files }

extension View {
    /// Scans, picks or imports a receipt, saves it in Scans as a PDF, then hands it over.
    func receiptCapture(_ source: Binding<ReceiptSource?>, name: @escaping () -> String, onAdd: @escaping (ScanDoc) -> Void) -> some View {
        modifier(ReceiptCapture(source: source, name: name, onAdd: onAdd))
    }
}

private struct ReceiptCapture: ViewModifier {
    @Binding var source: ReceiptSource?
    let name: () -> String
    let onAdd: (ScanDoc) -> Void

    @Environment(ScanLibrary.self) private var library
    @Environment(Store.self) private var store
    @AppStorage("scanQuality") private var qualityRaw = ScanQuality.standard.rawValue
    @State private var scanned: [CGImage] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var isWorking = false
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .disabled(isWorking)
            .overlay {
                if isWorking {
                    ProgressView("Saving receipt…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            // The PDF is made once the camera has closed, so what comes next can be shown.
            .fullScreenCover(isPresented: showing(.camera), onDismiss: { save(scanned) }) {
                DocumentCamera { images in
                    scanned = images.compactMap(\.uprightCGImage)
                    source = nil
                } onCancel: {
                    source = nil
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: showing(.photos), selection: $photos, maxSelectionCount: 10, matching: .images)
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                photos = []
                load(items)
            }
            .fileImporter(isPresented: showing(.files), allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                add(try? Data(contentsOf: url))
            }
            .alert("Receipt", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
    }

    private func showing(_ which: ReceiptSource) -> Binding<Bool> {
        Binding(get: { source == which }, set: { if !$0 && source == which { source = nil } })
    }

    private func load(_ items: [PhotosPickerItem]) {
        isWorking = true
        Task {
            var images: [CGImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data)?.uprightCGImage {
                    images.append(image)
                }
            }
            isWorking = false
            if images.count < items.count { message = "\(images.isEmpty ? "The photo" : "Some photos") couldn't be read." }
            save(images)
        }
    }

    private func save(_ images: [CGImage]) {
        scanned = []
        guard !images.isEmpty else { return }
        isWorking = true
        Task {
            let quality = store.isPro ? ScanQuality(rawValue: qualityRaw) ?? .standard : .standard
            let data = await PDFBuilder.makePDF(from: images, quality: quality, searchable: store.isPro)
            isWorking = false
            add(data)
        }
    }

    private func add(_ data: Data?) {
        if let data, let doc = library.add(data, name: name()) {
            onAdd(doc)
        } else {
            message = library.lastError ?? "That file couldn't be opened."
            library.lastError = nil
        }
    }
}

/// The ways to add a receipt, for menus.
struct ReceiptSourceButtons: View {
    @Binding var source: ReceiptSource?

    var body: some View {
        if DocumentCamera.isAvailable {
            Button { source = .camera } label: { Label("Scan Receipt", systemImage: "doc.viewfinder") }
        }
        Button { source = .photos } label: { Label("Choose Receipt Photo", systemImage: "photo.on.rectangle") }
        Button { source = .files } label: { Label("Import Receipt PDF", systemImage: "folder") }
    }
}
