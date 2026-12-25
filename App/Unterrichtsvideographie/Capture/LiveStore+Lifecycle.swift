import AVFoundation
import Combine
import Foundation
import QuartzCore
import UIKit

final class CaptureObserverStorage {
    var cancellables: Set<AnyCancellable> = []
}

extension LiveStore {
    internal func configureCaptureObservers() {
        observeMotion()
        observeCaptureEvents()
        observeApplicationActivity()
        observeCaptureInterruptions()
        observeRuntimeStatusChanges()
        observeAudioRouteChanges()
        observeProtectedData()
    }

    private func observeMotion() {
        motion.$orientation
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshGuidanceForMotionIfNeeded() }
            .store(in: &observerStorage.cancellables)
    }

    internal func refreshGuidanceForMotionIfNeeded(at time: CFTimeInterval = CACurrentMediaTime()) {
        guard !requiresFreshLiveSample else {
            motionGuidanceCadence.reset()
            return
        }
        let config = engine.config
        let boundary = MotionGuidanceCadence.Boundary(
            orientationIsCritical: motion.orientation.map {
                abs($0.rollDegrees) > config.rollCriticalDegrees
                    || $0.pitchDegrees > config.pitchUpCriticalDegrees
                    || $0.pitchDegrees < config.pitchDownCriticalDegrees
            } ?? false,
            motionIsAcceptable: motion.motionMetrics.map {
                $0.isStable && $0.smoothedAngularSpeed <= config.maxSmoothedAngularSpeed
            } ?? false,
            motionIsAvailable: motion.orientation != nil && motion.motionMetrics != nil
        )
        guard motionGuidanceCadence.shouldRefresh(at: time, boundary: boundary) else { return }
        recomputeGuidance()
    }

    private func observeCaptureEvents() {
        capture.runtimeEventSink = { [weak self] event in
            // Each producer queue submits runtime facts in source order. These remain a separate,
            // generation-filtered lane from recording transaction lifecycle events.
            DispatchQueue.main.async { [weak self] in self?.handleRuntimeEvent(event) }
        }
        capture.transactionEventSink = { [weak self] event in
            // Transaction events originate on CaptureSessionController.sessionQueue. Dispatching
            // those serial submissions to the main queue preserves their FIFO lifecycle order;
            // unlike an unstructured task per event, later facts cannot overtake earlier ones.
            DispatchQueue.main.async { [weak self] in self?.handleTransactionEvent(event) }
        }
    }

    private func observeApplicationActivity() {
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.appIsActive = false
                self?.privacyCoverIsVisible = true
                // A running take survives transient overlays (Control Center, alerts, Siri);
                // backgrounding and AVFoundation interruptions still finalize it.
                guard self?.activeRecordingTransaction == nil else { return }
                self?.suspend(reason: .background)
            }
            .store(in: &observerStorage.cancellables)
        // Backgrounding always ends a take and starts its finalization background task, without
        // relying on the view tear-down or the AVFoundation interruption arriving first.
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                // An earlier suspend already requested the stop and cleared `liveIsActive`.
                guard self?.liveIsActive == true else { return }
                self?.suspend(reason: .background)
            }
            .store(in: &observerStorage.cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.appIsActive = true
                // An interruption's end may never be reported once the session was stopped.
                self.captureIsInterrupted = false
                self.refreshFreeCapacity()
                self.resumeIfDesired()
                Task { await self.retryPostponedAttachments() }
            }
            .store(in: &observerStorage.cancellables)
    }

    private func observeCaptureInterruptions() {
        NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification, object: capture.session)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.handleInterruption(rawReason: notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
            }
            .store(in: &observerStorage.cancellables)
        NotificationCenter.default.publisher(for: AVCaptureSession.interruptionEndedNotification, object: capture.session)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.captureIsInterrupted = false
                // A start refused during the interruption left Live active without a running camera.
                if self.liveIsActive, !self.isSessionRunning { self.retryCapture() } else { self.resumeIfDesired() }
            }
            .store(in: &observerStorage.cancellables)
        NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification, object: capture.session)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.handleRuntimeError(notification.userInfo?[AVCaptureSessionErrorKey] as? Error)
            }
            .store(in: &observerStorage.cancellables)
    }

    private func observeRuntimeStatusChanges() {
        NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshRuntimeStatus() }
            .store(in: &observerStorage.cancellables)
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshRuntimeStatus() }
            .store(in: &observerStorage.cancellables)
    }

    private func observeAudioRouteChanges() {
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.handleAudioRouteChange() }
            .store(in: &observerStorage.cancellables)
    }

    private func observeProtectedData() {
        NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.protectedDataLosses += 1 }
            .store(in: &observerStorage.cancellables)
        NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.retryPostponedAttachments() } }
            .store(in: &observerStorage.cancellables)
    }
}
