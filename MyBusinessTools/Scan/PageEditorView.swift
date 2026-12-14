import PDFKit
import SwiftUI

/// Reorder, rotate and delete pages.
struct PageEditorView: View {
    let doc: ScanDoc

    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var pages: [EditablePage] = []

    struct EditablePage: Identifiable {
        let id = UUID()
        let page: PDFPage
        let thumbnail: UIImage
        let originalRotation: Int
        var rotation: Int
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($pages) { $item in
                        HStack(spacing: 14) {
                            Image(uiImage: item.thumbnail)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 60, height: 76)
                                .rotationEffect(.degrees(Double(item.rotation - item.originalRotation)))
                                .animation(.snappy, value: item.rotation)
                            Text("Page \((pages.firstIndex { $0.id == item.id } ?? 0) + 1)")
                            Spacer()
                            Button {
                                item.rotation = (item.rotation + 90) % 360
                            } label: {
                                Image(systemName: "rotate.right").font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Rotate page")
                        }
                    }
                    .onMove { pages.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { offsets in
                        guard pages.count > offsets.count else { return }
                        pages.remove(atOffsets: offsets)
                    }
                } footer: {
                    Text("Drag to reorder, tap the arrow to rotate, or swipe to delete. A document keeps at least one page.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(pages.isEmpty)
                }
            }
            .task { load() }
        }
    }

    private func load() {
        guard pages.isEmpty, let document = library.pdf(doc) else { return }
        pages = (0..<document.pageCount).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            return EditablePage(page: page, thumbnail: page.thumbnail(of: CGSize(width: 180, height: 228), for: .cropBox),
                                originalRotation: page.rotation, rotation: page.rotation)
        }
    }

    private func save() {
        let output = PDFDocument()
        for (index, item) in pages.enumerated() {
            guard let copy = item.page.copy() as? PDFPage else { continue }
            copy.rotation = item.rotation
            output.insert(copy, at: index)
        }
        if let data = output.dataRepresentation() { library.replace(doc, with: data) }
        dismiss()
    }
}
