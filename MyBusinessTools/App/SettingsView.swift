import SwiftUI

/// Occasional tools, purchase status, scan settings, the app lock, and how privacy and security work.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(AppLock.self) private var lock
    @AppStorage("scanQuality") private var qualityRaw = ScanQuality.standard.rawValue
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false

    var body: some View {
        NavigationStack {
            List {
                Section("Tools") {
                    NavigationLink { ContactExportView() } label: { Label("Export Contacts", systemImage: "person.crop.rectangle.stack") }
                }

                Section("My Business Tools Pro") {
                    HStack {
                        Text("Status")
                        Spacer()
                        Text(status).foregroundStyle(.secondary)
                    }
                    if store.access != .pro {
                        Button(store.canStartTrial ? "Start 7-Day Free Trial" : "Buy My Business Tools Pro") { showPaywall = true }
                    }
                    Button("Restore Purchases") { Task { await store.restore() } }
                }

                Section {
                    if store.isPro {
                        Picker("File Size", selection: $qualityRaw) {
                            ForEach(ScanQuality.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                    } else {
                        Button { showPaywall = true } label: {
                            HStack {
                                Text("File Size").foregroundStyle(.primary)
                                Spacer()
                                Text("Standard").foregroundStyle(.secondary)
                                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Scanning")
                } footer: {
                    Text(store.isPro
                         ? "\(ScanQuality(rawValue: qualityRaw)?.detail ?? "") New scans get a hidden text layer so they can be searched."
                         : "Pro adds file size choices and makes scans searchable.")
                }

                Section {
                    Toggle("Require \(lock.methodName)", isOn: Binding(get: { lock.isEnabled }, set: { lock.setEnabled($0) }))
                } header: {
                    Text("Security")
                } footer: {
                    Text("Locks My Business Tools whenever you leave it and hides what's on screen in the app switcher. A meeting you're recording keeps recording.")
                }

                Section("Privacy") {
                    info("iphone", "Scans are stored only on this iPhone, encrypted by iOS whenever it's locked. They aren't uploaded anywhere.")
                    info("dollarsign.circle", "Income, expenses, mileage and tax estimates are stored only on this iPhone, encrypted whenever it's locked, and worked out on the iPhone.")
                    info("text.viewfinder", "Reading text from scans happens on the iPhone, not on a server.")
                    info("mic", "Meeting notes, recordings and transcripts are stored only on this iPhone. Transcripts and summaries are made on the iPhone, not on a server. The microphone is used only while you're recording a meeting.")
                    info("map", "Trips are stored only on this iPhone. Your location is used only while you're tagging or choosing a place, never in the background. Addresses, maps and driving distances come from Apple Maps, which is sent the places you look up.")
                    info("person.crop.circle", "Your contacts are read only when you open Export Contacts, and never changed. They aren't uploaded anywhere. The file goes only where you send it.")
                    info("chart.bar.xaxis", "No ads, no tracking and no analytics.")
                }

                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(version).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .alert("Purchase", isPresented: Binding(get: { store.errorMessage != nil && !showPaywall }, set: { if !$0 { store.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
            .alert("App Lock", isPresented: Binding(get: { lock.errorMessage != nil }, set: { if !$0 { lock.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(lock.errorMessage ?? "")
            }
        }
    }

    private func info(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
    }

    private var status: String {
        switch store.access {
        case .loading: "Checking…"
        case .free: "Free"
        case .trial: "Trial · \(store.trialDaysLeft ?? 0) day\(store.trialDaysLeft == 1 ? "" : "s") left"
        case .trialEnded: "Trial ended"
        case .pro: "Pro ✓"
        }
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
}

extension View {
    /// Adds the gear that opens Settings.
    func settingsButton() -> some View { modifier(SettingsButton()) }
}

private struct SettingsButton: ViewModifier {
    @State private var isOpen = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { isOpen = true } label: { Label("Settings", systemImage: "gearshape") }
                }
            }
            .sheet(isPresented: $isOpen) { SettingsView() }
    }
}
