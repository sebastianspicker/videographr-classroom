import AVKit
import ExperimentalResearch
import SessionCore
import SwiftUI

// MARK: - Heading and choice of video

extension ReflectView {
    @ViewBuilder
    var pageHeader: some View {
        if isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.s) {
                pageTitle
                mediaMenu
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                pageTitle
                Spacer(minLength: 0)
                mediaMenu
            }
        }
    }

    private var pageTitle: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(sessionTitle)
                .font(sizeClass == .regular ? Typeface.titleCompact : Typeface.section)
                .foregroundStyle(Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let selectedAsset {
                Text(appStore.session.mediaLabelDE(for: selectedAsset))
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reflect.mediaLabel")
            }
        }
    }

    private var sessionTitle: String {
        let title = appStore.session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Sitzung ohne Titel" : title
    }

    private var mayImport: Bool { mayReflect && appStore.mediaImport == nil }

    @ViewBuilder
    private var mediaMenu: some View {
        let assets = appStore.session.reviewableMedia
        if assets.count > 1 || (mayReflect && !assets.isEmpty) {
            Menu {
                Picker("Video", selection: mediaSelection) {
                    ForEach(assets) { Text(appStore.session.mediaLabelDE(for: $0)).tag(Optional($0.id)) }
                }
                if mayImport {
                    Button { isImportingMedia = true } label: {
                        Label("Video importieren", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("reflect.importMedia")
                }
            } label: {
                Text(sizeClass == .regular ? "Video wechseln" : "Video")
                    .font(Typeface.heading)
                    .foregroundStyle(interface.editedNoteID == nil ? Ink.human : Ink.tertiary)
                    .fixedSize()
                    .frame(minWidth: Space.target, minHeight: Space.target, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            // Another video would drop the change that is being typed.
            .disabled(interface.editedNoteID != nil)
            .accessibilityLabel("Video wechseln oder importieren")
            .accessibilityIdentifier("reflect.mediaPicker")
        }
    }

    private var mediaSelection: Binding<UUID?> {
        Binding(
            get: { selectedAsset?.id },
            set: { id in
                if interface.hasDraft, id != selectedAsset?.id { assetPendingSwitch = id } else { showVideo(id) }
            }
        )
    }

    // MARK: Video

    @ViewBuilder
    func stage(height: CGFloat) -> some View {
        if hasPlayableSelectedMedia, let player = playback.player, let selectedAsset {
            VideoPlayer(player: player)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(Color.black)
                .accessibilityLabel("Video, \(appStore.session.mediaLabelDE(for: selectedAsset))")
        } else if isCheckingMedia || hasPlayableSelectedMedia {
            ProgressView("Videodatei wird geprüft …")
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .frame(maxWidth: .infinity, minHeight: max(120, height))
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                StatusMark("Die Videodatei fehlt oder ist beschädigt", kind: .attention, prominent: true)
                paragraph("Gesicherte Notizen bleiben lesbar. Neue Stellen lassen sich ohne Video nicht setzen.")
                if mayImport { importButton(.secondary) }
            }
            .padding(.vertical, Space.m)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reflect.mediaMissing")
        }
    }

    @ViewBuilder
    func timelineControls(setPointsInTransport: Bool) -> some View {
        if hasPlayableSelectedMedia, let asset = selectedAsset {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.m) {
                    ReflectionTransport(
                        playback: playback, durationMilliseconds: asset.durationMilliseconds, usesShortcuts: annotationFocus == nil
                    )
                    if setPointsInTransport { setPointButtons(fullWidth: false).fixedSize() }
                }
                if let timeline = ReflectionTimeline(
                    annotations: appStore.session.evidenceAnnotations,
                    mediaAssetID: asset.id,
                    durationMilliseconds: asset.durationMilliseconds
                ) {
                    ReflectionTimelineView(
                        timeline: timeline,
                        playback: playback,
                        focusedPrompt: interface.focusedPrompt,
                        selection: interface.annotationSelection,
                        notes: appStore.session.evidenceAnnotations,
                        selectedNoteID: selectedNoteID,
                        editedNoteID: interface.editedNoteID,
                        showsLaneNames: sizeClass == .regular,
                        onSeek: seek,
                        onSelect: openNote,
                        onFocus: { interface.focusedPrompt = $0 }
                    )
                } else {
                    StatusMark("Die Länge des Videos ist noch nicht bekannt, deshalb fehlt die Zeitleiste.", kind: .open)
                }
                if !setPointsInTransport { setPointButtons(fullWidth: true) }
            }
        }
    }

    private func setPointButtons(fullWidth: Bool) -> some View {
        let layout = isAccessibilitySize && fullWidth
            ? AnyLayout(VStackLayout(spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.m))
        let usesShortcuts = annotationFocus == nil
        return layout {
            Button("Beginn setzen") { setStart() }
                .buttonStyle(ActionButtonStyle(kind: .secondary, fullWidth: fullWidth))
                .keyboardShortcut(usesShortcuts ? KeyboardShortcut("i", modifiers: []) : nil)
                .disabled(!mayReflect)
                .accessibilityIdentifier("reflect.setStart")
            Button("Ende setzen") { setEnd() }
                .buttonStyle(ActionButtonStyle(kind: .secondary, fullWidth: fullWidth))
                .keyboardShortcut(usesShortcuts ? KeyboardShortcut("o", modifiers: []) : nil)
                .disabled(!mayReflect || !interface.annotationSelection.hasStart)
                .accessibilityIdentifier("reflect.setEnd")
        }
    }

    // MARK: No video

    var withoutVideo: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                pageHeader
                notices
                if appStore.mediaImport == nil {
                    VStack(alignment: .leading, spacing: Space.m) {
                        Text(emptyText.title)
                            .font(Typeface.section)
                            .foregroundStyle(Ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        paragraph(emptyText.detail)
                        if mayReflect {
                            withoutVideoActions
                        } else {
                            missingPurpose("Sie ist nötig für Aufnahme, Videoimport und Notizen.", kind: .primary)
                        }
                    }
                }
                textsWithoutVideo
                supportingSections
            }
            .padding(.horizontal, pageGutter)
            .padding(.vertical, Space.xl)
            .frame(maxWidth: Space.measure + 2 * pageGutter, alignment: .leading)
            .frame(maxWidth: Space.pageMaximum, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("reflect.scroll")
    }

    private var emptyText: (title: String, detail: String) {
        let then = "Danach stehen hier das Video, die Zeitleiste und Ihre Notizen."
        guard appStore.session.hasOpenTake else {
            return (
                "Noch kein Video in dieser Sitzung",
                "Nehmen Sie im Schritt Aufnahme auf oder importieren Sie eine MP4-Datei. \(then)"
            )
        }
        if appStore.takeIsBeingSecured { return ("Die Aufnahme wird noch gesichert", then) }
        return appStore.unresolvedTakeIDs.isEmpty
            ? (
                "Keine Aufnahme gespeichert",
                "Das ließ sich noch nicht festhalten; die App versucht es beim nächsten Öffnen erneut. Eine MP4-Datei können Sie schon importieren."
            )
            : ("Noch kein geprüftes Video", "Übernehmen Sie die unterbrochene Aufnahme oder importieren Sie eine MP4-Datei. \(then)")
    }

    private var withoutVideoActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.m) { withoutVideoButtons }
            VStack(alignment: .leading, spacing: Space.s) { withoutVideoButtons }
        }
    }

    @ViewBuilder
    private var withoutVideoButtons: some View {
        // An interrupted take has to be decided first; until then nothing can be recorded.
        if !appStore.session.hasOpenTake {
            Button("Zur Aufnahme") { interface.destination = .live }
                .buttonStyle(ActionButtonStyle(kind: .primary))
                .accessibilityIdentifier("reflect.goToCapture")
        }
        importButton(.secondary)
    }

    private func importButton(_ kind: ActionButtonStyle.Kind) -> some View {
        Button { isImportingMedia = true } label: {
            Label("Video importieren", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(ActionButtonStyle(kind: kind))
        .accessibilityIdentifier("reflect.importMedia")
    }

    func missingPurpose(_ consequence: String, kind: ActionButtonStyle.Kind) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            StatusMark("Freigabe „\(ConsentScope.localReflection.titleDE)“ fehlt", kind: .attention, prominent: true)
            paragraph(consequence)
            Button("Zur Sitzung", action: onEditSession)
                .buttonStyle(ActionButtonStyle(kind: kind))
                .accessibilityIdentifier("reflect.goToSession")
        }
    }

    func paragraph(_ text: String) -> some View {
        HyphenatedText(text)
            .font(Typeface.callout)
            .foregroundStyle(Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Space.measure, alignment: .leading)
    }

    // MARK: Notices

    /// What needs attention before the notes: errors, a running import, an interrupted take.
    @ViewBuilder
    var notices: some View {
        if let error = appStore.lastStoreError {
            VStack(alignment: .leading, spacing: 0) {
                StatusMark(error, kind: .fault)
                Button("Hinweis schließen") { appStore.lastStoreError = nil }
                    .buttonStyle(ActionButtonStyle(kind: .quiet))
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reflect.operationError")
        }
        if let mediaImport = appStore.mediaImport { importProgress(mediaImport) }
        interruptedTakeNotice
        if !mayReflect, hasPlayableSelectedMedia {
            StatusMark(
                "Freigabe „\(ConsentScope.localReflection.titleDE)“ fehlt. Das Video lässt sich ansehen, um es vor dem Löschen zu prüfen.",
                kind: .attention
            )
            .accessibilityIdentifier("reflect.playbackWithoutPurpose")
        }
    }

    private func importProgress(_ mediaImport: AppStore.MediaImport) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                ProgressView()
                Text(mediaImport.isCancelling ? "Import wird abgebrochen …" : "„\(mediaImport.fileName)“ wird importiert")
                    .font(Typeface.heading)
                    .foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            paragraph(
                "Die Datei wird kopiert und geprüft. Das kann einige Minuten dauern. "
                    + (mediaImport.sessionID == appStore.session.id
                        ? "Sie können inzwischen weiterarbeiten." : "Das Video gehört zu einer anderen Sitzung.")
            )
            Button("Import abbrechen") { appStore.cancelMediaImport() }
                .buttonStyle(ActionButtonStyle(kind: .secondary))
                .disabled(mediaImport.isCancelling)
                .accessibilityIdentifier("reflect.cancelImport")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reflect.importProgress")
    }

    // MARK: Below the timeline

    var supportingSections: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            experimentalBlock
            VStack(alignment: .leading, spacing: Space.s) {
                Rule()
                Text("Weitergabe")
                    .font(Typeface.heading)
                    .foregroundStyle(Ink.primary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, Space.m)
                paragraph("Notizen und Angaben zur Sitzung lassen sich als Metadatenpaket weitergeben. Das Video ist nicht enthalten.")
                NavigationLink { metadataReview } label: { Text("Weitergabe prüfen") }
                    .buttonStyle(ActionButtonStyle(kind: .secondary))
                    .accessibilityIdentifier("reflect.metadataReview")
            }
        }
    }

    @ViewBuilder
    private var experimentalBlock: some View {
        if appStore.session.operatingMode == .experimentalResearch, hasPlayableSelectedMedia {
            HypothesisBlock {
                // Hypotheses describe the take, never an imported video.
                if selectedAsset?.role == .ownRecorded, let researchSummary {
                    Text(researchSummary.headlineDE)
                        .font(Typeface.heading)
                        .foregroundStyle(Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(researchSummary.facts) { FactRow(key: $0.label, value: $0.value) }
                    paragraph(researchSummary.limitationDE)
                }
                gaussianExplorationControl
            }
            .accessibilityLabel("Experimentelle, nicht validierte Hypothese")
        }
    }

    func refreshResearchSummary() {
        researchSummary = appStore.session.hasUsableExperimentalProtocol
            ? appStore.session.researchTakeSummary(generatorProvenance: BuildProvenanceFactory.export)
            : nil
    }

    @ViewBuilder
    private var gaussianExplorationControl: some View {
        if GaussianExplorationPolicy.permits(appStore.session) {
            Button {
                gaussianLaunchMessage = nil
                playback.player?.pause()
                gaussianLaunchID = UUID()
            } label: {
                Label(gaussianLaunchID == nil ? "Standbild-Perspektive erkunden" : "Freigaben werden gesichert …", systemImage: "viewfinder")
            }
            .buttonStyle(ActionButtonStyle(kind: .secondary))
            .disabled(gaussianLaunchID != nil || playback.isSeeking)
            .accessibilityIdentifier("reflect.gaussian.open")
            if let gaussianLaunchMessage {
                StatusMark(gaussianLaunchMessage, kind: .attention)
            }
        } else {
            paragraph("Perspektivexperimente benötigen ein aktuelles Forschungsprotokoll sowie Freigaben für Forschung und lokale Reflexion.")
        }
    }

    @MainActor
    func beginGaussianExploration(token: UUID) async {
        guard let asset = selectedAsset, let url = selectedMediaURL else {
            gaussianLaunchID = nil
            return
        }
        let selection = GaussianLaunchPreparation.Selection(session: appStore.session, assetID: asset.id, mediaURL: url)
        let player = playback.player
        let initialTime = player?.currentTime()
        let seekRevision = playback.seekRevision
        defer { if gaussianLaunchID == token { gaussianLaunchID = nil } }
        do {
            let request = try await GaussianLaunchPreparation.prepare(
                selection: selection,
                persist: { await appStore.flushPendingChanges() },
                currentSelection: {
                    guard gaussianLaunchID == token, scenePhase == .active, isReflectionSelected(),
                          playback.player === player, playback.seekRevision == seekRevision,
                          let initialTime, playback.matchesPausedFrame(url: url, time: initialTime),
                          let currentAsset = selectedAsset, let currentURL = selectedMediaURL else { return nil }
                    return .init(session: appStore.session, assetID: currentAsset.id, mediaURL: currentURL)
                },
                freeze: { playback.pauseForGaussianExploration() }
            )
            guard !Task.isCancelled, gaussianLaunchID == token else { return }
            gaussianRequest = request
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, gaussianLaunchID == token else { return }
            gaussianLaunchMessage = (error as? GaussianFrameError)?.errorDescription
                ?? "Die Perspektivansicht konnte nicht vorbereitet werden."
        }
    }
}

