import SwiftUI

/// What My Business Tools Pro includes, shown on the paywall and next to locked actions.
enum ProFeature: CaseIterable, Identifiable {
    case taxes, reports, meetings, contacts, searchable, password, pages, quality

    var id: Self { self }

    var title: String {
        switch self {
        case .taxes: "Quarterly Tax Estimates"
        case .reports: "Expense & Mileage Reports"
        case .meetings: "Meeting Transcripts & Summaries"
        case .contacts: "Contact Export"
        case .searchable: "Searchable Text"
        case .password: "Password-Protected PDFs"
        case .pages: "Edit & Combine Pages"
        case .quality: "File Size Control"
        }
    }

    var detail: String {
        switch self {
        case .taxes: "See how much to set aside and what each quarterly payment should be. Track what you've paid and export a spreadsheet for your accountant."
        case .reports: "Export or email one report with your expenses, receipts and trips, as a PDF or Excel file."
        case .meetings: "Turn recordings into text, get a summary with action items, and send notes as a PDF. Transcripts need iOS 26, and summaries need Apple Intelligence."
        case .contacts: "Save your contacts as a spreadsheet or contact cards. Choose who and which details to include."
        case .searchable: "Every scan gets a hidden text layer, so you can search all your documents at once, find words inside one, and copy text out."
        case .password: "Share a locked copy that can't be opened, printed or edited without the password you choose."
        case .pages: "Reorder, rotate and delete pages, and combine documents into one PDF."
        case .quality: "Choose small files for email or high detail for fine print."
        }
    }

    var symbol: String {
        switch self {
        case .taxes: "dollarsign.circle.fill"
        case .reports: "list.clipboard.fill"
        case .meetings: "waveform"
        case .contacts: "person.crop.rectangle.stack.fill"
        case .searchable: "text.magnifyingglass"
        case .password: "lock.doc.fill"
        case .pages: "rectangle.stack.fill"
        case .quality: "slider.horizontal.3"
        }
    }
}

/// Start the free trial or buy My Business Tools Pro.
struct PaywallView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header
                    VStack(spacing: 14) {
                        ForEach(ProFeature.allCases) { feature in
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: feature.symbol)
                                    .font(.title2)
                                    .foregroundStyle(.tint)
                                    .frame(width: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(feature.title).font(.headline)
                                    Text(feature.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(16)
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Text("Scanning, your document library, receipts, income, expense and mileage tracking, tax due dates, typed notes, meeting recording, and Face ID lock are always free.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    if !store.purchasesAllowed { blockedNotice }
                    fineprint
                    Button("Restore Purchases") { Task { await store.restore() } }
                        .font(.subheadline)
                        .disabled(store.isPurchasing)
                }
                .padding(20)
            }
            // Pinned, so they're on screen however long the feature list is.
            .safeAreaInset(edge: .bottom) {
                buttons
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.bar)
            }
            .navigationTitle("My Business Tools Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onChange(of: store.isPro) { _, isPro in if isPro { dismiss() } }
            .alert("Purchase", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
        }
    }

    private var blockedNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("In-app purchases are turned off", systemImage: "hand.raised.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text("To start the trial or buy Pro, allow in-app purchases in **Settings › Screen Time › Content & Privacy Restrictions › App Store, Media, Web & Games › In-app Purchases**.")
                .font(.subheadline)
            Text("If this iPhone uses a child's Apple ID or is managed by work or school, ask the person who manages it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .font(.subheadline.bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text(headline).font(.title2.bold()).multilineTextAlignment(.center)
            Text(subheadline).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    private var headline: String {
        switch store.access {
        case .trialEnded: "Your free trial has ended"
        case .trial: "You're on the free trial"
        default: "Unlock My Business Tools Pro"
        }
    }

    private var subheadline: String {
        switch store.access {
        case .trialEnded: "Buy My Business Tools Pro once to keep using every tool. No subscription."
        case .trial: "\(store.trialDaysLeft ?? 0) day\(store.trialDaysLeft == 1 ? "" : "s") left. Buy now to keep Pro when it ends."
        default: "Try everything free for 7 days, then buy once to keep it. No subscription."
        }
    }

    @ViewBuilder
    private var buttons: some View {
        VStack(spacing: 10) {
            if store.canStartTrial {
                Button {
                    Task { await store.startTrial() }
                } label: {
                    VStack(spacing: 2) {
                        Text("Start 7-Day Free Trial").font(.headline)
                        Text("Free · nothing to cancel").font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.purchasesAllowed)
            }
            Button {
                Task { await store.buyPro() }
            } label: {
                Text(store.products[Store.proID] == nil ? "Buy My Business Tools Pro" : "Buy My Business Tools Pro · \(store.proPrice)")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(store.canStartTrial ? AnyPrimitiveButtonStyle(.bordered) : AnyPrimitiveButtonStyle(.borderedProminent))
            .disabled(!store.purchasesAllowed)
        }
        .disabled(store.isPurchasing)
        .overlay { if store.isPurchasing { ProgressView() } }
    }

    private var fineprint: some View {
        Text("The 7-day trial is free and doesn't renew. When it ends, Pro features lock until you buy My Business Tools Pro, a one-time purchase that's yours on all your devices.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }
}

/// Lets one button switch between two primitive button styles.
struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

/// Shows `content` when Pro is unlocked; otherwise explains the feature and offers the paywall.
struct ProGate<Content: View>: View {
    let feature: ProFeature
    @ViewBuilder let content: () -> Content

    @Environment(Store.self) private var store
    @State private var showPaywall = false

    var body: some View {
        Group {
            if store.isPro {
                content()
            } else if store.access == .loading {
                ProgressView()
            } else {
                locked
            }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private var locked: some View {
        VStack(spacing: 16) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: feature.symbol)
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                Image(systemName: "lock.fill")
                    .font(.title3)
                    .padding(6)
                    .background(.background, in: Circle())
                    .offset(x: 10, y: 6)
            }
            Text(feature.title).font(.title2.bold())
            Text(feature.detail)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showPaywall = true
            } label: {
                Text(store.canStartTrial ? "Try Free for 7 Days" : "Unlock with My Business Tools Pro")
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            if store.access == .trialEnded {
                Text("Your free trial has ended.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
