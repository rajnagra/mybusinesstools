import SwiftUI
import UniformTypeIdentifiers

/// Meeting notes: type them, record a meeting, or bring in a recording.
struct NotesView: View {
    @Binding var path: [UUID]

    @Environment(NoteBook.self) private var book
    @Environment(MeetingRecorder.self) private var recorder
    @State private var query = ""
    @State private var showImporter = false
    @State private var confirming: UUID?
    @State private var deleting: MeetingNote?

    private var results: [MeetingNote] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? book.notes : book.notes.filter { $0.matches(q) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.isEmpty {
                    Section {
                        Button { confirming = UUID() } label: { Label("Record Meeting", systemImage: "mic.fill").fontWeight(.semibold) }
                            .disabled(recorder.isActive)
                        Button { open(MeetingNote()) } label: { Label("New Note", systemImage: "square.and.pencil") }
                    }
                }
                if book.notes.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No notes yet").font(.headline)
                            Text("Type notes, record a meeting, or tap + to import a recording from Voice Memos or Files.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    Section {
                        ForEach(results) { note in
                            NavigationLink(value: note.id) { NoteRow(note: note) }
                                .swipeActions {
                                    if recorder.noteID != note.id { Button("Delete", role: .destructive) { deleting = note } }
                                }
                        }
                    } footer: {
                        if results.isEmpty { Text("Nothing matches \"\(query)\".") }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search notes and transcripts")
            .navigationTitle("Notes")
            .settingsButton()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { open(MeetingNote()) } label: { Label("New Note", systemImage: "square.and.pencil") }
                        Button { confirming = UUID() } label: { Label("Record Meeting", systemImage: "mic") }.disabled(recorder.isActive)
                        Button { showImporter = true } label: { Label("Import Recording", systemImage: "waveform") }
                    } label: {
                        Label("Add Note", systemImage: "plus")
                    }
                }
            }
            .navigationDestination(for: UUID.self) { NoteDetailView(id: $0) }
        }
        .recordingConsent($confirming) { id in
            var note = MeetingNote()
            note.id = id
            note.title = "Meeting, \(Date.now.formatted(.dateTime.month(.abbreviated).day()))"
            book.add(note)
            Task {
                if await recorder.start(id, in: book) { path = [id] } else if let note = book.note(id) { book.delete(note) }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result else { return }
            Task { if let note = await book.importRecording(url) { path = [note.id] } }
        }
        .confirmationDialog("Delete \(deleting?.displayTitle ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let note = deleting { book.delete(note) }
                deleting = nil
            }
        } message: {
            Text(deleting?.recording == nil ? "The note is removed from this iPhone." : "The note and its recording are removed from this iPhone.")
        }
        .alert("Notes", isPresented: Binding(get: { book.lastError != nil }, set: { if !$0 { book.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(book.lastError ?? "")
        }
    }

    private func open(_ note: MeetingNote) {
        book.add(note)
        path = [note.id]
    }
}

private struct NoteRow: View {
    let note: MeetingNote
    @Environment(MeetingRecorder.self) private var recorder

    private var preview: String {
        [note.summary, note.text, note.transcript].compactMap { $0 }.first { !$0.isEmpty }?.replacingOccurrences(of: "\n", with: " ") ?? ""
    }

    private var openActions: Int { note.actions.filter { !$0.isDone && !$0.text.isEmpty }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.displayTitle).font(.headline).lineLimit(1)
            if !preview.isEmpty { Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            HStack(spacing: 10) {
                Text(note.date.formatted(.dateTime.month(.abbreviated).day().year()))
                if recorder.noteID == note.id {
                    Label("Recording", systemImage: "record.circle").foregroundStyle(.red)
                } else if let recording = note.recording {
                    Label(recording.duration.clock, systemImage: "waveform")
                }
                if openActions > 0 { Label("\(openActions) to do", systemImage: "checklist") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
        }
    }
}

extension View {
    /// Asks the user to confirm that everyone agreed, every time, before anything is recorded.
    func recordingConsent(_ note: Binding<UUID?>, start: @escaping (UUID) -> Void) -> some View {
        alert("Has everyone agreed to be recorded?", isPresented: Binding(get: { note.wrappedValue != nil }, set: { if !$0 { note.wrappedValue = nil } }), presenting: note.wrappedValue) { id in
            Button("Everyone Agreed") { start(id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Tell everyone before you start. In many places, recording a conversation without everyone's permission is against the law.")
        }
    }
}

/// Stays on screen in every tab while a meeting is being recorded.
struct RecordingBar: View {
    let open: () -> Void
    @Environment(MeetingRecorder.self) private var recorder

    var body: some View {
        if recorder.isActive {
            Button(action: open) {
                HStack(spacing: 8) {
                    Image(systemName: recorder.isPaused ? "pause.circle.fill" : "record.circle.fill")
                    Text(recorder.isPaused ? "Recording Paused" : "Recording Meeting").fontWeight(.semibold)
                    Spacer()
                    Text(recorder.elapsed.clock).monospacedDigit()
                }
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(recorder.isPaused ? Color.gray : Color.red)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the note")
        }
    }
}
