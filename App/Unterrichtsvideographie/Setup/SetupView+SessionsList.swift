import SessionCore
import SwiftUI

extension SetupView {
    var filteredSessions: [CaptureSession] {
        let query = sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return appStore.allSessions }
        return appStore.allSessions.filter { session in
            [session.title, session.purpose.titleDE, session.context.lessonDE]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var sessionsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    storeError
                    listingNotice
                    Button {
                        sheetRequest = .create
                        appStore.newSession()
                    } label: {
                        Label("Neue Sitzung anlegen", systemImage: "plus")
                    }
                    .buttonStyle(ActionButtonStyle(kind: .primary))
                    .disabled(sheetRequest != nil)
                    .accessibilityIdentifier("setup.newSession")

                    if appStore.allSessions.isEmpty {
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text("Noch keine gespeicherten Sitzungen")
                                .font(Typeface.section)
                            Text("Legen Sie eine Sitzung an. Sie bleibt auf diesem Gerät; ein Video können Sie auch später zur Reflexion importieren.")
                                .font(Typeface.callout)
                                .foregroundStyle(Ink.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        savedSessions
                    }
                    unreadableItems
                }
                .padding(.horizontal, Space.gutterCompact)
                .padding(.vertical, Space.xl)
                .frame(maxWidth: Space.measure, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Sitzungen auf diesem Gerät")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { showingSessions = false }
                }
            }
            .pageSurface()
            .onAppear { sheetRequest = nil }
            .onChange(of: appStore.session.id) { previous, current in
                switch sheetRequest {
                case .create where current != previous, .open(current): showingSessions = false
                default: break
                }
            }
            .onChange(of: appStore.allSessions.map(\.id)) { previous, current in
                if current.count < previous.count { announce("Sitzung gelöscht") }
            }
            .alert(
                "Sitzung löschen?",
                isPresented: Binding(
                    get: { sessionPendingDeletion != nil },
                    set: { if !$0 { sessionPendingDeletion = nil } }
                ),
                presenting: sessionPendingDeletion
            ) { selected in
                Button("Unwiderruflich löschen", role: .destructive) {
                    appStore.deleteSessionAndMedia(selected.id)
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { selected in
                Text(SessionRowSummary(session: selected).deletionDE)
            }
            .alert(
                "\(unreadableItemPendingDeletion?.titleDE ?? "") löschen?",
                isPresented: Binding(
                    get: { unreadableItemPendingDeletion != nil },
                    set: { if !$0 { unreadableItemPendingDeletion = nil } }
                ),
                presenting: unreadableItemPendingDeletion
            ) { item in
                Button("Unwiderruflich löschen", role: .destructive) { appStore.deleteUnreadableItem(item) }
                Button("Abbrechen", role: .cancel) {}
            } message: { item in
                Text(item.deletionDE)
            }
        }
    }

    private var savedSessions: some View {
        let sessions = filteredSessions, total = appStore.allSessions.count
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Ink.tertiary)
                    .accessibilityHidden(true)
                TextField("Titel, Fach, Klasse oder Zweck", text: $sessionSearchQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused($focusedField, equals: .sessionSearch)
                    .accessibilityLabel("Sitzungen suchen")
                    .accessibilityIdentifier("setup.sessions.search")
            }
            .fieldInput()

            FieldLabel(
                sessions.count == total
                    ? "\(total) \(total == 1 ? "Sitzung" : "Sitzungen")"
                    : "\(sessions.count) von \(total) Sitzungen"
            )
            .padding(.top, Space.s)

            if sessions.isEmpty {
                Text("Keine Sitzung passt zu „\(sessionSearchQuery)“.")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .padding(.vertical, Space.l)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Rule()
                    ForEach(sessions) { session in
                        sessionRow(session)
                        Rule()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var unreadableItems: some View {
        if !appStore.unreadableItems.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                FieldLabel("Nicht lesbar")
                Text("Diese Dateien kann die App nicht öffnen. Sie bleiben auf dem Gerät, bis Sie sie löschen.")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    ForEach(appStore.unreadableItems) { item in
                        HStack(alignment: .top, spacing: Space.s) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                StatusMark(item.titleDE, kind: .attention)
                                Text(item.detailDE)
                                    .font(Typeface.callout)
                                    .foregroundStyle(Ink.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                            deleteButton("\(item.titleDE), \(item.detailDE), löschen") { unreadableItemPendingDeletion = item }
                        }
                        .padding(.vertical, Space.m)
                        Rule()
                    }
                }
            }
            .accessibilityIdentifier("setup.unreadableItems")
        }
    }

    private func deleteButton(_ spoken: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(Typeface.body)
                .foregroundStyle(Ink.secondary)
                .frame(minWidth: Space.target, minHeight: Space.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }

    private func open(_ session: CaptureSession) {
        guard session.id != appStore.session.id else {
            showingSessions = false
            return
        }
        sheetRequest = .open(session.id)
        appStore.select(session.id)
    }

    private func sessionRow(_ session: CaptureSession) -> some View {
        let isOpen = session.id == appStore.session.id
        let summary = SessionRowSummary(session: session)
        return HStack(alignment: .top, spacing: Space.s) {
            Button { open(session) } label: {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) { rowTitle(summary, isOpen: isOpen) }
                        VStack(alignment: .leading, spacing: Space.xxs) { rowTitle(summary, isOpen: isOpen) }
                    }
                    Text([summary.dateDE, summary.lessonDE].compactMap { $0 }.joined(separator: ", "))
                        .font(Typeface.callout)
                        .foregroundStyle(Ink.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.l) { rowContent(summary) }
                        VStack(alignment: .leading, spacing: Space.xxs) { rowContent(summary) }
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Space.m)
                .padding(.leading, isOpen ? Space.m : 0)
                .overlay(alignment: .leading) {
                    if isOpen { Rectangle().fill(Ink.human).frame(width: 3) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(sheetRequest != nil)
            .accessibilityLabel(summary.spokenDE)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .accessibilityIdentifier("setup.session.\(session.id.uuidString)")

            deleteButton("Sitzung „\(summary.titleDE)“ vom \(summary.dateDE) löschen") { sessionPendingDeletion = session }
                .padding(.top, Space.xs)
        }
    }

    @ViewBuilder
    private func rowTitle(_ summary: SessionRowSummary, isOpen: Bool) -> some View {
        Text(summary.titleDE)
            .font(Typeface.heading)
            .foregroundStyle(Ink.primary)
        if isOpen {
            Text("Geöffnet")
                .font(Typeface.labelSmall)
                .foregroundStyle(Ink.human)
        }
    }

    @ViewBuilder
    private func rowContent(_ summary: SessionRowSummary) -> some View {
        StatusMark(summary.recordingDE, kind: summary.hasRecording ? .secured : .open)
        Text(summary.notesDE)
            .font(Typeface.callout)
            .foregroundStyle(Ink.secondary)
    }
}
