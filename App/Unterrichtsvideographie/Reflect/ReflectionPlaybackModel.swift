import AVFoundation
import Observation
import SessionCore
import SwiftUI

struct ReflectionMediaRequest: Equatable {
    let sessionID: UUID
    let assets: [SessionMediaAsset]
}

/// Only the clock and playback controls observe position; notes and evidence do not.
@MainActor
@Observable
final class ReflectionPlaybackModel {
    private(set) var player: AVPlayer?
    private(set) var positionMilliseconds: Int64 = 0
    private(set) var mediaURL: URL?
    private(set) var isSeeking = false
    private(set) var isPlaying = false
    private(set) var seekRevision = 0
    @ObservationIgnored private var observation: PlaybackTimeObservation?
    @ObservationIgnored private var rateObservation: NSKeyValueObservation?
    @ObservationIgnored private var generation = 0

    func configure(url: URL?) {
        guard mediaURL != url || (url != nil && player == nil) else { return }
        stop()
        guard let url else { return }
        mediaURL = url
        let nextPlayer = AVPlayer(url: url)
        // Classroom video never leaves the device over AirPlay by a tap on the wrong screen.
        nextPlayer.allowsExternalPlayback = false
        player = nextPlayer
        let currentGeneration = generation
        observation = PlaybackTimeObservation(player: nextPlayer) { [weak self] time in
            // AVPlayer invokes this observer on the serial main queue.
            MainActor.assumeIsolated {
                // While a seek runs the clock still reports the old place.
                guard let self, self.generation == currentGeneration, !self.isSeeking else { return }
                self.updatePosition(seconds: time.seconds)
            }
        }
        // The system controls of the player start and stop playback as well.
        rateObservation = nextPlayer.observe(\.rate, options: [.new]) { [weak self] _, change in
            let isPlaying = (change.newValue ?? 0) != 0
            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration, self.isPlaying != isPlaying else { return }
                self.isPlaying = isPlaying
                if isPlaying { Self.useAudibleSession() }
            }
        }
    }

    /// Starts or pauses; at the end of the video it starts over.
    func togglePlayback(durationMilliseconds: Int64?) {
        guard let player else { return }
        guard player.rate == 0 else { return player.pause() }
        if let durationMilliseconds, positionMilliseconds >= durationMilliseconds - 250 {
            seek(to: 0, durationMilliseconds: durationMilliseconds)
        }
        Self.useAudibleSession()
        player.play()
    }

    func skip(by milliseconds: Int64, durationMilliseconds: Int64?) {
        seek(to: positionMilliseconds + milliseconds, durationMilliseconds: durationMilliseconds)
    }

    /// Returns to a remembered place. The player may drop a seek while the file is still loading, so
    /// the place is set again once the file is ready, unless the person has moved on by then.
    func restore(to milliseconds: Int64, durationMilliseconds: Int64?) async {
        guard milliseconds > 0, player != nil else { return }
        seek(to: milliseconds, durationMilliseconds: durationMilliseconds)
        let revision = seekRevision
        let playerGeneration = generation
        for _ in 0..<200 where player?.currentItem?.status == .unknown {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, generation == playerGeneration, seekRevision == revision else { return }
        }
        guard let player, player.currentItem?.status == .readyToPlay,
              generation == playerGeneration, seekRevision == revision,
              abs(player.currentTime().seconds * 1_000 - Double(milliseconds)) > 500 else { return }
        seek(to: milliseconds, durationMilliseconds: durationMilliseconds)
    }

    /// Without this category the silent switch mutes the lesson. The session stays active afterwards:
    /// deactivating it while the next area starts the microphone would end that input.
    private static func useAudibleSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        #endif
    }

    func seek(to milliseconds: Int64, durationMilliseconds: Int64?) {
        guard let player else { return }
        let bounded = min(max(0, milliseconds), max(0, durationMilliseconds ?? milliseconds))
        positionMilliseconds = bounded
        seekRevision &+= 1
        let revision = seekRevision
        let playerGeneration = generation
        isSeeking = true
        // Exact, because a note refers to this moment and not to the nearest key frame.
        player.seek(
            to: CMTime(seconds: Double(bounded) / 1_000, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == playerGeneration, self.seekRevision == revision else { return }
                self.isSeeking = false
                if let time = self.player?.currentTime() { self.updatePosition(seconds: time.seconds) }
            }
        }
    }

    /// Freeze the player's exact clock, rather than the quarter-second display observation.
    func pauseForGaussianExploration() -> CMTime? {
        guard let player, !isSeeking else { return nil }
        player.pause()
        let time = player.currentTime()
        guard player.currentItem?.status == .readyToPlay, time.isNumeric,
              time.seconds.isFinite, time.seconds >= 0 else { return nil }
        updatePosition(seconds: time.seconds)
        return time
    }

    func matchesPausedFrame(url: URL, time: CMTime) -> Bool {
        guard !isSeeking, mediaURL == url, let player, player.rate == 0 else { return false }
        return CMTimeCompare(player.currentTime(), time) == 0
    }

    func stop() {
        generation &+= 1
        seekRevision &+= 1
        isSeeking = false
        isPlaying = false
        observation = nil
        rateObservation = nil
        player?.pause()
        player = nil
        mediaURL = nil
        positionMilliseconds = 0
    }

    private func updatePosition(seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let milliseconds = (seconds * 1_000).rounded()
        guard milliseconds < Double(Int64.max) else { return }
        let position = Int64(milliseconds)
        if position != positionMilliseconds { positionMilliseconds = position }
    }
}

