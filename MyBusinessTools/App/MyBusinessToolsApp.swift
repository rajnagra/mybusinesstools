import SwiftUI

@main
struct MyBusinessToolsApp: App {
    @State private var store = Store()
    @State private var library = ScanLibrary()
    @State private var taxes = TaxBook()
    @State private var notes = NoteBook()
    @State private var recorder = MeetingRecorder()
    @State private var assistant = MeetingAssistant()
    @State private var lock = AppLock()
    @State private var cover = LockCover()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(library)
                .environment(taxes)
                .environment(notes)
                .environment(recorder)
                .environment(assistant)
                .environment(lock)
                .onChange(of: phase, initial: true) { _, phase in
                    switch phase {
                    case .active:
                        Task { await store.refresh() }
                        lock.unlockIfNeeded()
                    case .background:
                        lock.lockIfEnabled()
                        notes.saveAll()
                    default:
                        break
                    }
                }
                .onChange(of: lock.isLocked || (lock.isEnabled && phase != .active), initial: true) { _, isCovered in
                    cover.show(isCovered, lock: lock, recorder: recorder)
                }
        }
    }
}

struct RootView: View {
    @Environment(NoteBook.self) private var notes
    @Environment(MeetingRecorder.self) private var recorder
    @Environment(MeetingAssistant.self) private var assistant
    @Environment(\.openURL) private var openURL
    @State private var tab = RootView.initialTab
    @State private var notePath: [UUID] = []

    var body: some View {
        VStack(spacing: 0) {
            RecordingBar {
                tab = 4
                if let id = recorder.noteID { notePath = [id] }
            }
            tabs
        }
        // A recording shared from Voice Memos or Files.
        .onOpenURL { url in
            guard url.isFileURL else { return }
            Task {
                let note = await notes.importRecording(url)
                // iOS leaves a copy in the app's inbox.
                if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
                tab = 4
                if let note { notePath = [note.id] }
            }
        }
        .alert("Microphone is off", isPresented: Binding(get: { recorder.needsPermission }, set: { recorder.needsPermission = $0 })) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To record meetings, allow the microphone for My Business Tools in Settings.")
        }
        .alert("Recording", isPresented: Binding(get: { recorder.message != nil }, set: { if !$0 { recorder.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recorder.message ?? "")
        }
        .alert("Meeting Notes", isPresented: Binding(get: { assistant.message != nil }, set: { if !$0 { assistant.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(assistant.message ?? "")
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            ScansView()
                .tabItem { Label("Scans", systemImage: "doc.viewfinder") }
                .tag(0)
            ExpensesView()
                .tabItem { Label("Expenses", systemImage: "creditcard") }
                .tag(1)
            MileageView()
                .tabItem { Label("Mileage", systemImage: "car") }
                .tag(2)
            TaxesView()
                .tabItem { Label("Taxes", systemImage: "dollarsign.circle") }
                .tag(3)
            NotesView(path: $notePath)
                .tabItem { Label("Notes", systemImage: "note.text") }
                .tag(4)
        }
    }

    private static var initialTab: Int {
        #if DEBUG
        // Testing aid: `-tab N` opens a tab directly.
        return UserDefaults.standard.integer(forKey: "tab")
        #else
        return 0
        #endif
    }
}
