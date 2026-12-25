import SessionCore
import SwiftUI

/// The recording as a stretch of time with one lane per question. Filled marks are stored notes, the
/// outlined one is the range the next note will get. All positions come from `ReflectionTimeline`.
struct ReflectionTimelineView: View {
    let timeline: ReflectionTimeline
    let playback: ReflectionPlaybackModel
    let focusedPrompt: ReflectionPromptID
    let selection: AnnotationSelection
    let notes: [EvidenceAnnotation]
    let selectedNoteID: EvidenceAnnotation.ID?
    /// Its stored mark is hidden, because the outlined range stands for it.
    let editedNoteID: EvidenceAnnotation.ID?
    let showsLaneNames: Bool
    let onSeek: (Int64) -> Void
    let onSelect: (EvidenceAnnotation.ID) -> Void
    let onFocus: (ReflectionPromptID) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var laneHeight: CGFloat { typeSize.isAccessibilitySize ? 56 : 36 }
    private var rulerHeight: CGFloat { typeSize.isAccessibilitySize ? 48 : 26 }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(width: 1, height: rulerHeight)
                ForEach(ReflectionPromptID.allCases) { laneName($0) }
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 0) {
                TimelineRuler(timeline: timeline, playback: playback, onSeek: onSeek)
                    .frame(height: rulerHeight)
                ForEach(ReflectionPromptID.allCases) { lane($0) }
            }
            .overlay { TimelinePlayhead(timeline: timeline, playback: playback, top: rulerHeight - 4) }
        }
        .overlay(alignment: .bottom) { Rule() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zeitleiste")
        .accessibilityIdentifier("reflect.timeline")
    }

    private func laneName(_ prompt: ReflectionPromptID) -> some View {
        let active = prompt == focusedPrompt
        return Button { onFocus(prompt) } label: {
            Text(showsLaneNames ? "\(prompt.number) \(prompt.laneTitleDE)" : "\(prompt.number)")
                .font(active ? Typeface.label : Typeface.callout)
                .foregroundStyle(active ? Ink.human : Ink.secondary)
                .lineLimit(1)
                .padding(.leading, Space.s)
                .padding(.trailing, Space.m)
                .frame(minWidth: 36, maxWidth: .infinity, alignment: .leading)
                .frame(height: laneHeight)
                .background(active ? Ink.surface : Color.clear)
                .overlay(alignment: .top) { Rule() }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Frage \(prompt.number), \(prompt.nameDE)")
        .accessibilityValue(countDE(timeline.marks(for: prompt).count))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("reflect.lane.\(prompt.rawValue)")
    }

    private func lane(_ prompt: ReflectionPromptID) -> some View {
        GeometryReader { proxy in
            let track = TimelineTrack(width: proxy.size.width)
            ZStack(alignment: .topLeading) {
                // Moments are drawn last, so that one inside a range stays visible.
                ForEach(timeline.marks(for: prompt).filter { $0.id != editedNoteID }.sorted { $0.layer < $1.layer }) { mark in
                    markView(mark, track: track)
                }
                if prompt == focusedPrompt {
                    TimelineSelection(timeline: timeline, playback: playback, selection: selection, track: track, height: laneHeight)
                }
            }
            .frame(width: proxy.size.width, height: laneHeight, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                let fraction = track.fraction(at: tap.location.x)
                if let mark = timeline.mark(
                    at: fraction, in: prompt, tolerance: track.tolerance, isNearRail: tap.location.y > laneHeight * 0.55
                ) {
                    onSelect(mark.id)
                } else {
                    onFocus(prompt)
                }
            })
        }
        .frame(height: laneHeight)
        .background(prompt == focusedPrompt ? Ink.surface : Color.clear)
        .overlay(alignment: .top) { Rule() }
    }

    private func markView(_ mark: ReflectionTimeline.Mark, track: TimelineTrack) -> some View {
        let selected = mark.id == selectedNoteID
        let frame = track.frame(for: mark, laneHeight: laneHeight)
        return Group {
            switch mark.kind {
            case .moment: MomentMarker().fill(Ink.human)
            case .range: RangeRail(thickness: 4, edge: 3).fill(Ink.human)
            case .wholeMedia: RangeRail(thickness: 2, edge: 2).fill(Ink.human)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(selected ? Ink.humanWash : Color.clear, in: RoundedRectangle(cornerRadius: 4))
        .offset(x: frame.minX - 5, y: frame.minY - 4)
        .accessibilityElement()
        .accessibilityLabel(markLabel(mark))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect(mark.id) }
    }

    private func markLabel(_ mark: ReflectionTimeline.Mark) -> String {
        guard let note = notes.first(where: { $0.id == mark.id }) else { return "Notiz" }
        return "\(note.referenceDE(namingQuestion: true)), \(note.note)"
    }

    private func countDE(_ count: Int) -> String {
        count == 0 ? "Keine Notiz" : count == 1 ? "1 Notiz" : "\(count) Notizen"
    }
}