// MARK: - Interrupted takes

extension ReflectView {
    /// A take cut off by app termination is kept until the operator verifies or discards it.
    @ViewBuilder
    private var interruptedTakeNotice: some View {
        let takeIDs = appStore.unresolvedTakeIDs
        if !takeIDs.isEmpty || interface.takeDecisionMessage != nil {
            VStack(alignment: .leading, spacing: Space.m) {
                if !takeIDs.isEmpty {
                    StatusMark("Eine Aufnahme wurde unterbrochen", kind: .attention, prominent: true)
                    paragraph("Die Aufnahme ließ sich nicht wie sonst sichern, zum Beispiel weil die App beendet wurde. Die Datei ist aufbewahrt, aber noch nicht geprüft. Bis Sie entscheiden, ist in dieser Sitzung keine neue Aufnahme möglich.")
                    ForEach(takeIDs, id: \.self) { interruptedTake($0, isOnly: takeIDs.count == 1) }
                    if interface.isDecidingTake {
                        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                            ProgressView()
                            paragraph("Die Datei wird geprüft. Das kann einige Minuten dauern.")
                        }
                    }
                }
                if let message = interface.takeDecisionMessage {
                    StatusMark(message, kind: .neutral)
                        .accessibilityIdentifier("reflect.interruptedTake.message")
                }
            }
            .padding(.bottom, Space.s)
            .confirmationDialog(
                "Unterbrochene Aufnahme endgültig verwerfen?",
                isPresented: Binding(
                    get: { interruptedTakePendingDiscard != nil },
                    set: { if !$0 { interruptedTakePendingDiscard = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Endgültig verwerfen", role: .destructive) {
                    if let transactionID = interruptedTakePendingDiscard {
                        resolveInterruptedTake(transactionID, discard: true)
                    }
                }
            } message: {
                Text("Die Datei wird gelöscht. Das lässt sich nicht rückgängig machen.")
            }
        }
    }

    private func interruptedTake(_ transactionID: UUID, isOnly: Bool) -> some View {
        let session = appStore.session
        let take = session.takeManifests.first { $0.id == transactionID }
        let verdict = take.flatMap { take in
            take.authorization.map { session.verdict(on: $0, takeEndedAt: take.end(afterMilliseconds: 0)) }
        } ?? .refuse
        return VStack(alignment: .leading, spacing: Space.s) {
            if let take {
                Text("Aufnahme vom \(take.startedAt.dayAndTimeDE())").font(Typeface.label).foregroundStyle(Ink.primary)
            }
            switch verdict {
            case .keep: EmptyView()
            case .ask: paragraph("Die Freigabe galt beim Aufnehmen und ist seitdem abgelaufen. Entscheiden Sie, ob das Video trotzdem bleiben darf.")
            case .refuse: paragraph("Für diese Aufnahme gibt es keine Freigabe mehr. Sie lässt sich nur noch verwerfen.")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.m) { interruptedTakeActions(for: transactionID, isOnly: isOnly, canKeep: verdict != .refuse) }
                VStack(alignment: .leading, spacing: Space.s) {
                    interruptedTakeActions(for: transactionID, isOnly: isOnly, canKeep: verdict != .refuse)
                }
            }
            .disabled(interface.isDecidingTake)
        }
    }