/// Immutable owner pairs every registration with removal, including model teardown.
/// AVPlayer permits observer removal from any queue; callbacks are main-queue confined.
private final class PlaybackTimeObservation: @unchecked Sendable {
    private let player: AVPlayer
    private let token: Any

    init(player: AVPlayer, update: @escaping @Sendable (CMTime) -> Void) {
        self.player = player
        token = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4), queue: .main, using: update
        )
    }

    deinit { player.removeTimeObserver(token) }
}

func reflectionTimecode(_ milliseconds: Int64) -> String {
    MediaTimecode.text(milliseconds)
}

enum ReflectionAnnotationTimecode {
    enum ParseError: Error, Equatable {
        case invalidFormat
        case outOfRange
    }

    static func parse(_ input: String) -> Result<Int64, ParseError> {
        let components = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard components.count == 2,
              let minutes = Int64(components[0]),
              let seconds = Int64(components[1]),
              minutes >= 0,
              (0...59).contains(seconds)
        else { return .failure(.invalidFormat) }

        let minuteSeconds = minutes.multipliedReportingOverflow(by: 60)
        guard !minuteSeconds.overflow else { return .failure(.outOfRange) }
        let totalSeconds = minuteSeconds.partialValue.addingReportingOverflow(seconds)
        guard !totalSeconds.overflow else { return .failure(.outOfRange) }
        let milliseconds = totalSeconds.partialValue.multipliedReportingOverflow(by: 1_000)
        guard !milliseconds.overflow else { return .failure(.outOfRange) }
        return .success(milliseconds.partialValue)
    }
}

/// Admission rules for every note, new or changed:
/// current local-reflection authority, known media duration, author, note, and a bounded interval.
enum ReflectionAnnotationAdmission {
    enum Rejection: Error, Equatable {
        case localReflectionNotAuthorized
        case durationPending
        case missingAuthor
        case missingNote
        case invalidInterval(focus: ReflectionAnnotationField, outOfRange: Bool)
        case startAfterEnd
        case outsideKnownDuration

        var messageDE: String {
            switch self {
            case .localReflectionNotAuthorized:
                "Für diese Notiz fehlt die Freigabe „Lokale Reflexion“."
            case .durationPending:
                "Die Videodauer wird noch geprüft. Bitte warten Sie, bevor Sie einen Zeitbereich sichern."
            case .missingAuthor:
                "Bitte ein Pseudonym eingeben."
            case .missingNote:
                "Bitte eine Beobachtung eingeben."
            case .invalidInterval(_, let outOfRange):
                outOfRange ? "Diese Zeit ist zu groß." : "Zeiten bitte als Minuten und Sekunden eingeben, zum Beispiel 16:20."
            case .startAfterEnd:
                "„Von“ liegt nach „Bis“."
            case .outsideKnownDuration:
                "Diese Zeit liegt nach dem Ende des Videos."
            }
        }

        var focus: ReflectionAnnotationField? {
            switch self {
            case .localReflectionNotAuthorized, .durationPending: nil
            case .missingAuthor: .author
            case .missingNote: .note
            case .invalidInterval(let focus, _): focus
            case .startAfterEnd, .outsideKnownDuration: .end
            }
        }
    }

    struct Request {
        var prompt: ReflectionPromptID
        var mediaAssetID: UUID
        var authorizesLocalReflection: Bool
        var durationMilliseconds: Int64?
        var author: String
        var note: String
        var start: Result<Int64, ReflectionAnnotationTimecode.ParseError>
        var end: Result<Int64, ReflectionAnnotationTimecode.ParseError>
    }

    static func admit(_ request: Request) -> Result<EvidenceAnnotation.Values, Rejection> {
        guard request.authorizesLocalReflection else { return .failure(.localReflectionNotAuthorized) }
        guard let duration = request.durationMilliseconds else { return .failure(.durationPending) }
        let author = request.author.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !author.isEmpty else { return .failure(.missingAuthor) }
        let note = request.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return .failure(.missingNote) }
        guard case let .success(start) = request.start, case let .success(end) = request.end else {
            let outOfRange = [request.start, request.end].contains { $0 == .failure(.outOfRange) }
            let focus: ReflectionAnnotationField = if case .failure = request.start { .start } else { .end }
            return .failure(.invalidInterval(focus: focus, outOfRange: outOfRange))
        }
        guard start <= end else { return .failure(.startAfterEnd) }
        guard end <= duration else { return .failure(.outsideKnownDuration) }

        var values = EvidenceAnnotation.Values()
        values.promptIdentifier = request.prompt.rawValue
        values.mediaAssetID = request.mediaAssetID
        values.startMilliseconds = start
        values.endMilliseconds = end
        values.note = note
        values.authorPseudonym = author
        return .success(values)
    }
}
