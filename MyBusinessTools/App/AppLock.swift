import LocalAuthentication
import Observation
import SwiftUI

/// Optional Face ID (or passcode) lock. When it's on, the app locks whenever it leaves the
/// screen, and its contents are hidden in the app switcher.
@MainActor
@Observable
final class AppLock {
    private(set) var isEnabled = UserDefaults.standard.bool(forKey: "appLock")
    private(set) var isLocked: Bool
    private(set) var isChecking = false
    var errorMessage: String?

    init() {
        isLocked = UserDefaults.standard.bool(forKey: "appLock")
    }

    /// "Face ID", "Touch ID", "Optic ID" or "Passcode", whichever this device uses.
    var methodName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }

    /// Turning the lock on or off needs the owner to authenticate first.
    func setEnabled(_ enabled: Bool) {
        Task {
            guard await authenticate(reason: enabled ? "Turn on the app lock" : "Turn off the app lock") else { return }
            isEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: "appLock")
        }
    }

    func lockIfEnabled() {
        if isEnabled { isLocked = true }
    }

    func unlockIfNeeded() {
        guard isLocked, !isChecking else { return }
        Task {
            if await authenticate(reason: "Unlock your documents") { isLocked = false }
        }
    }

    private func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        // Falls back to the device passcode if Face ID fails or isn't set up.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            errorMessage = "Set a passcode for this iPhone in Settings to use the app lock."
            return false
        }
        isChecking = true
        defer { isChecking = false }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}

/// Covers the app while it's locked, and in the app switcher when the lock is on.
struct LockOverlay: View {
    let phase: ScenePhase
    @Environment(AppLock.self) private var lock

    var body: some View {
        if lock.isLocked || (lock.isEnabled && phase != .active) {
            ZStack {
                Rectangle().fill(.background).ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(.tint)
                    Text("My Business Tools is locked").font(.title3.bold())
                    if phase == .active {
                        Button("Unlock with \(lock.methodName)") { lock.unlockIfNeeded() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}
