import MessageUI
import SwiftUI

/// Chooses what goes in an expense report, then exports or emails it.
struct ExpenseReportView: View {
    private enum Period: String, CaseIterable, Identifiable {
        case thisMonth = "This Month", lastMonth = "Last Month", thisYear = "This Year", lastYear = "Last Year", custom = "Custom Dates"
        var id: Self { self }
    }

    private struct Output: Identifiable {
        let id = UUID()
        let files: [URL]
    }

    @Environment(TaxBook.self) private var book
    @Environment(ScanLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mileageReportName") private var name = ""
    @State private var expenses: Bool
    @State private var mileage: Bool
    @State private var receiptPages = true
    @State private var period = Period.thisMonth
    @State private var scope = ExpenseReport.Scope.reimbursed
    @State private var customFrom = Calendar.current.date(byAdding: .month, value: -1, to: .now)!
    @State private var customTo = Date.now
    @State private var shared: Output?
    @State private var emailed: Output?
    @State private var isWorking = false
    @State private var failed = false

    init(expenses: Bool, mileage: Bool) {
        _expenses = State(initialValue: expenses)
        _mileage = State(initialValue: mileage)
    }

    private var range: (from: Date, to: Date) {
        let cal = Calendar.current
        func span(_ unit: Calendar.Component, offset: Int) -> (Date, Date) {
            let interval = cal.dateInterval(of: unit, for: cal.date(byAdding: unit, value: offset, to: .now)!)!
            return (interval.start, cal.date(byAdding: .day, value: -1, to: interval.end)!)
        }
        switch period {
        case .thisMonth: return span(.month, offset: 0)
        case .lastMonth: return span(.month, offset: -1)
        case .thisYear: return span(.year, offset: 0)
        case .lastYear: return span(.year, offset: -1)
        case .custom: return (customFrom, customTo)
        }
    }

    private var report: ExpenseReport {
        ExpenseReport(entries: book.entries, expenses: expenses, mileage: mileage, from: range.from, to: range.to, scope: scope, name: name) { id in
            library.doc(id).map(library.fileURL)
        }
    }

    var body: some View {
        let report = report
        NavigationStack {
            Form {
                Section {
                    Picker("Period", selection: $period) { ForEach(Period.allCases) { Text($0.rawValue).tag($0) } }
                    if period == .custom {
                        DatePicker("From", selection: $customFrom, displayedComponents: .date)
                        DatePicker("To", selection: $customTo, displayedComponents: .date)
                    }
                    Picker("For", selection: $scope) { ForEach(ExpenseReport.Scope.allCases) { Text($0.title).tag($0) } }
                    TextField("Your name (optional)", text: $name).textContentType(.name)
                }
                Section {
                    Toggle("Expenses", isOn: $expenses)
                    if expenses { Toggle("Receipt Pages in PDF", isOn: $receiptPages) }
                    Toggle("Mileage", isOn: $mileage)
                } header: {
                    Text("Include")
                } footer: {
                    if report.withoutReceipt > 0 {
                        Text("\(report.withoutReceipt) expense\(report.withoutReceipt == 1 ? " has" : "s have") no receipt attached.")
                    }
                }
                Section("Report Total") {
                    if expenses { LabeledContent("Expenses (\(report.expenses.count))", value: report.expenseTotal.dollars) }
                    if mileage { LabeledContent("Mileage (\(report.totalMiles.miles))", value: report.mileageTotal.dollars) }
                    LabeledContent { Text(report.total.dollars).foregroundStyle(.primary) } label: { Text("Total") }.fontWeight(.semibold)
                }
                Section {
                    Button { make(report, pdf: true, excel: false) { shared = $0 } } label: { Label("Export to PDF", systemImage: "doc.richtext") }
                    Button { make(report, pdf: false, excel: true) { shared = $0 } } label: { Label("Export to Excel", systemImage: "tablecells") }
                    Button {
                        // Without the Mail app set up, the share sheet offers other email apps.
                        make(report, pdf: true, excel: true) { if MailComposer.isAvailable { emailed = $0 } else { shared = $0 } }
                    } label: {
                        Label("Email PDF and Excel", systemImage: "envelope")
                    }
                } footer: {
                    if report.isEmpty { Text("There's nothing to report in the period you chose.") }
                }
                .disabled(report.isEmpty)
            }
            .disabled(isWorking)
            .overlay {
                if isWorking {
                    ProgressView("Creating report…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .navigationTitle(report.showsExpenses ? "Expense Report" : "Mileage Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $shared) { ShareSheet(items: $0.files).ignoresSafeArea() }
            .sheet(item: $emailed) { output in
                MailComposer(subject: "\(report.title), \(report.period)",
                             message: "My \(report.title.lowercased()) for \(report.period) is attached. The total is \(report.total.dollars).",
                             files: output.files) { emailed = nil }
                    .ignoresSafeArea()
            }
            .alert("Couldn't create the report", isPresented: $failed) { Button("OK", role: .cancel) {} } message: {
                Text("Check that the iPhone has free space, then try again.")
            }
        }
    }

    /// Makes the files away from the main thread, since receipts can add many pages.
    private func make(_ report: ExpenseReport, pdf: Bool, excel: Bool, then use: @escaping (Output) -> Void) {
        let receiptPages = receiptPages
        isWorking = true
        Task {
            let files = await Task.detached(priority: .userInitiated) {
                try? [pdf ? report.pdfFile(receiptPages: receiptPages) : nil, excel ? report.excelFile() : nil].compactMap { $0 }
            }.value
            isWorking = false
            if let files { use(Output(files: files)) } else { failed = true }
        }
    }
}

/// A new message in Mail with files attached. The user picks who it goes to and sends it.
struct MailComposer: UIViewControllerRepresentable {
    let subject: String
    let message: String
    let files: [URL]
    let onFinish: () -> Void

    static var isAvailable: Bool { MFMailComposeViewController.canSendMail() }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setSubject(subject)
        mail.setMessageBody(message, isHTML: false)
        for file in files {
            guard let data = try? Data(contentsOf: file) else { continue }
            let type = file.pathExtension == "pdf" ? "application/pdf" : "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            mail.addAttachmentData(data, mimeType: type, fileName: file.lastPathComponent)
        }
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let onFinish: () -> Void
        init(_ onFinish: @escaping () -> Void) { self.onFinish = onFinish }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish()
        }
    }
}
