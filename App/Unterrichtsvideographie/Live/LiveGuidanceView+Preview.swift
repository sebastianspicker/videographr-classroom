import SessionCore
import SwiftUI

extension LiveGuidanceView {
    /// Simulator values may exercise the direct-signal UI, but never stand in for a real camera image.
    var previewIsUnavailable: Bool {
        liveStore.usingSimulatorFallback || liveStore.privacyCoverIsVisible
    }

    var previewPane: some View {
        ZStack {
            Color.black
            if !liveStore.usingSimulatorFallback { CameraPreviewView(session: liveStore.session) }
            // Opaque, so that no outdated classroom image stays visible.
            if previewIsUnavailable { previewCover }
        }
        .clipped()
    }

    private var previewCover: some View {
        let text = previewText
        return VStack(spacing: Space.s) {
            Image(systemName: text.detailDE == nil ? "video" : "video.slash")
                .font(.title2)
                .foregroundStyle(Ink.tertiary)
                .accessibilityHidden(true)
            Text(text.titleDE)
                .font(Typeface.heading)
                .foregroundStyle(Ink.primary)
            if let detail = text.detailDE {
                Text(detail)
                    .font(Typeface.caption)
                    .foregroundStyle(Ink.secondary)
            }
        }
        .multilineTextAlignment(.center)
        // The pane has a fixed height; the same words stand in the list below at full size.
        .minimumScaleFactor(0.5)
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(liveStore.usingSimulatorFallback ? "live.previewUnavailable" : "live.privacyCover")
    }

    private var previewText: CapturePreviewText {
        var input = CapturePreviewText.Input()
        input.isSimulator = liveStore.usingSimulatorFallback
        input.cameraDenied = cameraIsDenied
        input.microphoneDenied = microphoneIsDenied
        input.spokenCheckIsRunning = audioCheck.blocksCapture
        input.isStopped = liveStore.canRetryCapture
        input.lastErrorDE = liveStore.lastError
        return CapturePreviewText(input)
    }

    /// False without a real buffer, so that a missing measurement never reads as silence.
    var audioIsMeasured: Bool { liveStore.audioSample.isMeasured && !previewIsUnavailable }

    var audioNeedsAttention: Bool { audioIsMeasured && !filming.audio.isReady }

    var audioStatusText: String {
        guard audioIsMeasured else { return "noch nicht gemessen" }
        return switch filming.audio.status {
        case .silent: "kaum messbar"
        case .low: "leise"
        case .good: "gut"
        case .hot: "laut"
        case .clipping: "übersteuert"
        case .dropout: "setzt aus"
        case .unavailable: "noch nicht gemessen"
        }
    }
}