    @ViewBuilder
    private func interruptedTakeActions(for transactionID: UUID, isOnly: Bool, canKeep: Bool) -> some View {
        if canKeep {
            Button("Prüfen und übernehmen") { resolveInterruptedTake(transactionID, discard: false) }
                .buttonStyle(ActionButtonStyle(kind: isOnly && selectedAsset == nil ? .primary : .secondary))
                .accessibilityIdentifier("reflect.interruptedTake.recover")
        }
        Button("Verwerfen…", role: .destructive) { interruptedTakePendingDiscard = transactionID }
            .buttonStyle(ActionButtonStyle(kind: .destructive))
            .accessibilityIdentifier("reflect.interruptedTake.discard")
    }

    private func resolveInterruptedTake(_ transactionID: UUID, discard: Bool) {
        guard !interface.isDecidingTake else { return }
        let interface = interface, appStore = appStore
        let sessionID = appStore.session.id
        interface.isDecidingTake = true
        interface.takeDecisionMessage = nil
        Task { @MainActor in
            let message = discard
                ? await appStore.discardInterruptedTake(transactionID)
                : await appStore.recoverInterruptedTake(transactionID)
            interface.isDecidingTake = false
            guard appStore.session.id == sessionID else { return }
            interface.takeDecisionMessage = message
            announce(message)
        }
    }
}