/// Maps fractions of the recording to points. The inset keeps a mark at 00:00 fully visible.
private struct TimelineTrack {
    static let inset: CGFloat = 9
    let width: CGFloat

    private var inner: CGFloat { max(1, width - 2 * Self.inset) }
    /// Half a finger to each side.
    var tolerance: Double { Double(22 / inner) }

    func x(_ fraction: Double) -> CGFloat { Self.inset + CGFloat(fraction) * inner }
    func fraction(at x: CGFloat) -> Double { Double((x - Self.inset) / inner) }

    func frame(for mark: ReflectionTimeline.Mark, laneHeight: CGFloat) -> CGRect {
        frame(kind: mark.kind, from: mark.startFraction, to: mark.endFraction, laneHeight: laneHeight)
    }

    func frame(kind: ReflectionTimeline.Mark.Kind, from start: Double, to end: Double, laneHeight: CGFloat) -> CGRect {
        let middle = laneHeight / 2
        switch kind {
        // The tip of the V is the moment.
        case .moment: return CGRect(x: x(start) - 7, y: middle - 9, width: 14, height: 15)
        case .range: return CGRect(x: x(start), y: middle - 2, width: max(8, x(end) - x(start)), height: 11)
        case .wholeMedia: return CGRect(x: x(0), y: middle + 5, width: inner, height: 7)
        }
    }
}

private extension ReflectionTimeline.Mark {
    var layer: Int {
        switch kind {
        case .wholeMedia: 0
        case .range: 1
        case .moment: 2
        }
    }
}

/// Times above the lanes. Tap or drag to move through the video.
private struct TimelineRuler: View {
    let timeline: ReflectionTimeline
    let playback: ReflectionPlaybackModel
    let onSeek: (Int64) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let track = TimelineTrack(width: width)
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(timeline.rulerLabelsDE(maximumCount: labelCount(in: width))) { label in
                    Text(label.text)
                        .font(Typeface.valueSmall)
                        .foregroundStyle(Ink.tertiary)
                        .fixedSize()
                        .alignmentGuide(.leading) { size in
                            let centred = track.x(label.fraction) - size.width / 2
                            return -min(max(2, centred), max(2, width - size.width - 2))
                        }
                }
            }
            // Taller than it looks, because a ruler of this height is hard to hit.
            .contentShape(Rectangle().inset(by: -9))
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onSeek(timeline.milliseconds(at: track.fraction(at: drag.location.x)))
            })
        }
        .accessibilityElement()
        .accessibilityLabel("Wiedergabeposition")
        .accessibilityValue(MediaTimecode.positionDE(playback.positionMilliseconds, of: timeline.durationMilliseconds))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(playback.positionMilliseconds + ReflectionTransport.step)
            case .decrement: onSeek(playback.positionMilliseconds - ReflectionTransport.step)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("reflect.playhead")
    }

    private func labelCount(in width: CGFloat) -> Int {
        max(2, Int(width / (typeSize.isAccessibilitySize ? 150 : 72)))
    }
}

/// Only this line and the open range follow the clock; lanes and marks do not redraw.
private struct TimelinePlayhead: View {
    let timeline: ReflectionTimeline
    let playback: ReflectionPlaybackModel
    let top: CGFloat

