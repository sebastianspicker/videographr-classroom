import AVFoundation
import Foundation
import SessionCore
import UIKit

extension LiveStore {
    internal func handleRuntimeError(_ error: Error?) {
        // AVCaptureSession runtime-error notifications are not generation-tagged. Once a
        // simulator fallback owns this Live generation, a late hardware-session error must not
        // replace the usable synthetic preview or suspend its UI.
        guard liveIsActive, !usingSimulatorFallback else { return }
        let nsError = error as NSError?
        let message = error?.localizedDescription ?? "Unbekannter Kamerafehler."
        lastError = message
        persistOperationalObservation(kind: .error, note: "Capture-Laufzeitfehler: \(message)")
        privacyCoverIsVisible = true
        let serviceWasReset = nsError?.code == AVError.mediaServicesWereReset.rawValue
        let reason: TakeEndReason = serviceWasReset ? .cameraServiceReset : .captureError(message)
        if let transaction = activeRecordingTransaction { noteTakeEnd(reason, for: transaction) }
        let finalizingText = activeRecordingTransaction.map { TakeOutcomeText.finalizing(takeEndReasons[$0]) }
        if serviceWasReset,
           viewWantsLive, appIsActive, !captureIsInterrupted,
           runtimeRecoveryAttempts < maximumRuntimeRecoveryAttempts {
            runtimeRecoveryAttempts += 1
            recordStatusMessage = finalizingText ?? "Der Kameradienst wurde neu gestartet. Die Kamera startet wieder."
            suspend(reason: reason)
            DispatchQueue.main.async { [weak self] in self?.resumeIfDesired() }
        } else {
            canRetryCapture = true
            recordStatusMessage = finalizingText ?? "Kamerafehler. Versuchen Sie es erneut oder prüfen Sie die Berechtigungen."
            suspend(reason: reason)
        }
    }

    internal func refreshRuntimeStatus() {
        refreshDeviceCondition()
        runtimeStatus.audioRoute = CaptureCapacity.normalizedAudioRoute(
            portTypeRawValues: AVAudioSession.sharedInstance().currentRoute.inputs.map { $0.portType.rawValue }
        )
    }

    internal func refreshDeviceCondition() {
        var status = runtimeStatus
        let battery = UIDevice.current.batteryLevel
        status.batteryPercent = battery >= 0 ? Int((battery * 100).rounded()) : nil
        status.isCharging = [.charging, .full].contains(UIDevice.current.batteryState)
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: status.thermalState = "normal"
        case .fair: status.thermalState = "erhöht"
        case .serious: status.thermalState = "ernst"
        case .critical: status.thermalState = "kritisch"
        @unknown default: status.thermalState = "unbekannt"
        }
        if status != runtimeStatus { runtimeStatus = status }
        recordResourceWarningChanges()
    }

    /// A framed phone must not lock itself while it waits for the lesson.
    internal func updateIdleTimer() {
        let keepsAwake = CaptureIdleTimerRule.keepsDeviceAwake(
            previewIsRunning: liveIsActive && isSessionRunning && !usingSimulatorFallback,
            takeIsOpen: activeRecordingTransaction != nil
        )
        if keepsAwake {
            guard previousIdleTimerDisabled == nil else { return }
            previousIdleTimerDisabled = system.isIdleTimerDisabled()
            system.setIdleTimerDisabled(true)
        } else if let previousIdleTimerDisabled {
            system.setIdleTimerDisabled(previousIdleTimerDisabled)
            self.previousIdleTimerDisabled = nil
        }
    }

    /// Outside a take nothing else measures the free storage; the read may block, so it runs aside.
    internal func refreshFreeCapacity() {
        let read = system.freeCapacity
        Task { [weak self] in
            let bytes = await Task.detached(priority: .utility) { read() }.value
            guard let self, self.runtimeStatus.availableCapacityBytes != bytes else { return }
            self.runtimeStatus.availableCapacityBytes = bytes
        }
    }

    /// Writes each battery, heat or storage warning of a take down once, when it appears or ends.
    internal func recordResourceWarningChanges() {
        guard isRecording else { return }
        for note in resourceWarningLog.changes(for: runtimeStatus) {
            persistOperationalObservation(kind: .transition, note: note)
        }
    }

    internal func handleInterruption(rawReason: Int?) {
        let cause = CaptureInterruptionCause(rawReason: rawReason)
        captureIsInterrupted = true
        privacyCoverIsVisible = true
        canRetryCapture = true
        if let transaction = activeRecordingTransaction {
            noteTakeEnd(.interruption(cause), for: transaction)
            recordStatusMessage = TakeOutcomeText.finalizing(takeEndReasons[transaction])
        } else {
            recordStatusMessage = "Kamera angehalten. \(cause.textDE)"
        }
        persistOperationalObservation(kind: .interruption, note: "Kamera unterbrochen. \(cause.textDE)")
        suspend(reason: .interruption(cause))
    }

    internal func handleAudioRouteChange() {
        capture.refreshAudioRouteCache()
        refreshRuntimeStatus()
        // Persisted before the window is emptied: it still holds what the previous microphone heard.
        persistCaptureObservation(
            from: rawGuidance,
            force: true,
            kind: .audioRouteChange,
            note: "Audioroute geändert: \(runtimeStatus.audioRoute)"
        )
        // While the camera is stopped, a spoken check may be using the audio session.
        guard isSessionRunning else { return }
        adoptAudioInput(system.audioInput())
    }

    internal func adoptAudioInput(_ input: CaptureAudioInput?) {
        guard let input else { return }
        if let latestAudioInput, !latestAudioInput.isSameMicrophone(as: input) { resetAudioEvidence() }
        latestAudioInput = input
        verifySpokenAudioCheck(against: input)
    }
}

/// System services behind the capture workflow, replaceable in tests.
@MainActor
struct CaptureSystemServices {
    var authorizationStatus: (AVMediaType) -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: $0) }
    var audioInput: () -> CaptureAudioInput? = { CaptureSessionController.currentAudioInput() }
    var freeCapacity: @Sendable () -> Int64? = {
        CaptureSessionController.availableCapacity(at: URL(fileURLWithPath: NSHomeDirectory()))
    }
    var protectedDataIsAvailable: () -> Bool = { UIApplication.shared.isProtectedDataAvailable }
    var isIdleTimerDisabled: () -> Bool = { UIApplication.shared.isIdleTimerDisabled }
    var setIdleTimerDisabled: (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 }
    var beginBackgroundTask: (@escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier = {
        UIApplication.shared.beginBackgroundTask(withName: "Finalize recording", expirationHandler: $0)
    }
    var endBackgroundTask: (UIBackgroundTaskIdentifier) -> Void = { UIApplication.shared.endBackgroundTask($0) }
}
