import SessionCore
import SwiftUI
import UIKit

/// The sharing page: what leaves the device, what is still missing, and what was shared before.
extension ReflectView {
    var metadataReview: some View {
        let review = StudySharingReview(session: appStore.session, journalProblemDE: appStore.journalProblemDE)
        return GeometryReader { proxy in
            let isWide = proxy.size.width >= 900 && !isAccessibilitySize
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    PageHeader(
                        title: "Weitergabe",
                        summary: "Prüfen Sie, was das Metadatenpaket enthält, bevor Sie es weitergeben."
                    )
                    if isWide {
                        HStack(alignment: .top, spacing: Space.xxxl) {
                            sharingContents(review)
                            VStack(alignment: .leading, spacing: 0) {
                                sharingAction(review)
                                sharingLog
                            }
                            .frame(width: 380)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            // What blocks sharing comes first; otherwise the contents are read first.
                            if !review.canShare { sharingAction(review) }
                            sharingContents(review)
                            if review.canShare { sharingAction(review) }
                            sharingLog
                        }
                    }
                }
                .padding(.horizontal, pageGutter)
                .padding(.vertical, Space.xl)
                .frame(maxWidth: Space.pageMaximum, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .pageSurface()
        .toolbar(.visible, for: .navigationBar)
        .accessibilityIdentifier("reflect.metadataReviewScreen")
    }

    // MARK: Contents

    private func sharingContents(_ review: StudySharingReview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PageSection("Inhalt des Pakets") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(review.contentsDE, id: \.self) { line in
                        Text(line)
                            .font(Typeface.body)
                            .foregroundStyle(Ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .bottom) { Rule() }
                    }
                    Label("Das Video ist nicht enthalten.", systemImage: "video.slash")
                        .font(Typeface.heading)
                        .foregroundStyle(Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, Space.m)
                    paragraph("Die Angaben sind nicht anonym und können sich auf Personen beziehen.")
                }
            }
            PageSection("Texte, die weitergegeben werden", note: "Achten Sie auf Namen von Personen. Ändern lassen sich die Texte in der Sitzung und in der Reflexion.") {
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    ForEach(review.freeTexts) { item in
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            FieldLabel(item.titleDE)
                            Text(item.text)
                                .font(Typeface.body)
                                .foregroundStyle(Ink.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottom) { Rule() }
                        .accessibilityElement(children: .combine)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("reflect.sharedTexts")
            }
        }
    }

    // MARK: Action

    private func sharingAction(_ review: StudySharingReview) -> some View {
        PageSection("Weitergeben") {
            VStack(alignment: .leading, spacing: Space.l) {
                scopeList(review)
                if !review.missingScopes.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        paragraph(
                            (review.missingScopes.count == 1 ? "Eine Freigabe fehlt. " : "\(review.missingScopes.count) Freigaben fehlen. ")
                                + "Sie werden in der Sitzung dokumentiert, wenn das Einwilligungsdokument sie enthält."
                        )
                        Button("Zur Sitzung", action: onEditSession)
                            .buttonStyle(ActionButtonStyle(kind: .primary))
                            .accessibilityIdentifier("reflect.editSessionGrants")
                    }
                }
                if let problem = review.journalProblemDE {
                    VStack(alignment: .leading, spacing: Space.s) {
                        StatusMark("Messprotokoll beschädigt", kind: .fault, prominent: true)
                        paragraph("\(problem) Ein unvollständiges Paket wird nicht erstellt.")
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("reflect.journalProblem")
                }
                if review.canShare { shareControls }
                if let error = appStore.lastStoreError {
                    StatusMark(error, kind: .fault)
                        .accessibilityIdentifier("reflect.exportError")
                }
            }
        }
    }

    private func scopeList(_ review: StudySharingReview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldLabel("Nötige Freigaben").padding(.bottom, Space.s)
            Rule()
            ForEach(review.requiredScopes, id: \.self) { scope in
                let isMissing = review.missingScopes.contains(scope)
                let layout = isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxs))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.m))
                layout {
                    Text(scope.titleDE)
                        .font(Typeface.body)
                        .foregroundStyle(Ink.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    StatusMark(isMissing ? "Fehlt" : "Dokumentiert", kind: isMissing ? .attention : .secured)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Rule() }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var shareControls: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            FormField("Pseudonym der weitergebenden Person", hint: "Steht nur im Protokoll auf diesem Gerät.") {
                TextField("Zum Beispiel LK-07", text: Binding(
                    get: { interface.operatorPseudonym }, set: { interface.operatorPseudonym = $0 }
                ))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .fieldInput(mono: true)
                .accessibilityLabel("Pseudonym der weitergebenden Person")
                .accessibilityIdentifier("reflect.sharingAuthor")
            }
            Button {
                let pseudonym = interface.operatorPseudonym
                Task { await appStore.prepareExportForSharing(operatorPseudonym: pseudonym) }
            } label: {
                Label(
                    appStore.isPreparingExport ? "Paket wird erstellt …" : "Metadatenpaket weitergeben",
                    systemImage: "square.and.arrow.up"
                )
            }
            .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: true))
            .disabled(appStore.isPreparingExport || appStore.preparedExport != nil)
            .accessibilityIdentifier("reflect.share")
            paragraph("Danach wählen Sie in der Systemauswahl, wohin das Paket geht.")
        }
    }

    // MARK: Log

    @ViewBuilder
    private var sharingLog: some View {
        let events = appStore.session.exportEvents.sorted { $0.exportedAt > $1.exportedAt }
        if !events.isEmpty {
            PageSection("Bisherige Weitergaben") {
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    ForEach(events) { event in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            StatusMark(event.status.titleDE, kind: statusKind(of: event.status))
                            Text(logLine(event))
                                .font(Typeface.callout)
                                .foregroundStyle(Ink.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(event.status.detailDE)
                                .font(Typeface.caption)
                                .foregroundStyle(Ink.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let failure = event.failureDescription, !failure.isEmpty {
                                Text(failure)
                                    .font(Typeface.caption)
                                    .foregroundStyle(Ink.fault)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottom) { Rule() }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reflect.exportOutcome")
        }
    }

    private func logLine(_ event: ExportEvent) -> String {
        let date = event.exportedAt.formatted(
            Date.FormatStyle(date: .numeric, time: .shortened, locale: Locale(identifier: "de_DE"))
        )
        return event.operatorPseudonym == OperatorIdentity.unnamed ? "\(date), ohne Pseudonym" : "\(date), \(event.operatorPseudonym)"
    }

    private func statusKind(of status: ExportEventStatus) -> StatusMark.Kind {
        switch status {
        case .completed: .secured
        case .attempted, .outcomeUnknown: .attention
        case .cancelled: .neutral
        case .failed: .fault
        }
    }

    // MARK: Share sheet

    /// The store owns the prepared package, because a lock removes this view. Only closing the sheet
    /// by hand goes through the setter; when the store closes it, it has recorded the outcome itself.
    var preparedExport: Binding<AppStore.PreparedExport?> {
        Binding(
            get: { appStore.preparedExport },
            set: { next in
                guard next == nil, let prepared = appStore.preparedExport else { return }
                dismissedExport = prepared
                appStore.preparedExport = nil
            }
        )
    }

    func recordDismissedExport() {
        guard let dismissed = dismissedExport,
              let coordinator = exportOutcomeCoordinator,
              coordinator.exportID == dismissed.id
        else { return }
        dismissedExport = nil
        coordinator.recordDismissal()
        Task { @MainActor in
            await Task.yield()
            guard let outcome = coordinator.dismissalFallbackIfNeeded() else { return }
            submitExportOutcome(outcome, for: dismissed, coordinator: coordinator)
        }
    }

    func recordActivityExportOutcome(
        _ prepared: AppStore.PreparedExport,
        completed: Bool,
        shareActivityIdentifier: String?,
        failureDescription: String?
    ) {
        guard let coordinator = exportOutcomeCoordinator,
              coordinator.exportID == prepared.id,
              let outcome = coordinator.recordActivityCompletion(
                  completed: completed,
                  shareActivityIdentifier: shareActivityIdentifier,
                  failureDescription: failureDescription
              )
        else { return }
        submitExportOutcome(outcome, for: prepared, coordinator: coordinator)
    }

    func submitExportOutcome(
        _ outcome: ExportOutcomeCoordinator.Outcome,
        for prepared: AppStore.PreparedExport,
        coordinator: ExportOutcomeCoordinator
    ) {
        Task { @MainActor in
            await appStore.recordExportOutcome(
                prepared,
                completed: outcome.completed,
                shareActivityIdentifier: outcome.shareActivityIdentifier,
                failureDescription: outcome.failureDescription
            )
            announce("Weitergabe: \(appStore.session.exportEvents.first { $0.id == prepared.id }?.status.titleDE ?? "beendet")")
            if exportOutcomeCoordinator === coordinator { exportOutcomeCoordinator = nil }
        }
    }
}

struct SystemShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let completion: @MainActor (Bool, String?, String?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { activityType, completed, _, error in
            Task { @MainActor in
                completion(completed, activityType?.rawValue, error?.localizedDescription)
            }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