    var body: some View {
        GeometryReader { proxy in
            Rectangle()
                .fill(Ink.primary)
                .frame(width: 2, height: max(0, proxy.size.height - top))
                .offset(x: TimelineTrack(width: proxy.size.width).x(timeline.fraction(at: playback.positionMilliseconds)) - 1, y: top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The range of the note being written: outlined until it is stored.
private struct TimelineSelection: View {
    let timeline: ReflectionTimeline
    let playback: ReflectionPlaybackModel
    let selection: AnnotationSelection
    let track: TimelineTrack
    let height: CGFloat

    var body: some View {
        // While nothing is chosen the playhead itself is the place.
        if selection != .followsPlayhead {
            let interval = selection.resolved(
                playhead: playback.positionMilliseconds, durationMilliseconds: timeline.durationMilliseconds
            )
            let whole = selection == .wholeMedia
            let isMoment = !whole && interval.startMilliseconds == interval.endMilliseconds
            let frame = track.frame(
                kind: whole ? .wholeMedia : isMoment ? .moment : .range,
                from: timeline.fraction(at: interval.startMilliseconds),
                to: whole ? 1 : timeline.fraction(at: interval.endMilliseconds),
                laneHeight: height
            )
            ZStack(alignment: .topLeading) {
                if isMoment {
                    MomentMarker()
                        .fill(Ink.canvas)
                        .overlay { MomentMarker().stroke(Ink.human, lineWidth: 1.5) }
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                } else {
                    Rectangle()
                        .fill(Ink.human.opacity(0.14))
                        .overlay(alignment: .leading) { Rectangle().fill(Ink.human).frame(width: 1.5) }
                        .overlay(alignment: .trailing) { Rectangle().fill(Ink.human).frame(width: 1.5) }
                        .frame(width: frame.width, height: height - 1)
                        .offset(x: frame.minX, y: 1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Play, time and steps of five seconds.
struct ReflectionTransport: View {
    static let step: Int64 = 5_000

    let playback: ReflectionPlaybackModel
    let durationMilliseconds: Int64?
    /// Off while someone types; space and arrows then belong to the text.
    let usesShortcuts: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.m) {
                    playButton
                    clock
                }
                skipButtons
            }
        } else {
            HStack(spacing: Space.m) {
                playButton
                clock
                Spacer(minLength: 0)
                skipButtons
            }
        }
    }

    private var playButton: some View {
        Button { playback.togglePlayback(durationMilliseconds: durationMilliseconds) } label: {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").frame(minWidth: 24)
        }
        .buttonStyle(ActionButtonStyle(kind: .primary))
        .keyboardShortcut(shortcut(.space))
        .accessibilityLabel(playback.isPlaying ? "Wiedergabe anhalten" : "Wiedergabe starten")
        .accessibilityIdentifier("reflect.play")
    }

    private var skipButtons: some View {
        HStack(spacing: typeSize.isAccessibilitySize ? Space.xl : 0) {
            skipButton("5 Sekunden zurück", "gobackward.5", by: -Self.step, .leftArrow)
            skipButton("5 Sekunden vor", "goforward.5", by: Self.step, .rightArrow)
        }
    }

    private var clock: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.s))
        return layout {
            Text(reflectionTimecode(playback.positionMilliseconds))
                .font(Typeface.timecodeInline)
                .foregroundStyle(Ink.primary)
            if let durationMilliseconds {
                Text("von \(reflectionTimecode(durationMilliseconds))")
                    .font(Typeface.valueSmall)
                    .foregroundStyle(Ink.tertiary)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wiedergabeposition")
        .accessibilityValue(durationMilliseconds.map { MediaTimecode.positionDE(playback.positionMilliseconds, of: $0) }
            ?? reflectionTimecode(playback.positionMilliseconds))
    }

    private func skipButton(_ title: String, _ symbol: String, by step: Int64, _ key: KeyEquivalent) -> some View {
        Button { playback.skip(by: step, durationMilliseconds: durationMilliseconds) } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(Typeface.section)
                .foregroundStyle(Ink.human)
                .frame(minWidth: Space.target, minHeight: Space.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut(key))
    }

    private func shortcut(_ key: KeyEquivalent) -> KeyboardShortcut? {
        usesShortcuts ? KeyboardShortcut(key, modifiers: []) : nil
    }
}
