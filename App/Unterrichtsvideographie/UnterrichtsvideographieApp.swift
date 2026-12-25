import SwiftUI

/// App entry point for Videographr, a local Unterrichtsvideographie alpha.
///
/// Owns one durable `AppStore`, one transient `LiveStore` and the unsaved `InterfaceState`.
@main
struct UnterrichtsvideographieApp: App {
    /// Shared session/store graph for all tabs (MainActor).
    @StateObject private var appStore: AppStore
    @StateObject private var liveStore: LiveStore
    /// Outlives the lock, which removes the view tree.
    @State private var interface = InterfaceState()
    @StateObject private var operatorAccess = OperatorAccessController()
    private let privacyShield = PrivacyShield()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let appStore = AppStore()
        _appStore = StateObject(wrappedValue: appStore)
        _liveStore = StateObject(wrappedValue: LiveStore(appStore: appStore))
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if operatorAccess.isUnlocked {
                    RootTabView()
                        .environmentObject(appStore)
                        .environmentObject(liveStore)
                        .environment(interface)
                } else {
                    OperatorAccessGate(
                        message: operatorAccess.message,
                        authenticate: operatorAccess.authenticate
                    )
                }
            }
            .onChange(of: scenePhase) { _, nextPhase in
                if nextPhase == .active {
                    appStore.sceneIsInBackground = false
                    operatorAccess.authenticateOnActivation()
                    Task { await appStore.sceneDidBecomeActive() }
                } else if nextPhase == .background {
                    operatorAccess.lock()
                    appStore.sceneIsInBackground = true
                    // Locking removes the view that would have received the result.
                    Task { await appStore.closeExportWithoutOutcome() }
                }
                if nextPhase == .inactive || nextPhase == .background {
                    Task {
                        _ = await appStore.flushPendingChanges()
                    }
                }
            }
            .task {
                if scenePhase == .active { operatorAccess.authenticateOnActivation() }
            }
        }
    }
}

private struct OperatorAccessGate: View {
    let message: String?
    let authenticate: () -> Void

    var body: some View {
        GeometryReader { geometry in
            // Scrolls, because at large text sizes the button would otherwise leave the screen.
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    BrandLockup()
                    Text("Sitzungen sind gesperrt")
                        .font(Typeface.title)
                        .accessibilityAddTraits(.isHeader)
                    Text("Aufnahmen, Freigaben und Notizen liegen nur auf diesem Gerät. Öffnen kann sie, wer das Gerät entsperren darf.")
                        .font(Typeface.body)
                        .foregroundStyle(Ink.secondary)
                    if let message {
                        StatusMark(message, kind: .neutral)
                            .accessibilityIdentifier("app.accessMessage")
                    }
                    Button("Entsperren", action: authenticate)
                        .buttonStyle(ActionButtonStyle(kind: .primary))
                        .accessibilityIdentifier("app.authenticate")
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(Space.xxl)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .foregroundStyle(Ink.primary)
        .tint(Ink.human)
        .pageSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app.accessGate")
    }
}
