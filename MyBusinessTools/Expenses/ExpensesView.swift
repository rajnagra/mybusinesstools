import SwiftUI

/// Business expenses with their receipts: scan one, fill in what it was, and report them all.
struct ExpensesView: View {
    private enum Sheet: Identifiable {
        case expense(TaxEntry), report, paywall

        var id: String {
            switch self {
            case .expense(let e): "e\(e.id)"
            case .report: "report"
            case .paywall: "paywall"
            }
        }
    }

    @Environment(TaxBook.self) private var book
    @Environment(ScanLibrary.self) private var library
    @Environment(Store.self) private var store
    @State private var sheet: Sheet?
    @State private var source: ReceiptSource?

    private var months: [(month: Date, expenses: [TaxEntry])] {
        let cal = Calendar(identifier: .gregorian)
        let groups = Dictionary(grouping: book.expenses) { cal.date(from: cal.dateComponents([.year, .month], from: $0.date))! }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { source = DocumentCamera.isAvailable ? .camera : .photos } label: {
                        Label(DocumentCamera.isAvailable ? "Scan Receipt" : "Choose Receipt Photo", systemImage: "doc.viewfinder").fontWeight(.semibold)
                    }
                } footer: {
                    Text("Saves the receipt as a PDF, then asks what it was for.")
                }
                if !book.expenses.isEmpty || !book.trips.isEmpty {
                    Section {
                        Button { sheet = store.isPro ? .report : .paywall } label: {
                            HStack {
                                Label("Create Expense Report", systemImage: "square.and.arrow.up")
                                if !store.isPro {
                                    Spacer()
                                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                                }
                            }
                        }
                    } footer: {
                        Text("One PDF or Excel report with your expenses, receipts and mileage.")
                    }
                }
                if book.expenses.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No expenses yet").font(.headline)
                            Text("Scan a receipt to start, or tap + to enter an expense without one.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                ForEach(months, id: \.month) { group in
                    Section {
                        ForEach(group.expenses) { expense in
                            Button { sheet = .expense(expense) } label: { ExpenseRow(entry: expense) }.tint(.primary)
                        }
                        .onDelete { offsets in offsets.map { group.expenses[$0] }.forEach(book.delete) }
                    } header: {
                        HStack {
                            Text(group.month.formatted(.dateTime.month(.wide).year()))
                            Spacer()
                            Text(group.expenses.reduce(0) { $0 + $1.amount }.dollars).monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle("Expenses")
            .settingsButton()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ReceiptSourceButtons(source: $source)
                        Divider()
                        Button { sheet = .expense(newExpense()) } label: { Label("Enter Without Receipt", systemImage: "square.and.pencil") }
                    } label: {
                        Label("Add Expense", systemImage: "plus")
                    }
                }
            }
            .receiptCapture($source, name: { TaxEntry.receiptName(merchant: nil, date: .now) }) { doc in
                var expense = newExpense()
                expense.receiptID = doc.id
                sheet = .expense(expense)
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .expense(let entry): TaxEntryEditor(entry: entry, allowsIncome: false)
                case .report: ExpenseReportView(expenses: true, mileage: true)
                case .paywall: PaywallView()
                }
            }
            .onAppear { book.forgetReceipts(notIn: Set(library.docs.map(\.id))) }
        }
    }

    /// Starts with whatever the last expense was for, or reimbursement the first time.
    private func newExpense() -> TaxEntry {
        TaxEntry(kind: .expense, date: .now, amount: 0, category: .supplies,
                 isReimbursed: UserDefaults.standard.object(forKey: "expenseReimbursed") as? Bool ?? true)
    }
}

struct ExpenseRow: View {
    let entry: TaxEntry
    @Environment(ScanLibrary.self) private var library

    /// Merchant, purpose and category, as many as there are.
    private var lines: [String] { [entry.merchant ?? "", entry.note, entry.category.title].filter { !$0.isEmpty } }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let id = entry.receiptID, let doc = library.doc(id) {
                PDFThumbnail(url: library.fileURL(doc), version: doc.modified, size: CGSize(width: 36, height: 46))
                    .accessibilityLabel("Has receipt")
            } else {
                Image(systemName: entry.category.symbol).foregroundStyle(.tint).frame(width: 36, height: 46)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(lines[0]).lineLimit(1)
                if lines.count > 1 { Text(lines[1]).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                Text("\(entry.date.formatted(.dateTime.month(.abbreviated).day())) · \(entry.useTitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(entry.amount.dollars).monospacedDigit()
        }
        .multilineTextAlignment(.leading)
    }
}
