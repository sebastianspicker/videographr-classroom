@preconcurrency import LocalAuthentication
import SwiftUI

/// A native authentication prompt itself makes the scene inactive. Returning
/// from a canceled prompt must not automatically present that prompt again.
struct OperatorAuthenticationActivationGate {
    private var pending = true

    mutating func consumeAttempt() -> Bool {
        guard pending else { return false }
        pending = false
        return true
    }

    mutating func resetAfterLock() { pending = true }
}

enum OperatorAuthenticationResult: Equatable, Sendable {
    case granted
    case refused(String)
    /// The device has neither a passcode nor biometrics.
    case unavailable
}

/// Keeps local sessions closed until the device owner has authenticated, and closes them again
/// whenever the app leaves the screen.
@MainActor
final class OperatorAccessController: ObservableObject {
    typealias Authenticate = @Sendable () async -> OperatorAuthenticationResult

    @Published private(set) var isUnlocked = false
    @Published private(set) var message: String?
    private let authenticateOwner: Authenticate
    private var authenticationInFlight = false
    private var authenticationGeneration = 0
    private var activationGate = OperatorAuthenticationActivationGate()

    init(authenticateOwner: @escaping Authenticate = { await OperatorAccessController.evaluateDeviceOwner() }) {
        self.authenticateOwner = authenticateOwner
    }

    func lock() {
        authenticationGeneration &+= 1
        authenticationInFlight = false
        isUnlocked = false
        activationGate.resetAfterLock()
        message = nil
    }

    func authenticateOnActivation() {
        guard activationGate.consumeAttempt() else { return }
        authenticate()
    }

    func authenticate() {
        // Manual retry is always allowed; it also consumes any automatic attempt.
        _ = activationGate.consumeAttempt()
        guard !isUnlocked, !authenticationInFlight else { return }
        authenticationInFlight = true
        authenticationGeneration &+= 1
        let generation = authenticationGeneration
        message = "Anmeldung läuft …"
        Task {
            let result = await authenticateOwner()
            complete(result, generation: generation)
        }
    }

    /// A result that arrives after the app was locked again belongs to an older attempt.
    private func complete(_ result: OperatorAuthenticationResult, generation: Int) {
        guard authenticationGeneration == generation else { return }
        authenticationInFlight = false
        isUnlocked = result == .granted
        switch result {
        case .granted: message = nil
        case let .refused(reason): message = "Nicht entsperrt: \(reason)"
        case .unavailable: message = "Richten Sie in den Geräteeinstellungen einen Code ein. Ohne ihn bleiben die Sitzungen gesperrt."
        }
    }

    nonisolated static func evaluateDeviceOwner() async -> OperatorAuthenticationResult {
        let context = LAContext()
        context.localizedCancelTitle = "Abbrechen"
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .unavailable }
        do {
            let granted = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Lokale Unterrichtsvideos, Notizen, Weitergabe und Löschung schützen"
            )
            return granted ? .granted : .refused("Die Anmeldung wurde nicht bestätigt.")
        } catch {
            return .refused(error.localizedDescription)
        }
    }
}
