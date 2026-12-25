import SwiftUI

/// Adds or edits one income or expense record. Mileage has its own editor, `TripEditor`.
struct TaxEntryEditor: View {
    @Environment(TaxBook.self) private var book
    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var entry: TaxEntry
    @State private var amountText: String
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool
    @State private var merchant: String
    @State private var isReimbursed: Bool
    @State private var source: ReceiptSource?
    private let isNew: Bool
    private let allowsIncome: Bool

    init(entry: TaxEntry, allowsIncome: Bool = true) {
        self.allowsIncome = allowsIncome
        _merchant = State(initialValue: entry.merchant ?? "")
        _isReimbursed = State(initialValue: entry.isReimbursed ?? false)
        _entry = State(initialValue: entry)
        _amountText = State(initialValue: entry.amount == 0 ? "" : entry.amount.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)))
        isNew = entry.amount == 0
    }

    /// To the cent, so report totals match the amounts listed.
    private var amount: Double { ((parseAmount(amountText) ?? 0) * 100 + 1e-6).rounded() / 100 }

    var body: some View {
        NavigationStack {
            Form {
                if allowsIncome {
                    Section {
                        Picker("Type", selection: $entry.kind) {
                            ForEach([EntryKind.income, .expense]) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }

                Section {
                    HStack {
                        Text("Amount")
                        TextField("$0.00", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                            .focused($amountFocused)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { amountFocused = true }
                    DatePicker("Date", selection: $entry.date, displayedComponents: .date)
                    if entry.kind == .expense {
                        TextField("Merchant", text: $merchant)
                        Picker("Category", selection: $entry.category) {
                            ForEach(ExpenseCategory.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                    }
                    TextField(placeholder, text: $entry.note, axis: .vertical)
                    if entry.kind == .expense {
                        Picker("Use For", selection: $isReimbursed) {
                            Text("Reimbursement").tag(true)
                            Text("Tax Write-off").tag(false)
                        }
                    }
                } footer: {
                    if let deductionNote { Text(deductionNote) }
                }

                if entry.kind == .expense {
                    Section("Receipt") {
                        if let id = entry.receiptID, let doc = library.doc(id) {
                            NavigationLink { ScanDetailView(id: id) } label: { ScanRow(doc: doc) }
                            Button("Remove from Expense", role: .destructive) { entry.receiptID = nil }
                        } else {
                            ReceiptSourceButtons(source: $source)
                            if !library.docs.isEmpty {
                                Picker(selection: $entry.receiptID) {
                                    Text("None").tag(UUID?.none)
                                    ForEach(library.docs) { Text($0.name).tag(UUID?.some($0.id)) }
                                } label: {
                                    Label("Choose from Scans", systemImage: "doc.on.doc")
                                }
                                .pickerStyle(.navigationLink)
                            }
                        }
                    }
                }

                if !isNew {
                    Section {
                        Button("Delete Record", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .receiptCapture($source, name: { TaxEntry.receiptName(merchant: merchant, date: entry.date) }) { entry.receiptID = $0.id }
            .onAppear { if isNew { amountFocused = true } }
            .navigationTitle(isNew ? "New \(entry.kind.title)" : entry.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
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

    private func save() {
        entry.amount = amount
        let isExpense = entry.kind == .expense
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.merchant = isExpense && !name.isEmpty ? name : nil
        entry.isReimbursed = isExpense ? isReimbursed : nil
        if isExpense && isNew && !allowsIncome { UserDefaults.standard.set(isReimbursed, forKey: "expenseReimbursed") }
        book.save(entry)
    }

    private var placeholder: String {
        entry.kind == .income ? "Client or description" : "What it was for"
    }

    private var deductionNote: String? {
        guard amount > 0, entry.kind == .expense else { return nil }
        if isReimbursed { return "Reimbursed expenses aren't counted as write-offs." }
        let deductible = (amount * entry.category.deductibleShare).dollars
        return entry.category == .meals ? "Deductible: \(deductible) (business meals are 50% deductible)." : "Deductible: \(deductible)."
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
