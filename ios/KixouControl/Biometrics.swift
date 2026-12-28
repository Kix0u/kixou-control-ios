import Foundation
import LocalAuthentication

/// Face ID / Touch ID gate for destructive actions (shutdown, reboot, kill).
enum KixouBiometrics {
    /// True when the device can authenticate the owner (biometry or passcode).
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// Returns `true` when the owner authenticates, or when the device has no
    /// passcode/biometry configured, so the app can never lock itself out.
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = T("Annuler")
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return true
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
