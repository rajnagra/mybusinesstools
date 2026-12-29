import PDFKit
import SwiftUI

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// One document: view it, share it, and (with Pro) search, lock, edit, combine or make it searchable.
struct ScanDetailView: View {
    let id: UUID

    @Environment(ScanLibrary.self) private var library
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("scanQuality") private var qualityRaw = ScanQuality.standard.rawValue

    @State private var document: PDFDocument?
    @State private var shared: SharedFile?
    @State private var renaming = false
    @State private var newName = ""
    @State private var askPassword = false
    @State private var editPages = false
    @State private var combining = false
    @State private var confirmDelete = false
    @State private var working: String?
    @State private var message: String?
    @State private var paywall = false
    @State private var isFinding = false

    private var doc: ScanDoc? { library.doc(id) }

    var body: some View {
        Group {
            if let doc, let document {
                PDFKitView(document: document, canFind: store.isPro && doc.isSearchable, isFinding: $isFinding)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .safeAreaInset(edge: .bottom) { infoBar(doc) }
            } else if doc == nil {
                ContentUnavailableView("Document Deleted", systemImage: "doc")
            } else {
                ProgressView()
            }
        }
        .navigationTitle(doc?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let doc {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { share(doc) } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share")
                    menu(doc)
                }
            }
        }
        .task(id: doc?.modified) {
            if let doc { document = library.pdf(doc) }
        }
        .overlay {
            if let working {
                ProgressView(working)
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .sheet(item: $shared) { file in
            ShareSheet(items: [file.url]).ignoresSafeArea()
        }
        .sheet(isPresented: $askPassword) {
            if let doc { PasswordShareView(doc: doc) { shared = SharedFile(url: $0) } }
        }
        .sheet(isPresented: $editPages) {
            if let doc { PageEditorView(doc: doc) }
        }
        .sheet(isPresented: $combining) {
            if let doc { CombinePicker(doc: doc) { combine(doc, with: $0) } }
        }
        .sheet(isPresented: $paywall) { PaywallView() }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let doc { library.rename(doc, to: newName) } }
        }
        .confirmationDialog("Delete this document?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let doc { library.delete(doc) }
                dismiss()
            }
        } message: {
            Text("The PDF is removed from this iPhone. Copies you've shared aren't affected.")
        }
        .alert("My Business Tools", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func infoBar(_ doc: ScanDoc) -> some View {
        HStack(spacing: 8) {
            Text(doc.summary)
            if doc.isSearchable {
                Label("Searchable", systemImage: "text.magnifyingglass")
            }
            Spacer()
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func menu(_ doc: ScanDoc) -> some View {
        Menu {
            Button {
                newName = doc.name
                renaming = true
            } label: { Label("Rename", systemImage: "pencil") }
            Section("Pro") {
                if doc.isSearchable {
                    Button { pro { isFinding = true } } label: { Label("Find in Document", systemImage: "doc.text.magnifyingglass") }
                }
                Button { pro { askPassword = true } } label: { Label("Share with Password", systemImage: "lock.doc") }
                Button { pro { editPages = true } } label: { Label("Edit Pages", systemImage: "rectangle.stack") }
                Button { pro { combining = true } } label: { Label("Add Pages from Another Scan", systemImage: "doc.on.doc") }
                    .disabled(library.docs.count < 2)
                if doc.isSearchable {
                    Button { pro { copyText(doc) } } label: { Label("Copy All Text", systemImage: "doc.on.clipboard") }
                } else {
                    Button { pro { makeSearchable(doc) } } label: { Label("Make Searchable", systemImage: "text.magnifyingglass") }
                }
            }
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
    }

    // MARK: - Actions

    private func pro(_ action: () -> Void) {
        if store.isPro { action() } else { paywall = true }
    }

    private func share(_ doc: ScanDoc) {
        if let url = library.shareCopy(doc) { shared = SharedFile(url: url) }
    }

    private func copyText(_ doc: ScanDoc) {
        UIPasteboard.general.string = doc.text
        message = "The document's text is copied."
    }

    private func makeSearchable(_ doc: ScanDoc) {
        guard let document = library.pdf(doc) else { return }
        working = "Reading text…"
        let quality = ScanQuality(rawValue: qualityRaw) ?? .standard
        Task {
            let data = await PDFBuilder.makeSearchable(document, quality: quality)
            working = nil
            if let data { library.replace(doc, with: data) }
            if library.doc(doc.id)?.isSearchable != true {
                message = "No text was found on these pages."
            }
        }
    }

    private func combine(_ doc: ScanDoc, with other: ScanDoc) {
        guard let base = library.pdf(doc), let extra = library.pdf(other) else { return }
        for index in 0..<extra.pageCount {
            if let page = extra.page(at: index)?.copy() as? PDFPage { base.insert(page, at: base.pageCount) }
        }
        if let data = base.dataRepresentation() {
            library.replace(doc, with: data)
            message = "Added \(extra.pageCount) page\(extra.pageCount == 1 ? "" : "s") from \"\(other.name)\". The other scan is unchanged."
        }
    }
}

/// Choose a password and share a locked copy.
private struct PasswordShareView: View {
    let doc: ScanDoc
    let onShare: (URL) -> Void

    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirm = ""

    private var problem: String? {
        if password.count < 6 { return "Use at least 6 characters." }
        if password != confirm { return "The passwords don't match." }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password", text: $password)
                    SecureField("Confirm password", text: $confirm)
                } footer: {
                    Text(problem ?? "The copy you share is encrypted. Anyone opening it needs this password, so send the password separately, for example by phone or text, not in the same email.")
                }
                Section {
                    Text("Your copy in My Business Tools stays unlocked. The password isn't saved anywhere.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Share with Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Share") {
                        guard let url = library.shareCopy(doc, password: password) else { return }
                        dismiss()
                        // Let this sheet close before the share sheet opens.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onShare(url) }
                    }
                    .disabled(problem != nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Pick another document whose pages get added to the end of this one.
private struct CombinePicker: View {
    let doc: ScanDoc
    let onPick: (ScanDoc) -> Void

    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(library.docs.filter { $0.id != doc.id }) { other in
                        Button {
                            dismiss()
                            onPick(other)
                        } label: {
                            ScanRow(doc: other)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Its pages are added to the end of \"\(doc.name)\". You can reorder them with Edit Pages.")
                }
            }
            .navigationTitle("Add Pages From")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}
