import SwiftUI

/// One note: details, recording, summary, action items, typed notes and transcript.
struct NoteDetailView: View {
    let id: UUID

    @Environment(NoteBook.self) private var book
    @Environment(MeetingRecorder.self) private var recorder
    @Environment(MeetingAssistant.self) private var assistant
    @Environment(Store.self) private var store
    @State private var player = RecordingPlayer()
    @State private var confirming: UUID?
    @State private var showPaywall = false
    @State private var deletingRecording = false
    @State private var shared: SharedFile?
    @State private var emailed: SharedFile?
    @FocusState private var focusedAction: UUID?

    private var isRecording: Bool { recorder.noteID == id }

    var body: some View {
        if let note = book.note(id) {
            form(note)
        } else {
            ContentUnavailableView("Note Deleted", systemImage: "note.text")
        }
    }

    private func form(_ note: MeetingNote) -> some View {
        Form {
            Section {
                TextField("Title", text: field(\.title)).font(.headline)
                DatePicker("Date", selection: field(\.date))
                TextField("Attendees", text: field(\.attendees), axis: .vertical)
            }
            recordingSection(note)
            if note.summary != nil || canOfferSummary(note) { summarySection(note) }
            actionsSection(note)
            Section("Notes") {
                TextField("Type notes here", text: field(\.text), axis: .vertical).lineLimit(5...)
            }
            if note.transcript != nil {
                Section("Transcript") {
                    NavigationLink { TranscriptView(id: id) } label: {
                        Text(note.transcript ?? "").lineLimit(4).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(note.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { shareMenu(note) } }
        .recordingConsent($confirming) { id in Task { _ = await recorder.start(id, in: book) } }
        .confirmationDialog("Delete this recording?", isPresented: $deletingRecording, titleVisibility: .visible) {
            Button("Delete Recording", role: .destructive) {
                player.pause()
                player = RecordingPlayer()
                book.deleteRecording(id)
            }
        } message: {
            Text("Your notes, transcript and summary stay.")
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
        .sheet(item: $emailed) { file in
            MailComposer(subject: note.displayTitle, message: "Notes from \(note.date.formatted(date: .long, time: .omitted)) are attached.", files: [file.url]) { emailed = nil }
                .ignoresSafeArea()
        }
        .onDisappear {
            player.pause()
            book.saveAll()
            // Leaving a note without typing anything shouldn't leave an empty one behind.
            if let note = book.note(id), note.isBlank, !isRecording { book.delete(note) }
        }
    }

    private func field<T>(_ path: WritableKeyPath<MeetingNote, T>) -> Binding<T> {
        let fallback = MeetingNote()[keyPath: path]
        return Binding(get: { book.note(id)?[keyPath: path] ?? fallback }, set: { value in book.update(id) { $0[keyPath: path] = value } })
    }

    // MARK: - Recording

    @ViewBuilder
    private func recordingSection(_ note: MeetingNote) -> some View {
        Section {
            if isRecording {
                RecordingStatus()
                Button { recorder.isPaused ? recorder.resume() : recorder.pause() } label: {
                    Label(recorder.isPaused ? "Resume" : "Pause", systemImage: recorder.isPaused ? "record.circle" : "pause.fill")
                }
                Button(role: .destructive) { recorder.stop() } label: { Label("Stop Recording", systemImage: "stop.fill") }
            } else if let recording = note.recording {
                HStack(spacing: 12) {
                    Button { player.toggle(book.url(recording)) } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.title)
                    }
                    .buttonStyle(.borderless)
                    .disabled(recorder.isActive)
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                    Slider(value: Binding(get: { min(player.time, recording.duration) }, set: { player.seek($0) }), in: 0...max(recording.duration, 1))
                        .accessibilityLabel("Position")
                    Text((player.time > 0 ? player.time : recording.duration).clock).monospacedDigit().font(.subheadline)
                }
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                if assistant.isWorking(on: id) {
                    if !assistant.isSummarizing { working }
                } else if MeetingEngine.canTranscribe {
                    proButton(note.transcript == nil ? "Create Transcript" : "Redo Transcript", "text.quote") { assistant.transcribe(id, in: book) }
                }
                Button("Delete Recording", role: .destructive) { deletingRecording = true }.disabled(assistant.isWorking(on: id))
            } else {
                Button { confirming = id } label: { Label("Record Meeting", systemImage: "mic.fill") }.disabled(recorder.isActive)
            }
        } header: {
            Text("Recording")
        } footer: {
            recordingFooter(note)
        }
    }

    @ViewBuilder
    private func recordingFooter(_ note: MeetingNote) -> some View {
        if isRecording {
            Text("Keeps recording if you lock the phone or use another app. You can type notes below.")
        } else if let recording = note.recording {
            VStack(alignment: .leading, spacing: 4) {
                if let consent = recording.consentAt {
                    Text("You confirmed that everyone agreed to be recorded on \(consent.formatted(date: .abbreviated, time: .shortened)).")
                } else {
                    Text("Imported recording.")
                }
                if !MeetingEngine.canTranscribe { Text("Transcripts need iOS 26 or later on a supported iPhone.") }
            }
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(assistant.stage)
                Spacer()
                Button("Stop") { assistant.cancel() }.buttonStyle(.borderless)
            }
            if let progress = assistant.progress { ProgressView(value: progress) } else { ProgressView().progressViewStyle(.linear) }
            Text("Keep the app open until this finishes.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: - Summary and actions

    private func canOfferSummary(_ note: MeetingNote) -> Bool { !isRecording && note.summarySource.count > 200 }

    private func summarySection(_ note: MeetingNote) -> some View {
        Section {
            if note.summary != nil {
                TextField("Summary", text: Binding(get: { note.summary ?? "" }, set: { value in book.update(id) { $0.summary = value.isEmpty ? nil : value } }), axis: .vertical)
            }
            if assistant.isWorking(on: id) {
                if assistant.isSummarizing || note.recording == nil { working }
            } else if canOfferSummary(note), MeetingEngine.summaryProblem == nil {
                proButton(note.summary == nil ? "Summarize" : "Summarize Again", "sparkles") { assistant.summarize(id, in: book) }
            }
        } header: {
            Text("Summary")
        } footer: {
            if note.summary != nil {
                Text("Made on this iPhone. Summaries can miss things or get them wrong, so check it before you share it.")
            } else if let problem = MeetingEngine.summaryProblem {
                Text(problem)
            }
        }
    }

    private func actionsSection(_ note: MeetingNote) -> some View {
        Section("Action Items") {
            ForEach(note.actions) { action in
                HStack(alignment: .firstTextBaseline) {
                    Button { change(action.id) { $0.isDone.toggle() } } label: {
                        Image(systemName: action.isDone ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(action.isDone ? "Done" : "Not done")
                    TextField("What needs doing", text: Binding(
                        get: { book.note(id)?.actions.first { $0.id == action.id }?.text ?? "" },
                        set: { value in change(action.id) { if $0.text != value { $0.text = value; $0.isSuggested = false } } }
                    ), axis: .vertical)
                    .focused($focusedAction, equals: action.id)
                    .foregroundStyle(action.isDone ? .secondary : .primary)
                }
            }
            .onDelete { offsets in book.update(id) { $0.actions.remove(atOffsets: offsets) } }
            Button {
                let action = MeetingNote.Action(text: "")
                book.update(id) { $0.actions.append(action) }
                focusedAction = action.id
            } label: {
                Label("Add Action Item", systemImage: "plus")
            }
        }
    }

    private func change(_ action: UUID, _ edit: (inout MeetingNote.Action) -> Void) {
        book.update(id) { note in
            if let i = note.actions.firstIndex(where: { $0.id == action }) { edit(&note.actions[i]) }
        }
    }

    private func proButton(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button { if store.isPro { action() } else { showPaywall = true } } label: {
            HStack {
                Label(title, systemImage: symbol)
                if !store.isPro {
                    Spacer()
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Sharing

    private func shareMenu(_ note: MeetingNote) -> some View {
        Menu {
            ShareLink(item: note.plainText) { Label("Share as Text", systemImage: "text.alignleft") }
            Section(store.isPro ? "PDF" : "PDF (Pro)") {
                Button { pdf(note, transcript: false) { shared = $0 } } label: { Label("Export PDF", systemImage: "doc.richtext") }
                if note.transcript != nil {
                    Button { pdf(note, transcript: true) { shared = $0 } } label: { Label("Export PDF with Transcript", systemImage: "doc.append") }
                }
                Button {
                    // Without the Mail app set up, the share sheet offers other email apps.
                    pdf(note, transcript: false) { if MailComposer.isAvailable { emailed = $0 } else { shared = $0 } }
                } label: { Label("Email PDF", systemImage: "envelope") }
            }
            if let recording = note.recording, !isRecording {
                ShareLink(item: book.url(recording)) { Label("Share Recording", systemImage: "waveform") }
            }
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }

    private func pdf(_ note: MeetingNote, transcript: Bool, then use: (SharedFile) -> Void) {
        guard store.isPro else { showPaywall = true; return }
        if let url = try? note.pdfFile(transcript: transcript) { use(SharedFile(url: url)) } else { book.lastError = "The PDF couldn't be created." }
    }
}

/// Changes several times a second, so it's separate from the rest of the note.
private struct RecordingStatus: View {
    @Environment(MeetingRecorder.self) private var recorder

    var body: some View {
        HStack {
            Label(recorder.isPaused ? "Paused" : "Recording", systemImage: recorder.isPaused ? "pause.circle" : "record.circle")
                .foregroundStyle(recorder.isPaused ? Color.secondary : .red)
            ProgressView(value: recorder.level).tint(.red).accessibilityHidden(true)
            Text(recorder.elapsed.clock).monospacedDigit()
        }
    }
}

/// The whole transcript, which can be corrected.
private struct TranscriptView: View {
    let id: UUID
    @Environment(NoteBook.self) private var book

    var body: some View {
        TextEditor(text: Binding(get: { book.note(id)?.transcript ?? "" }, set: { value in book.update(id) { $0.transcript = value.isEmpty ? nil : value } }))
            .padding(.horizontal, 12)
            .navigationTitle("Transcript")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: book.note(id)?.transcript ?? "")
                }
            }
            .onDisappear { book.saveAll() }
    }
}
