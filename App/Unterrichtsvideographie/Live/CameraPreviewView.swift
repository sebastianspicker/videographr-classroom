import SwiftUI
import AVFoundation
import Combine

/// SwiftUI bridge to `AVCaptureVideoPreviewLayer` for the Live camera pane.
///
/// Uses aspect fit so the operator can inspect the complete active camera image.
/// The pure guidance engine still analyzes the raw sample buffer separately.
struct CameraPreviewView: UIViewRepresentable {
    /// Running capture session owned by `LiveStore`.
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.videoPreviewLayer?.session = session
        view.videoPreviewLayer?.videoGravity = .resizeAspect
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Live-Kameravorschau"
        view.accessibilityHint = "Die technischen Signale stehen unter „Messwerte“."
        view.observeStart(of: session)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.videoPreviewLayer?.session !== session { uiView.videoPreviewLayer?.session = session }
        uiView.followRotation()
    }

    /// UIView whose backing layer is always a video preview layer.
    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer? {
            layer as? AVCaptureVideoPreviewLayer
        }
        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObservation: AnyCancellable?
        private var startObservation: AnyCancellable?

        /// Every start replaces the camera input, and with it the preview connection and its angle.
        func observeStart(of session: AVCaptureSession) {
            startObservation = NotificationCenter.default
                .publisher(for: AVCaptureSession.didStartRunningNotification, object: session)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.followRotation() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            followRotation()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            followRotation()
        }

        /// Keeps the preview level. The angle depends on the interface orientation as well, so it
        /// also follows during a take, when the angle of the recording stays fixed.
        func followRotation() {
            guard let layer = videoPreviewLayer,
                  let input = layer.connection?.inputPorts.first?.input as? AVCaptureDeviceInput
            else { return }
            if rotationCoordinator?.device !== input.device {
                let coordinator = AVCaptureDevice.RotationCoordinator(device: input.device, previewLayer: layer)
                rotationCoordinator = coordinator
                rotationObservation = coordinator
                    .publisher(for: \.videoRotationAngleForHorizonLevelPreview, options: [.new])
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.applyPreviewAngle() }
            }
            applyPreviewAngle()
        }

        private func applyPreviewAngle() {
            guard window != nil,
                  let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelPreview,
                  let connection = videoPreviewLayer?.connection,
                  connection.videoRotationAngle != angle,
                  connection.isVideoRotationAngleSupported(angle)
            else { return }
            connection.videoRotationAngle = angle
        }
    }
}
