import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The document library: scan, import, search and open PDFs.
struct ScansView: View {
    @Environment(ScanLibrary.self) private var library
    @Environment(Store.self) private var store
    @AppStorage("scanQuality") private var qualityRaw = ScanQuality.standard.rawValue

    @State private var path: [UUID] = []
    @State private var query = ""
    @State private var showCamera = false
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showImporter = false
    @State private var working = false
    @State private var deleting: ScanDoc?

    private var quality: ScanQuality {
        store.isPro ? ScanQuality(rawValue: qualityRaw) ?? .standard : .standard
    }

    private var results: [ScanDoc] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return library.docs }
        return library.docs.filter {
            $0.name.localizedCaseInsensitiveContains(q) || (store.isPro && $0.text.localizedCaseInsensitiveContains(q))
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.docs.isEmpty { empty } else { list }
            }
            .navigationTitle("Scans")
            .settingsButton()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { addMenu }
            }
            .navigationDestination(for: UUID.self) { ScanDetailView(id: $0) }
            .overlay {
                if working {
                    ProgressView(store.isPro ? "Creating PDF and reading text…" : "Creating PDF…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            DocumentCamera { images in
                showCamera = false
                create(images.compactMap(\.uprightCGImage))
            } onCancel: {
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 30, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            loadPhotos(items)
            photoItems = []
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            importPDFs(result)
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let doc = deleting { library.delete(doc) }
                deleting = nil
            }
        } message: {
            Text("The PDF is removed from this iPhone. Copies you've shared aren't affected.")
        }
        .alert("Scans", isPresented: Binding(
            get: { library.lastError != nil }, set: { if !$0 { library.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.lastError ?? "")
        }
    }

    // MARK: - Pieces

    private var addMenu: some View {
        Menu {
            if DocumentCamera.isAvailable {
                Button { showCamera = true } label: { Label("Scan Document", systemImage: "doc.viewfinder") }
            }
            Button { showPhotos = true } label: { Label("Choose Photos", systemImage: "photo.on.rectangle") }
            Button { showImporter = true } label: { Label("Import PDF", systemImage: "folder") }
        } label: {
            Image(systemName: "plus.circle.fill").font(.title3)
        }
        .accessibilityLabel("Add")
        .disabled(working)
    }

    private var list: some View {
        List {
            Section {
                ForEach(results) { doc in
                    NavigationLink(value: doc.id) { ScanRow(doc: doc) }
                        .swipeActions {
                            Button("Delete", role: .destructive) { deleting = doc }
                        }
                }
            } footer: {
                if !query.isEmpty, !store.isPro {
                    Text("Searching names only. Pro also searches the text inside your documents.")
                } else if results.isEmpty {
                    Text("Nothing matches \"\(query)\".")
                }
            }
        }
        .searchable(text: $query, prompt: store.isPro ? "Search names and text" : "Search names")
    }

    private var empty: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .padding(.top, 40)
                Text("Scan to PDF").font(.title.bold())
                Text("Turn paper into clean PDFs you can save, email or share. Pages are straightened and cropped automatically.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    if DocumentCamera.isAvailable {
                        Button { showCamera = true } label: {
                            Label("Scan Document", systemImage: "doc.viewfinder")
                                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    HStack(spacing: 10) {
                        Button { showPhotos = true } label: {
                            Label("Photos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                        Button { showImporter = true } label: {
                            Label("Import PDF", systemImage: "folder").frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 6)
                Label("Scans stay on this iPhone and are encrypted whenever it's locked.", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            .padding(24)
        }
    }

    // MARK: - Creating

    private func create(_ images: [CGImage]) {
        guard !images.isEmpty else { return }
        working = true
        Task {
            let data = await PDFBuilder.makePDF(from: images, quality: quality, searchable: store.isPro)
            working = false
            if let doc = library.add(data) { path = [doc.id] }
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        working = true
        Task {
            var images: [CGImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data)?.uprightCGImage {
                    images.append(image)
                }
            }
            working = false
            if images.isEmpty {
                library.lastError = "Those photos couldn't be read."
            } else {
                create(images)
            }
        }
    }

    private func importPDFs(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var last: ScanDoc?
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            if let doc = library.add(data, name: url.deletingPathExtension().lastPathComponent) { last = doc }
        }
        if urls.count == 1, let last { path = [last.id] }
    }
}

struct ScanRow: View {
    let doc: ScanDoc
    @Environment(ScanLibrary.self) private var library

    var body: some View {
        HStack(spacing: 12) {
            PDFThumbnail(url: library.fileURL(doc), version: doc.modified)
            VStack(alignment: .leading, spacing: 3) {
                Text(doc.name).font(.headline).lineLimit(2)
                Text(doc.created.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(doc.summary)
                    if doc.isSearchable {
                        Image(systemName: "text.magnifyingglass").accessibilityLabel("Searchable")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

extension ScanDoc {
    var summary: String {
        let pages = "\(pageCount) page\(pageCount == 1 ? "" : "s")"
        return "\(pages) · \(ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file))"
    }
}
