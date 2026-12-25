import ExperimentalResearch
import SessionCore
import SwiftUI
import UniformTypeIdentifiers

enum ReflectionSection: Equatable {
    case notes
    case metadata
}

enum ReflectionAnnotationField: Hashable {
    case author
    case note
    case start
    case end
}

/// How video, timeline and notes share the window.
enum ReflectionLayout: Equatable {
    /// Video and timeline left, notes right; both scroll on their own.
    case columns
    /// The video stays on top, everything else scrolls below it.
    case stacked

    init(size: CGSize, isAccessibilitySize: Bool) {
        let isWide = size.width >= 900 || (size.width >= 600 && size.height < 500)
        self = isWide && !isAccessibilitySize ? .columns : .stacked
    }
}

/// The video with its notes on a timeline. What is typed or chosen lives in `InterfaceState`; this
/// view only keeps what may be lost when the area changes.
struct ReflectView: View {
    @EnvironmentObject var appStore: AppStore
    @Environment(InterfaceState.self) private var sharedInterface: InterfaceState?
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.horizontalSizeClass) var sizeClass
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) var voiceOverIsOn

    /// Used when the view stands alone, as in previews and tests.
    @State private var ownInterface = InterfaceState(destination: .reflect)
    @State var playback = ReflectionPlaybackModel()
    @State var isRestoringPosition = false
    @State var gaussianRequest: GaussianFrameRequest?
    @State var gaussianLaunchMessage: String?
    @State var gaussianLaunchID: UUID?
    @State var researchSummary: ResearchTakeSummary?
    @State var mediaAvailability: [UUID: URL] = [:]
    @State var isCheckingMedia = true
    @State var isImportingMedia = false
    @State var exportOutcomeCoordinator: ExportOutcomeCoordinator?
    @State var dismissedExport: AppStore.PreparedExport?
    /// Times as typed, only while they are not (yet) a valid range.
    @State var typedStart: String?
    @State var typedEnd: String?
    /// Whether those times became the range of the note.
    @State var typedTimesFit = false
    @State var composerNotice: ComposerNotice?
    @State var isSavingAnnotation = false
    @State var selectedNoteID: EvidenceAnnotation.ID?
    @State var draftPendingDiscard = false
    /// A video chosen while a draft is open, until the person confirms.
    @State var assetPendingSwitch: UUID?
    /// Height of the window without the keyboard.
    @State private var fullHeight: CGFloat = 0
    @State var interruptedTakePendingDiscard: UUID?
    @FocusState var annotationFocus: ReflectionAnnotationField?
    let onEditSession: () -> Void
    let initialSection: ReflectionSection
    let isReflectionSelected: @MainActor () -> Bool

    struct ComposerNotice: Equatable {
        let text: String
        let kind: StatusMark.Kind
    }

    init(
        playback: ReflectionPlaybackModel = ReflectionPlaybackModel(),
        onEditSession: @escaping () -> Void = {},
        initialSection: ReflectionSection = .notes,
        isReflectionSelected: @escaping @MainActor () -> Bool = { true }
    ) {
        _playback = State(initialValue: playback)
        self.onEditSession = onEditSession
        self.initialSection = initialSection
        self.isReflectionSelected = isReflectionSelected
    }

    var interface: InterfaceState { sharedInterface ?? ownInterface }

    var selectedAsset: SessionMediaAsset? {
        let assets = appStore.session.reviewableMedia
        return assets.first(where: { $0.id == interface.selectedAssetID }) ?? assets.first
    }

    var selectedMediaURL: URL? {
        selectedAsset.flatMap { mediaAvailability[$0.id] }
    }

    var hasPlayableSelectedMedia: Bool { selectedMediaURL != nil }
    var mayReflect: Bool { appStore.session.authorizes(.localReflection) }
    var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            Group {
                if initialSection == .metadata {
                    metadataReview
                } else {
                    reflection.toolbar(.hidden, for: .navigationBar)
                }
            }
            .pageSurface()
            .task(id: ReflectionMediaRequest(sessionID: appStore.session.id, assets: appStore.session.reviewableMedia)) {
                await refreshMediaAvailability()
            }
            .task(id: selectedMediaURL) { await openSelectedMedia() }
            .task(id: gaussianLaunchID) {
                guard let token = gaussianLaunchID else { return }
                await beginGaussianExploration(token: token)
            }
            .task(id: researchRequest) { refreshResearchSummary() }
            .onDisappear(perform: leave)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { annotationFocus = nil }
                }
            }
        }
        .onChange(of: appStore.session.id, initial: true) { _, _ in
            interface.adopt(appStore.session)
            typedStart = nil
            typedEnd = nil
            composerNotice = nil
        }
        // The lock removes this view; the place in the video is remembered before that.
        .onChange(of: scenePhase) { _, _ in rememberPosition() }
        .onChange(of: appStore.mediaImport) { old, new in
            if let old, new == nil { importEnded(old) }
        }
        .fileImporter(
            isPresented: $isImportingMedia,
            allowedContentTypes: [.mpeg4Movie],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first { appStore.startMediaImport(from: url) }
            case let .failure(error):
                appStore.lastStoreError = "Video konnte nicht ausgewählt werden: \(error.localizedDescription)"
            }
        }
        // Outside the navigation stack, so that it also opens from the sharing page.
        .sheet(item: preparedExport, onDismiss: recordDismissedExport) { prepared in
            SystemShareSheet(items: [prepared.packageURL]) { completed, activityIdentifier, failure in
                recordActivityExportOutcome(
                    prepared,
                    completed: completed,
                    shareActivityIdentifier: activityIdentifier,
                    failureDescription: failure
                )
            }
        }
        .sheet(item: $gaussianRequest) { request in
            GaussianExplorationSheet(request: request) {
                isReflectionSelected()
                    && appStore.session.id == request.sessionID
                    && selectedAsset?.id == request.assetID
                    && selectedMediaURL == request.mediaURL
                    && playback.matchesPausedFrame(url: request.mediaURL, time: request.time)
            }
            .id(request.id)
            .environmentObject(appStore)
            .presentationCompactAdaptation(.none)
        }
        .onChange(of: appStore.preparedExport, initial: true) { _, prepared in
            if let prepared, exportOutcomeCoordinator?.exportID != prepared.id {
                exportOutcomeCoordinator = ExportOutcomeCoordinator(exportID: prepared.id)
            }
        }
    }

    private var researchRequest: [String] {
        let session = appStore.session
        return [session.id.uuidString, session.operatingMode.rawValue, "\(session.codingSnapshots.count)"]
    }

    var pageGutter: CGFloat {
        sizeClass == .regular ? Space.gutterRegular : Space.gutterCompact
    }

    // MARK: Layout

    private var reflection: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroll in
                Group {
                    if selectedAsset == nil {
                        withoutVideo
                    } else {
                        // The keyboard must not swap the arrangement under the field that is being typed in.
                        let window = CGSize(width: proxy.size.width, height: max(proxy.size.height, fullHeight))
                        switch ReflectionLayout(size: window, isAccessibilitySize: isAccessibilitySize) {
                        case .columns: columns(in: proxy.size)
                        case .stacked: stacked(in: proxy.size)
                        }
                    }
                }
                .onChange(of: selectedNoteID) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .default) { scroll.scrollTo(id) }
                }
            }
        }
        .background {
            GeometryReader { window in
                Color.clear.onChange(of: window.size.height, initial: true) { _, height in fullHeight = height }
            }
            .ignoresSafeArea(.keyboard)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { undoBar }
        .confirmationDialog(
            "Zu einem anderen Video wechseln?",
            isPresented: Binding(get: { assetPendingSwitch != nil }, set: { if !$0 { assetPendingSwitch = nil } }),
            titleVisibility: .visible
        ) {
            Button("Video wechseln") {
                if let assetPendingSwitch { showVideo(assetPendingSwitch) }
            }
        } message: {
            Text("Ein angefangener Text ist noch nicht als Notiz gesichert. Nach dem Wechsel wird er mit dem neuen Video verknüpft.")
        }
    }

    private func columns(in size: CGSize) -> some View {
        let notesWidth = min(400, max(270, size.width * 0.33))
        let videoWidth = size.width - notesWidth - 2 * pageGutter - Space.xxl
        return HStack(alignment: .top, spacing: Space.xxl) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    pageHeader
                    notices
                    // Leaves room for transport and timeline below it.
                    stage(height: max(min(180, size.height * 0.6), size.height - 372))
                    timelineControls(setPointsInTransport: videoWidth >= 540)
                    supportingSections.padding(.top, Space.l)
                }
                .padding(.vertical, Space.xl)
            }
            .scrollBounceBehavior(.basedOnSize)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    composer
                    noteList
                }
                .padding(.vertical, Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(width: notesWidth)
            .accessibilityIdentifier("reflect.scroll")
        }
        .padding(.horizontal, pageGutter)
        .frame(maxWidth: Space.pageMaximum)
        .frame(maxWidth: .infinity)
    }

    private func stacked(in size: CGSize) -> some View {
        // While someone types on a phone, the video docks small above the text.
        let isDocked = annotationFocus != nil && sizeClass != .regular
        let isRegular = sizeClass == .regular && !isAccessibilitySize
        return VStack(spacing: 0) {
            if hasPlayableSelectedMedia {
                if !isDocked && !isAccessibilitySize {
                    pageHeader
                        .padding(.horizontal, pageGutter)
                        .padding(.vertical, Space.s)
                }
                pinnedStage(in: size, isDocked: isDocked)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if isAccessibilitySize || !hasPlayableSelectedMedia { pageHeader }
                    notices
                    if !hasPlayableSelectedMedia { stage(height: 0) }
                    timelineControls(setPointsInTransport: isRegular)
                    if isRegular {
                        HStack(alignment: .top, spacing: Space.xxl) {
                            composer.frame(maxWidth: .infinity, alignment: .leading)
                            noteList.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.top, Space.s)
                    } else {
                        composer
                        noteList
                    }
                    supportingSections
                }
                .padding(.horizontal, pageGutter)
                .padding(.top, Space.m)
                .padding(.bottom, Space.xxl)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("reflect.scroll")
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isDocked)
    }

    private func pinnedStage(in size: CGSize, isDocked: Bool) -> some View {
        let height = isDocked ? min(110, max(64, size.height * 0.26)) : min(size.width * 9 / 16, size.height * 0.4)
        return HStack(spacing: Space.l) {
            stage(height: height)
                .frame(width: isDocked ? height * 16 / 9 : nil)
            if isDocked {
                ReflectionDock(playback: playback, durationMilliseconds: selectedAsset?.durationMilliseconds)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { if isDocked { Rule() } }
    }
}

/// Playback beside the small video while someone types.
private struct ReflectionDock: View {
    let playback: ReflectionPlaybackModel
    let durationMilliseconds: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(reflectionTimecode(playback.positionMilliseconds))
                .font(Typeface.timecodeInline)
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityLabel("Wiedergabeposition \(reflectionTimecode(playback.positionMilliseconds))")
            HStack(spacing: Space.s) {
                button("5 Sekunden zurück", "gobackward.5") { playback.skip(by: -ReflectionTransport.step, durationMilliseconds: durationMilliseconds) }
                button(playback.isPlaying ? "Wiedergabe anhalten" : "Wiedergabe starten", playback.isPlaying ? "pause.fill" : "play.fill") {
                    playback.togglePlayback(durationMilliseconds: durationMilliseconds)
                }
            }
        }
        .padding(.trailing, Space.gutterCompact)
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(Ink.human)
                .frame(width: Space.target, height: Space.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    ReflectView().environmentObject(AppStore())
}

#Preview("Reflexion, große Schrift") {
    ReflectView()
        .environmentObject(AppStore())
        .environment(\.dynamicTypeSize, .accessibility3)
}
