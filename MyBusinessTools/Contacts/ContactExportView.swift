import Contacts
import ContactsUI
import SwiftUI

/// Chooses which contacts and which details to export, then shares them as one file.
struct ContactExportView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    @State private var access = CNContactStore.authorizationStatus(for: .contacts)
    @State private var contacts: [CNContact]?
    /// How many contacts have something in each field.
    @State private var counts: [ContactField: Int] = [:]
    @State private var leftOut: Set<String> = []
    @State private var skipped: Set<ContactField> = []
    @State private var format = ContactFormat.csv
    @State private var isWorking = false
    @State private var showPaywall = false
    @State private var showAccessPicker = false
    @State private var shared: SharedFile?
    @State private var message: String?

    private var canRead: Bool {
        if #available(iOS 18, *), access == .limited { return true }
        return access == .authorized
    }

    private var isLimited: Bool {
        if #available(iOS 18, *) { return access == .limited }
        return false
    }

    /// Fields that at least one contact uses and this kind of file can hold.
    private var fields: [ContactField] {
        ContactField.allCases.filter { counts[$0, default: 0] > 0 && !(format == .csv && $0 == .photo) }
    }

    private var chosen: [ContactField] { fields.filter { !skipped.contains($0) } }

    var body: some View {
        Group {
            if !canRead {
                permission
            } else if let contacts {
                if contacts.isEmpty && !isLimited {
                    ContentUnavailableView("No Contacts", systemImage: "person.crop.circle", description: Text("There are no contacts on this iPhone to export."))
                } else {
                    form(contacts)
                }
            } else {
                ProgressView("Reading contacts…")
            }
        }
        .navigationTitle("Export Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: canRead) { if canRead { await load() } }
        .onChange(of: phase) { _, phase in
            // Access may have been changed in Settings.
            if phase == .active { access = CNContactStore.authorizationStatus(for: .contacts) }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
        .modifier(AccessPicker(isPresented: $showAccessPicker) { Task { await load() } })
        .alert("Export Contacts", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - Pieces

    private var permission: some View {
        ContentUnavailableView {
            Label("Export Your Contacts", systemImage: "person.crop.rectangle.stack")
        } description: {
            Text(access == .notDetermined
                 ? "Save your contacts as a spreadsheet or as contact cards for another phone or address book. They're read on this iPhone and only go where you send the file."
                 : access == .restricted
                 ? "Access to contacts is restricted on this iPhone, for example by Screen Time or the organization that manages it."
                 : "To export contacts, allow My Business Tools to use Contacts in Settings.")
        } actions: {
            if access == .notDetermined {
                Button("Continue") { Task { await ask() } }.buttonStyle(.borderedProminent)
            } else if access == .denied {
                Button("Open Settings") { openSettings() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func form(_ contacts: [CNContact]) -> some View {
        let count = contacts.count - leftOut.count
        return Form {
            Section {
                Picker("File Type", selection: $format) { ForEach(ContactFormat.allCases) { Text($0.title).tag($0) } }
            } footer: {
                Text(format == .csv
                     ? "Opens in Excel, Numbers and Google Sheets, with one row for each contact."
                     : "One .vcf file that iPhone, Android, Outlook and Google Contacts can import.")
            }
            Section {
                NavigationLink { ContactPicker(contacts: contacts, leftOut: $leftOut) } label: {
                    LabeledContent("Contacts", value: leftOut.isEmpty ? "All \(contacts.count.formatted())" : "\(count.formatted()) of \(contacts.count.formatted())")
                }
                if isLimited { Button("Share More Contacts with This App") { showAccessPicker = true } }
            } footer: {
                if isLimited { Text("You've given My Business Tools only some of your contacts, so only those can be exported.") }
            }
            Section {
                ForEach(fields) { field in
                    Toggle(isOn: Binding(get: { !skipped.contains(field) }, set: { if $0 { skipped.remove(field) } else { skipped.insert(field) } })) {
                        HStack {
                            Text(field.title)
                            Spacer()
                            Text("\(counts[field, default: 0])").foregroundStyle(.secondary).monospacedDigit()
                                .accessibilityLabel(counts[field] == 1 ? "in 1 contact" : "in \(counts[field, default: 0]) contacts")
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Fields")
                    Spacer()
                    Button(chosen.count == fields.count ? "Deselect All" : "Select All") {
                        if chosen.count == fields.count { skipped.formUnion(fields) } else { skipped.subtract(fields) }
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
            } footer: {
                Text("Fields that none of your contacts use aren't listed. The number is how many contacts have something in that field."
                     + (format == .csv && counts[.photo, default: 0] > 0 ? " Photos can only go in contact cards." : "")
                     + " Notes can't be included, because iOS doesn't share them with apps.")
            }
        }
        .disabled(isWorking)
        .safeAreaInset(edge: .bottom) {
            Button { store.isPro ? export(contacts) : (showPaywall = true) } label: {
                HStack {
                    if isWorking { ProgressView() } else { Image(systemName: store.isPro ? "square.and.arrow.up" : "lock.fill") }
                    Text("Export \(count) Contact\(count == 1 ? "" : "s")")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isWorking || count == 0 || chosen.isEmpty)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    // MARK: - Actions

    private func ask() async {
        _ = try? await CNContactStore().requestAccess(for: .contacts)
        access = CNContactStore.authorizationStatus(for: .contacts)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private func load() async {
        let read = await Task.detached(priority: .userInitiated) { () -> ([CNContact], [ContactField: Int])? in
            guard let all = try? ContactExport.readAll() else { return nil }
            var counts: [ContactField: Int] = [:]
            for field in ContactField.allCases { counts[field] = all.filter(field.isFilled).count }
            return (all, counts)
        }.value
        if let read {
            (contacts, counts) = read
            leftOut.formIntersection(read.0.map(\.identifier))
        } else {
            contacts = contacts ?? []
            message = "Your contacts couldn't be read. Try again."
        }
    }

    private func export(_ contacts: [CNContact]) {
        let export = ContactExport(contacts: contacts.filter { !leftOut.contains($0.identifier) }, fields: Set(chosen))
        let format = format
        isWorking = true
        Task {
            let url = await Task.detached(priority: .userInitiated) { try? export.file(format) }.value
            isWorking = false
            if let url { shared = SharedFile(url: url) } else { message = "The file couldn't be created. Check that the iPhone has free space, then try again." }
        }
    }
}

/// Everyone who can be exported, with a check mark for those who will be.
private struct ContactPicker: View {
    let contacts: [CNContact]
    @Binding var leftOut: Set<String>
    @State private var query = ""

    private var results: [CNContact] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? contacts : contacts.filter {
            ContactExport.displayName($0).localizedCaseInsensitiveContains(q) || $0.organizationName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let results = results
        let ids = results.map(\.identifier)
        let allChosen = leftOut.isDisjoint(with: ids)
        List(results, id: \.identifier) { contact in
            let isChosen = !leftOut.contains(contact.identifier)
            let name = ContactExport.displayName(contact)
            Button {
                if isChosen { leftOut.insert(contact.identifier) } else { leftOut.remove(contact.identifier) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).foregroundStyle(.primary)
                        if !contact.organizationName.isEmpty, contact.organizationName != name {
                            Text(contact.organizationName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").foregroundStyle(isChosen ? Color.accentColor : .secondary)
                }
            }
            .tint(.primary)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
        .overlay { if results.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, prompt: "Search contacts")
        .navigationTitle("Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Applies to the people listed, so a search can narrow it to one company.
            ToolbarItem(placement: .topBarTrailing) {
                Button(allChosen ? "Deselect All" : "Select All") {
                    if allChosen { leftOut.formUnion(ids) } else { leftOut.subtract(ids) }
                }
                .disabled(results.isEmpty)
            }
        }
    }
}

/// Lets someone who shared only some contacts share more, on versions of iOS that have the choice.
private struct AccessPicker: ViewModifier {
    @Binding var isPresented: Bool
    let onFinish: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.contactAccessPicker(isPresented: $isPresented) { _ in onFinish() }
        } else {
            content
        }
    }
}
