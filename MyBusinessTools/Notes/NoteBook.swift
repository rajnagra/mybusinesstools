import AVFoundation
import Foundation
import Observation

struct MeetingNote: Codable, Identifiable, Hashable {
    struct Action: Codable, Identifiable, Hashable {
        var id = UUID()
        var text: String
        var isDone = false
        /// Came from a summary, so summarizing again can replace it.
        var isSuggested = false
    }

    struct Recording: Codable, Hashable {
        /// Name in the notes folder.
        var file: String
        var duration: TimeInterval
        /// When the user confirmed that everyone agreed to be recorded. Nil for imported recordings.
        var consentAt: Date?
    }

    var id = UUID()
    var title = ""
    var date = Date()
    var attendees = ""
    var text = ""
    var actions: [Action] = []
    var recording: Recording?
    var transcript: String?
    var summary: String?

    var displayTitle: String { title.isEmpty ? "Untitled Note" : title }

    /// Nothing was entered, so it isn't worth keeping.
    var isBlank: Bool {
        title.isEmpty && attendees.isEmpty && text.isEmpty && recording == nil && transcript == nil && summary == nil
            && actions.allSatisfy(\.text.isEmpty)
    }

    func matches(_ query: String) -> Bool {
        ([title, attendees, text, transcript ?? "", summary ?? ""] + actions.map(\.text))
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }

    /// What a summary is made from: the typed notes, then the transcript.
    var summarySource: String {
        [text, transcript ?? ""].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// Meeting notes and recordings, kept only on this iPhone: one small file per note, with its
/// recording beside it. Files are encrypted whenever the phone is locked, but one that's already
/// open can still be written, so a recording carries on with the screen off.
@MainActor
@Observable
final class NoteBook {
    private(set) var notes: [MeetingNote] = []
    var lastError: String?

    @ObservationIgnored let folder: URL
    @ObservationIgnored private var pending: [UUID: Task<Void, Never>] = [:]

    init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        load()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoNotes") { addDemoNotes() }
        #endif
    }

    func note(_ id: UUID) -> MeetingNote? { notes.first { $0.id == id } }

    func add(_ note: MeetingNote) {
        notes.append(note)
        sort()
        save(note.id)
    }

    /// Changes a note, saving once typing pauses.
    func update(_ id: UUID, _ change: (inout MeetingNote) -> Void) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        var note = notes[i]
        change(&note)
        guard note != notes[i] else { return }
        let moved = note.date != notes[i].date
        notes[i] = note
        if moved { sort() }
        pending[id]?.cancel()
        pending[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.save(id) }
        }
    }

    /// Saves any changes still waiting.
    func saveAll() {
        for id in Array(pending.keys) { save(id) }
    }

    func delete(_ note: MeetingNote) {
        pending.removeValue(forKey: note.id)?.cancel()
        if let recording = note.recording { try? FileManager.default.removeItem(at: url(recording)) }
        try? FileManager.default.removeItem(at: url(note.id))
        notes.removeAll { $0.id == note.id }
    }

    func deleteRecording(_ id: UUID) {
        guard let recording = note(id)?.recording else { return }
        try? FileManager.default.removeItem(at: url(recording))
        update(id) { $0.recording = nil }
        save(id)
    }

    func url(_ recording: MeetingNote.Recording) -> URL { folder.appendingPathComponent(recording.file) }

    /// Copies in a recording made elsewhere, such as in Voice Memos, as a new note.
    func importRecording(_ source: URL) async -> MeetingNote? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var note = MeetingNote()
        let kind = source.pathExtension.isEmpty ? "m4a" : source.pathExtension
        let recording = MeetingNote.Recording(file: "\(note.id.uuidString).\(kind)", duration: 0, consentAt: nil)
        let copy = url(recording)
        do {
            // Off the main thread, since recordings can be large.
            let length = try await Task.detached {
                try FileManager.default.copyItem(at: source, to: copy)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: copy.path)
                let file = try AVAudioFile(forReading: copy)
                return Double(file.length) / file.processingFormat.sampleRate
            }.value
            guard length > 0 else { throw CocoaError(.fileReadCorruptFile) }
            note.title = source.deletingPathExtension().lastPathComponent
            note.recording = MeetingNote.Recording(file: recording.file, duration: length, consentAt: nil)
            if let made = try? source.resourceValues(forKeys: [.creationDateKey]).creationDate { note.date = made }
            add(note)
            return note
        } catch {
            try? FileManager.default.removeItem(at: copy)
            lastError = "That recording couldn't be opened."
            return nil
        }
    }

    // MARK: - Storage

    private func sort() { notes.sort { $0.date > $1.date } }

    private func url(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        notes = files.filter { $0.pathExtension == "json" }.compactMap {
            (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(MeetingNote.self, from: $0) }
        }
        sort()
        // The app was closed mid-recording: what was recorded up to then is still there.
        for note in notes {
            guard let recording = note.recording, recording.duration == 0 else { continue }
            let length = (try? AVAudioFile(forReading: url(recording))).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
            if length > 0 { update(note.id) { $0.recording?.duration = length } } else { deleteRecording(note.id) }
        }
    }

    func save(_ id: UUID) {
        pending.removeValue(forKey: id)?.cancel()
        guard let note = note(id) else { return }
        do {
            try JSONEncoder().encode(note).write(to: url(id), options: [.atomic, .completeFileProtectionUnlessOpen])
        } catch {
            lastError = "Couldn't save: \(error.localizedDescription)"
        }
    }

    #if DEBUG
    /// Testing aid: `-demoNotes YES` adds made-up notes.
    private func addDemoNotes() {
        guard notes.isEmpty else { return }
        add(MeetingNote(
            title: "Maple Street kickoff", date: Date().addingTimeInterval(-86_400), attendees: "Dana, Luis",
            text: "Client prefers email over calls.\nPhotos of the old flooring are in Scans.",
            actions: [.init(text: "Order the cabinets by Monday"), .init(text: "Send the client a revised quote by Thursday"),
                      .init(text: "Ask about keeping the old flooring on Tuesday", isDone: true)],
            transcript: """
            Thanks for coming in today. Let's talk about the Maple Street project. The client approved the design last Friday, but they want the kitchen finished by March 15th.

            That works for me. The cabinets cost $8,400 and take 5 weeks, so we need to order them by Monday. I will place the order tomorrow.

            Great. I will send the client a revised quote by Thursday. One open question is whether they want to keep the old flooring. Can you ask them on your visit next week?

            Yes, I'll ask on Tuesday. We also decided to use the same electrician as last time.
            """,
            summary: """
            The client approved the Maple Street design and wants the kitchen finished by March 15. The cabinets cost $8,400 and take five weeks to arrive.

            Decisions
            • Use the same electrician as last time

            Open Questions
            • Does the client want to keep the old flooring?
            """))
        add(MeetingNote(title: "Call with Fern & Co", date: Date().addingTimeInterval(-86_400 * 4), attendees: "Priya",
                        text: "Brochure proofs approved with one change to the back page.\nInvoice when the final print run ships.",
                        actions: [.init(text: "Send the corrected back page")]))
        add(MeetingNote(title: "Site visit, Oakland", date: Date().addingTimeInterval(-86_400 * 9), text: "Permit office needs two copies of the plans."))
    }
    #endif
}
