import SessionCore
import SwiftUI

/// Session preparation: the lesson, the documented consent and the mode on one page, next to the
/// list of what is still missing before a recording. Typed consent and protocol entries live in
/// `InterfaceState`; the rules behind the list and the primary action live in SessionCore.
struct SetupView: View {
    @EnvironmentObject var appStore: AppStore
    @Environment(InterfaceState.self) var interface
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.horizontalSizeClass) var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onContinue: () -> Void = {}
    /// Leads on when the session already has its take, or an interrupted one waits for a decision.
    var onReflect: () -> Void = {}

    enum Field: Hashable {
        case title, subject, grade, goal, site, contextNotes, operatorPseudonym, retentionAction
        case document, version, group
        case protocolID, oversight
        case sessionSearch
    }

    enum SheetRequest: Equatable { case open(UUID), create }

    @FocusState var focusedField: Field?
    /// Where VoiceOver continues after a jump that ends at no text field.
    @AccessibilityFocusState var spokenTarget: SetupChecklist.Target?
    @State var jumpTarget: SetupChecklist.Target?

    @State var sessionPendingDeletion: CaptureSession?
    @State var unreadableItemPendingDeletion: UnreadableStoreItem?
    @State var sessionSearchQuery = ""
    @State var showingSessions = false
    /// The sheet closes once the requested session is active, and stays open with an error otherwise.
    @State var sheetRequest: SheetRequest?
    @State var confirmingWithdrawal = false
    @State var askingAboutConsent = false
    @State var experimentalFormIsOpen = false
    @State var continuing = false
    @State var freeRecordingMinutes: Int?
    @State private var keyboardCoversPage = false
    @ScaledMetric(relativeTo: .subheadline) private var statusIndent: CGFloat = 22

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 900 && !dynamicTypeSize.isAccessibilitySize
                ScrollViewReader { proxy in
                    ScrollView {
                        page(wide: wide)
                            .padding(.horizontal, gutter)
                            .padding(.top, Space.xl)
                            .padding(.bottom, Space.xl)
                            .frame(maxWidth: Space.pageMaximum, alignment: .leading)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .accessibilityIdentifier("setup.scroll")
                    .onChange(of: jumpTarget) { _, target in
                        guard let target else { return }
                        jumpTarget = nil
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                            proxy.scrollTo(target, anchor: UnitPoint(x: 0, y: 0.08))
                        }
                        focus(on: target)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !dynamicTypeSize.isAccessibilitySize && !keyboardCoversPage { actionBar }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { focusedField = nil }
                }
            }
            .onSubmit(moveToNextField)
            .pageSurface()
            .onAppear { experimentalFormIsOpen = protocolFormIsStarted }
            // Again after the sheet, where deleting a session frees space.
            .task(id: showingSessions) { await updateFreeRecordingTime() }
            .onKeyboardCoverage { keyboardCoversPage = $0 }
            .onChange(of: appStore.lastStoreError) { _, error in
                if let error {
                    sheetRequest = nil
                    announce(error)
                }
            }
            .sheet(isPresented: $showingSessions) { sessionsSheet }
        }
    }

    private var gutter: CGFloat { sizeClass == .regular ? Space.gutterRegular : Space.gutterCompact }

    // MARK: Page

    @ViewBuilder
    private func page(wide: Bool) -> some View {
        if wide {
            HStack(alignment: .top, spacing: Space.xxxl) {
                VStack(alignment: .leading, spacing: Space.xl) {
                    header
                    notices
                    sections
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: Space.measure, alignment: .leading)
                Spacer(minLength: 0)
                preparation(collapses: false).frame(width: 320)
            }
        } else {
            VStack(alignment: .leading, spacing: Space.xl) {
                header
                notices
                preparation(collapses: true)
                sections
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Space.m) {
                        storeError
                        saveState
                        continueButton(fullWidth: true)
                    }
                }
            }
            .frame(maxWidth: Space.measure, alignment: .leading)
        }
    }

    private var header: some View {
        PageHeader(
            title: appStore.session.title.isEmpty ? "Sitzung ohne Titel" : appStore.session.title,
            summary: appStore.session.planSummaryDE
        ) {
            Button("Alle Sitzungen") { showingSessions = true }
                .buttonStyle(ActionButtonStyle(kind: sizeClass == .regular ? .secondary : .quiet))
                .accessibilityIdentifier("setup.sessions")
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageSection("Unterricht") {
                lessonFields
                DisclosureGroup("Standort, Analysefokus und Aufbewahrung") {
                    furtherDetails
                }
                .disclosureGroupStyle(DisclosureStyle())
                .accessibilityIdentifier("setup.additionalDetails")
            }
            PageSection(
                "Freigaben",
                note: "Welche Zwecke sind laut Einwilligungsdokument erlaubt? Die App hält Ihre Angaben fest, eine institutionelle Prüfung ersetzt sie nicht."
            ) {
                consentPanel
            }
            .id(SetupChecklist.Target.consent)
            PageSection("Modus") {
                modePanel
            }
            .id(SetupChecklist.Target.mode)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("setup.modeDetails")
        }
    }

    // MARK: Notices

    @ViewBuilder
    private var notices: some View {
        if !appStore.startupNotices.isEmpty {
            SetupNotice("Hinweise vom Start der App", kind: .neutral, details: appStore.startupNotices) {
                appStore.startupNotices = []
            }
        }
        listingNotice
        if let problem = appStore.journalProblemDE {
            SetupNotice(problem, kind: .attention)
        }
    }

    @ViewBuilder
    var listingNotice: some View {
        let problems = appStore.listingProblems
        if !problems.isEmpty {
            SetupNotice(
                problems.count == 1 ? "Eine Sitzung ist nicht lesbar" : "\(problems.count) Sitzungen sind nicht lesbar",
                kind: .attention,
                details: problems + (!appStore.unreadableItems.contains { $0.kind == .session } || showingSessions ? [] : ["Beschädigte Sitzungen können Sie unter „Alle Sitzungen“ löschen."])
            ) {
                appStore.dismissListingProblems()
            }
        }
    }

    @ViewBuilder
    var storeError: some View {
        if let error = appStore.lastStoreError {
            SetupNotice(error, kind: .fault) { appStore.lastStoreError = nil }
                .accessibilityIdentifier("setup.storeError")
        }
    }

    // MARK: Before the recording

    private func preparation(collapses: Bool) -> some View {
        let checklist = SetupChecklist(session: appStore.session, step: nextStep, freeMinutes: freeRecordingMinutes)
        let reason = nextStep.reasonDE
        let isCollapsed = collapses && checklist.isComplete && reason == nil && !consentIsOpen
        // After the recording only what is missing still matters.
        let items = reason == nil ? checklist.items : checklist.items.filter { $0.status == .missing }
        return VStack(alignment: .leading, spacing: 0) {
            if isCollapsed {
                StatusMark("Bereit für den Schritt Aufnahme", kind: .secured)
            } else {
                Text(reason == nil ? "Vor der Aufnahme" : "Nach der Aufnahme")
                    .font(Typeface.section)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, Space.m)
                if let reason {
                    panelRow { status(reason.title, kind: nextStep == .reflect ? .secured : .attention, detail: reason.detail) }
                }
                ForEach(items) { item in
                    panelRow { checklistItem(item) }
                }
                Rule()
            }
            modeLine(isCollapsed: isCollapsed)
        }
        .padding(isCollapsed ? Space.l : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.surface, in: RoundedRectangle(cornerRadius: Radius.panel))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setup.checklist")
    }

    private func panelRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.vertical, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rule() }
    }

    @ViewBuilder
    private func modeLine(isCollapsed: Bool) -> some View {
        if appStore.session.operatingMode == .experimentalResearch {
            StatusMark("Experimenteller Modus", kind: .hypothesis).padding(.top, Space.m)
        } else if !isCollapsed {
            Text("Standardmodus: Die App zeigt nur direkte Messwerte. Das Video bleibt auf diesem Gerät.")
                .font(Typeface.caption)
                .foregroundStyle(Ink.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Space.m)
        }
    }

    private func checklistItem(_ item: SetupChecklist.Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            status(item.titleDE, kind: item.status.markKind, detail: item.detailDE)
            if item.id == "consent", consentIsOpen {
                status("Änderungen noch nicht dokumentiert", kind: .attention, detail: nil).padding(.top, Space.s)
            }
            if item.status == .missing, let target = item.target {
                Button(target.actionDE) { jumpTarget = target }
                    .buttonStyle(ActionButtonStyle(kind: .quiet))
                    .padding(.leading, statusIndent)
                    .padding(.bottom, -Space.s)
                    .accessibilityIdentifier("setup.checklist.\(item.id)")
            }
        }
    }

    private func status(_ title: String, kind: StatusMark.Kind, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            StatusMark(title, kind: kind)
            if let detail {
                HyphenatedText(detail)
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, statusIndent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Action bar

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            storeError
            if sizeClass == .regular || verticalSizeClass == .compact {
                HStack(spacing: Space.l) {
                    saveState
                    Spacer(minLength: Space.m)
                    continueButton(fullWidth: false)
                }
            } else {
                saveState
                continueButton(fullWidth: true)
            }
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, Space.m)
        .frame(maxWidth: Space.pageMaximum)
        .frame(maxWidth: .infinity)
        .background(Ink.canvas)
        .overlay(alignment: .top) { Rule() }
    }

    private var saveState: some View {
        Group {
            if case .failed = appStore.saveState {
                // The message itself stands above, where it can be dismissed.
                StatusMark("Nicht gesichert", kind: .fault)
            } else {
                SaveStateMark(state: appStore.saveState)
            }
        }
        .accessibilityIdentifier("setup.saveState")
    }

    private func continueButton(fullWidth: Bool) -> some View {
        Button { proceed() } label: {
            HStack(spacing: Space.s) {
                if continuing { ProgressView().tint(Ink.onHuman) }
                Text(continuing ? "Sitzung wird gesichert …" : nextStep.actionDE)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: fullWidth))
        .disabled(continuing)
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityIdentifier("setup.saveAndContinue")
        // An alert, because a dialog on iPad would leave out the button to cancel.
        .alert("Freigaben sind noch nicht dokumentiert", isPresented: $askingAboutConsent) {
            if consentState == .pending {
                Button("Freigaben dokumentieren") {
                    if documentConsent() { proceed(asksAboutConsent: false) }
                }
            } else {
                Button("Freigaben ergänzen") { jumpTarget = .consent }
            }
            Button("Ohne Änderung fortfahren") { proceed(asksAboutConsent: false) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(consentQuestionDE)
        }
    }
}

private extension SetupChecklist.Status {
    var markKind: StatusMark.Kind {
        switch self {
        case .done: .secured
        case .missing: .attention
        case .later: .open
        }
    }
}

/// A message at the place it belongs to. Without `dismiss` it stays as long as its cause.
struct SetupNotice: View {
    let title: String
    let kind: StatusMark.Kind
    let details: [String]
    let dismiss: (() -> Void)?

    init(_ title: String, kind: StatusMark.Kind, details: [String] = [], dismiss: (() -> Void)? = nil) {
        self.title = title
        self.kind = kind
        self.details = details
        self.dismiss = dismiss
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xs) {
                StatusMark(title, kind: kind)
                ForEach(details, id: \.self) { detail in
                    Text(detail)
                        .font(Typeface.caption)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Ink.secondary)
                        .frame(minWidth: Space.target, minHeight: Space.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Meldung schließen: \(title)")
            }
        }
        .padding(.leading, Space.l)
        .padding(.trailing, dismiss == nil ? Space.l : 0)
        .background(Ink.surface, in: RoundedRectangle(cornerRadius: Radius.control))
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    SetupView()
        .environmentObject(AppStore())
        .environment(InterfaceState())
}
