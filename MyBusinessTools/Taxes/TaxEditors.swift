import SwiftUI

/// Adds or edits one income, expense or mileage record.
struct TaxEntryEditor: View {
    @Environment(TaxBook.self) private var book
    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var entry: TaxEntry
    @State private var amountText: String
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool
    private let isNew: Bool

    init(entry: TaxEntry) {
        _entry = State(initialValue: entry)
        _amountText = State(initialValue: entry.amount == 0 ? "" : entry.amount.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)))
        isNew = entry.amount == 0
    }

    private var amount: Double { parseAmount(amountText) ?? 0 }
    private var rules: TaxYearRules { .forYear(entry.year) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $entry.kind) {
                        ForEach(EntryKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    HStack {
                        Text(entry.kind == .mileage ? "Miles" : "Amount")
                        TextField(entry.kind == .mileage ? "0" : "$0.00", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                            .focused($amountFocused)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { amountFocused = true }
                    DatePicker("Date", selection: $entry.date, displayedComponents: .date)
                    if entry.kind == .expense {
                        Picker("Category", selection: $entry.category) {
                            ForEach(ExpenseCategory.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                    }
                    TextField(placeholder, text: $entry.note, axis: .vertical)
                } footer: {
                    if let deductionNote { Text(deductionNote) }
                }

                if entry.kind == .expense {
                    Section {
                        Picker("Receipt", selection: $entry.receiptID) {
                            Text("None").tag(UUID?.none)
                            ForEach(library.docs) { Text($0.name).tag(UUID?.some($0.id)) }
                        }
                        if let id = entry.receiptID, library.doc(id) != nil {
                            NavigationLink("View Receipt") { ScanDetailView(id: id) }
                        }
                    } footer: {
                        Text(library.docs.isEmpty
                             ? "Scan a receipt in the Scans tab, then attach it here."
                             : "Attach a receipt from your Scans so it's on hand if you're ever asked.")
                    }
                }

                if !isNew {
                    Section {
                        Button("Delete Record", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .onAppear { if isNew { amountFocused = true } }
            .navigationTitle(isNew ? "New \(entry.kind.title)" : entry.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        entry.amount = amount
                        book.save(entry)
                        dismiss()
                    }
                    .disabled(amount <= 0)
                }
            }
            .confirmationDialog("Delete this record?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    book.delete(entry)
                    dismiss()
                }
            } message: {
                Text("An attached receipt stays in Scans.")
            }
        }
    }

    private var placeholder: String {
        switch entry.kind {
        case .income: "Client or description"
        case .expense: "What it was for"
        case .mileage: "Where you went and why"
        }
    }

    private var deductionNote: String? {
        guard amount > 0 else {
            return entry.kind == .mileage ? "Business trips only. Commuting to a regular workplace doesn't count." : nil
        }
        switch entry.kind {
        case .income:
            return nil
        case .expense:
            let deductible = amount * entry.category.deductibleShare
            return entry.category == .meals ? "Deductible: \(deductible.dollars) (business meals are 50% deductible)." : "Deductible: \(deductible.dollars)."
        case .mileage:
            let rate = rules.mileageRate(on: entry.date)
            let cents = (rate * 100).formatted(.number.precision(.fractionLength(0...1)))
            return rules.mileageAnnounced
                ? "Deductible: \((amount * rate).dollars) at the IRS rate of \(cents)¢ a mile."
                : "Deductible: about \((amount * rate).dollars). The IRS hasn't announced the \(String(rules.year)) mileage rate yet, so this uses the last rate, \(cents)¢ a mile, and will update when the app does."
        }
    }
}

/// Records an estimated tax payment made to the IRS (or a state).
struct TaxPaymentEditor: View {
    @Environment(TaxBook.self) private var book
    @Environment(\.dismiss) private var dismiss

    @State private var payment: TaxPayment
    @State private var amountText: String
    @FocusState private var amountFocused: Bool

    init(payment: TaxPayment) {
        _payment = State(initialValue: payment)
        _amountText = State(initialValue: payment.amount == 0 ? "" : payment.amount.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)))
    }

    private var amount: Double { parseAmount(amountText) ?? 0 }
    private var existing: [TaxPayment] { book.payments(in: payment.year).filter { $0.quarter == payment.quarter && $0.id != payment.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Quarter", selection: $payment.quarter) {
                        ForEach(TaxQuarter.all(for: payment.year)) { q in
                            Text("\(q.title) · due \(q.due.formatted(.dateTime.month(.abbreviated).day()))").tag(q.number)
                        }
                    }
                    HStack {
                        Text("Amount")
                        TextField("$0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                            .focused($amountFocused)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { amountFocused = true }
                    DatePicker("Paid On", selection: $payment.date, displayedComponents: .date)
                    TextField("Note (e.g. IRS Direct Pay, state)", text: $payment.note)
                } header: {
                    Text("\(String(payment.year)) Estimated Tax")
                } footer: {
                    Text("This only keeps track of payments. Make the payment itself at irs.gov/payments or your state's tax site.")
                }

                if !existing.isEmpty {
                    Section("Already Recorded for Q\(payment.quarter)") {
                        ForEach(existing) { p in
                            HStack {
                                Text(p.date.formatted(.dateTime.month(.abbreviated).day()))
                                if !p.note.isEmpty { Text(p.note).foregroundStyle(.secondary).lineLimit(1) }
                                Spacer()
                                Text(p.amount.dollars).monospacedDigit()
                            }
                        }
                        .onDelete { offsets in offsets.map { existing[$0] }.forEach(book.delete) }
                    }
                }
            }
            .navigationTitle("Estimated Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        payment.amount = amount
                        book.save(payment)
                        dismiss()
                    }
                    .disabled(amount <= 0)
                }
            }
        }
    }
}

