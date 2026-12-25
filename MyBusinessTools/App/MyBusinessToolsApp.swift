import SwiftUI

@main
struct MyBusinessToolsApp: App {
    @State private var store = Store()
    @State private var library = ScanLibrary()
    @State private var taxes = TaxBook()
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .overlay { LockOverlay(phase: phase) }
                .environment(store)
                .environment(library)
                .environment(taxes)
                .environment(lock)
                .onChange(of: phase, initial: true) { _, phase in
                    switch phase {
                    case .active:
                        Task { await store.refresh() }
                        lock.unlockIfNeeded()
                    case .background:
                        lock.lockIfEnabled()
                    default:
                        break
                    }
                }
        }
    }
}

struct RootView: View {
    @State private var tab = RootView.initialTab

    var body: some View {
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
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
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
