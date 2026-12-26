import Observation
import UIKit

/// Runs transcripts and summaries for the whole app, so one keeps going if the user leaves the note.
@MainActor
@Observable
final class MeetingAssistant {
    private(set) var noteID: UUID?
    private(set) var stage = ""
    private(set) var isSummarizing = false
    /// 0 to 1, or nil when there's no telling.
    private(set) var progress: Double?
    var message: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    func isWorking(on id: UUID) -> Bool { noteID == id }

    /// Writes a transcript, then a summary if this iPhone can make one.
    func transcribe(_ id: UUID, in book: NoteBook) {
        guard #available(iOS 26, *), let recording = book.note(id)?.recording else { return }
        run(id) { [self] in
            let text = try await MeetingEngine.transcribe(book.url(recording)) { value in
                Task { @MainActor in self.show(id, value == nil ? "Downloading speech model…" : "Writing transcript…", value) }
            }
            guard !text.isEmpty else { throw MeetingEngine.Problem("No speech was found in this recording.") }
            book.update(id) { $0.transcript = text }
            book.save(id)
            if MeetingEngine.summaryProblem == nil { try await makeSummary(id, in: book) }
        }
    }

    func summarize(_ id: UUID, in book: NoteBook) {
        guard #available(iOS 26, *) else { return }
        run(id) { [self] in try await makeSummary(id, in: book) }
    }

    func cancel() { task?.cancel() }

    @available(iOS 26, *)
    private func makeSummary(_ id: UUID, in book: NoteBook) async throws {
        guard let source = book.note(id)?.summarySource, !source.isEmpty else { return }
        isSummarizing = true
        show(id, "Summarizing…", nil)
        let result = try await MeetingEngine.summarize(source) { value in
            Task { @MainActor in self.show(id, "Summarizing…", value) }
        }
        var sections = [result.overview]
        if !result.decisions.isEmpty { sections.append("Decisions\n" + result.decisions.map { "• \($0)" }.joined(separator: "\n")) }
        if !result.questions.isEmpty { sections.append("Open Questions\n" + result.questions.map { "• \($0)" }.joined(separator: "\n")) }
        book.update(id) { note in
            note.summary = sections.joined(separator: "\n\n")
            // Keep what the user added or finished.
            note.actions.removeAll { $0.isSuggested && !$0.isDone }
            let known = Set(note.actions.map { $0.text.lowercased() })
            note.actions += result.actions.filter { !known.contains($0.lowercased()) }.map { .init(text: $0, isSuggested: true) }
        }
        book.save(id)
        if result.skipped > 0 { message = "Part of this meeting couldn't be summarized. Check the transcript for anything missing." }
    }

    private func run(_ id: UUID, _ work: @escaping @MainActor () async throws -> Void) {
        guard noteID == nil else {
            message = "Another note is still being worked on. Try again when it's done."
            return
        }
        noteID = id
        isSummarizing = false
        stage = "Getting ready…"
        progress = nil
        // Leaving the screen on, since iOS pauses this work when the phone locks.
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            do { try await work() } catch {
                if !Task.isCancelled { message = (error as? MeetingEngine.Problem)?.errorDescription ?? "That didn't work. Keep the app open and try again." }
            }
            noteID = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func show(_ id: UUID, _ stage: String, _ progress: Double?) {
        guard noteID == id else { return }
        self.stage = stage
        self.progress = progress
    }
}
