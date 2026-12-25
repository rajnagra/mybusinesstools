import Foundation
import Observation
import StoreKit

/// What the user has unlocked.
///
/// The app is free to download. "My Business Tools Pro" is a one-time purchase. Before buying, a user can
/// start a free 7-day trial, which is a $0 one-time purchase (Apple's approved way to offer trials
/// in apps without subscriptions, App Review Guideline 3.1.1). Because the trial is a real
/// purchase, its start date is tied to the Apple ID: deleting and reinstalling doesn't reset it,
/// and it follows the user to their other devices.
enum Access: Equatable {
    /// Still checking with the App Store.
    case loading
    /// Never started the trial.
    case free
    case trial(ends: Date)
    case trialEnded
    case pro

    /// Works out access from what the App Store says this Apple ID owns.
    static func from(ownsPro: Bool, trialStarted: Date?, now: Date = .now) -> Access {
        if ownsPro { return .pro }
        guard let start = trialStarted else { return .free }
        let end = start.addingTimeInterval(Store.trialLength)
        return now < end ? .trial(ends: end) : .trialEnded
    }
}

@MainActor
@Observable
final class Store {
    static let trialID = "com.thenagras.mybusinesstools.trial7"
    static let proID = "com.thenagras.mybusinesstools.pro"
    static let trialLength: TimeInterval = 7 * 24 * 60 * 60

    private(set) var access: Access = .loading
    private(set) var products: [String: Product] = [:]
    private(set) var isPurchasing = false
    var errorMessage: String?
    /// False when Screen Time, Family Sharing or device management blocks in-app purchases.
    private(set) var purchasesAllowed = true

    /// Ticks so `isPro` notices when a trial runs out while the app is open.
    private(set) var now = Date()

    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var mocked = false

    init() {
        purchasesAllowed = Self.canMakePayments()
        #if DEBUG
        if let mock = Self.debugMock() {
            access = mock
            mocked = true
            return
        }
        #endif
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result { await transaction.finish() }
                await self?.refresh()
            }
        }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.now = Date()
            }
        }
        Task {
            await loadProducts()
            await refresh()
        }
    }

    /// True while Pro features are unlocked (bought, or during the trial).
    var isPro: Bool {
        switch access {
        case .pro: true
        case .trial(let ends): now < ends
        default: false
        }
    }

    var canStartTrial: Bool { access == .free }
    var proPrice: String { products[Self.proID]?.displayPrice ?? "—" }

    var trialDaysLeft: Int? {
        guard case .trial(let ends) = access, now < ends else { return nil }
        return max(1, Int(ceil(ends.timeIntervalSince(now) / 86_400)))
    }

    // MARK: - App Store

    func loadProducts() async {
        do {
            let list = try await Product.products(for: [Self.trialID, Self.proID])
            products = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        } catch {
            errorMessage = "Couldn't reach the App Store. Check your connection and try again."
        }
    }

    /// Re-reads what this Apple ID owns.
    func refresh() async {
        purchasesAllowed = Self.canMakePayments()
        #if DEBUG
        if mocked { return }
        #endif
        var ownsPro = false
        var trialStart: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == Self.proID { ownsPro = true }
            if t.productID == Self.trialID { trialStart = t.originalPurchaseDate }
        }
        now = Date()
        access = Access.from(ownsPro: ownsPro, trialStarted: trialStart, now: now)
    }

    func startTrial() async { await purchase(Self.trialID) }
    func buyPro() async { await purchase(Self.proID) }

    /// Asks the App Store to re-send purchases (for a new phone or after reinstalling).
    func restore() async {
        #if DEBUG
        if mocked { return }
        #endif
        do {
            try await AppStore.sync()
        } catch {
            errorMessage = "Couldn't restore purchases. Check your connection and try again."
        }
        await refresh()
    }

    private static func canMakePayments() -> Bool {
        #if DEBUG
        // Testing aid: `-storeBlocked YES` pretends purchases are switched off.
        if UserDefaults.standard.bool(forKey: "storeBlocked") { return false }
        #endif
        return AppStore.canMakePayments
    }

    static let blockedExplanation = "In-app purchases are turned off on this iPhone. To allow them, go to Settings › Screen Time › Content & Privacy Restrictions › App Store, Media, Web & Games › In-app Purchases and choose Allow. If this iPhone uses a child's Apple ID or is managed by work or school, ask the person who manages it."

    private func purchase(_ id: String) async {
        purchasesAllowed = Self.canMakePayments()
        guard purchasesAllowed else {
            errorMessage = Self.blockedExplanation
            return
        }
        #if DEBUG
        if mocked {
            access = id == Self.trialID ? .trial(ends: Date().addingTimeInterval(Self.trialLength)) : .pro
            return
        }
        #endif
        if products[id] == nil { await loadProducts() }
        guard let product = products[id] else {
            errorMessage = "This item isn't available right now. Try again later."
            return
        }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
            case .success(.unverified):
                errorMessage = "The App Store couldn't verify this purchase."
            case .pending:
                errorMessage = "Your purchase is waiting for approval."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        await refresh()
    }

    #if DEBUG
    /// Testing aid: launch with `-storeMock free|trial|lastday|ended|pro` to fake a state
    /// without the App Store (for simulator screenshots and UI checks).
    private static func debugMock() -> Access? {
        switch UserDefaults.standard.string(forKey: "storeMock") {
        case "free": .free
        case "trial": .trial(ends: Date().addingTimeInterval(5 * 86_400))
        case "lastday": .trial(ends: Date().addingTimeInterval(3 * 3600))
        case "ended": .trialEnded
        case "pro": .pro
        default: nil
        }
    }
    #endif
}