/// The details that place business profit in the right tax bracket.
struct TaxSettingsView: View {
    @Environment(TaxBook.self) private var book

    var body: some View {
        @Bindable var book = book
        Form {
            Section {
                Picker("Filing Status", selection: $book.profile.filing) {
                    ForEach(FilingStatus.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                MoneyField(title: "Wages (W-2)", value: $book.profile.wages)
                MoneyField(title: "Other Income", value: $book.profile.otherIncome)
            } header: {
                Text("Other Income This Year")
            } footer: {
                Text("Yearly wages from a job (yours and your spouse's if filing jointly) and other income such as interest. Tax on these is assumed to be covered by withholding; they only decide which bracket your business profit falls in.")
            }

            Section {
                MoneyField(title: "State Income Tax", value: $book.profile.statePercent, placeholder: "0", suffix: "%")
            } footer: {
                Text("Your state's rate on business profit. Leave at 0 if your state has no income tax.")
            }

            Section {
                MoneyField(title: "Last Year's Total Tax", value: $book.profile.lastYearTax)
                Toggle("Last year's AGI was over $150,000", isOn: $book.profile.lastYearHighIncome)
            } header: {
                Text("Safe Harbor")
            } footer: {
                Text("From line 24 of last year's Form 1040. Paying 100% of it (110% if your AGI was over $150,000, or $75,000 married filing separately) in four equal payments avoids underpayment penalties.")
            }
        }
        .navigationTitle("Your Tax Situation")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A number (dollars by default) that saves as you type.
struct MoneyField: View {
    let title: String
    @Binding var value: Double
    var placeholder = "$0"
    var suffix: String?
    @State private var text = ""

    var body: some View {
        HStack {
            Text(title)
            TextField(placeholder, text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.body.monospacedDigit())
            if let suffix { Text(suffix).foregroundStyle(.secondary) }
        }
        .onAppear { text = value == 0 ? "" : value.formatted(.number.precision(.fractionLength(0...2))) }
        .onChange(of: text) { _, new in value = parseAmount(new) ?? 0 }
    }
}
