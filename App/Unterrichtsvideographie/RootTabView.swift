import SessionCore
import SwiftUI

/// The three steps and the two pages to look things up. Capture takes the whole window.
struct RootTabView: View {
    @EnvironmentObject private var appStore: AppStore
    @EnvironmentObject private var liveStore: LiveStore
    @Environment(InterfaceState.self) private var interface
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var navigationIsLocked = false
    @State private var keyboardCoversPage = false

    var body: some View {
        @Bindable var interface = interface
        VStack(spacing: 0) {
            if interface.destination != .live {
                Masthead(selection: $interface.destination)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            // A take ends only through its own stop control, never through a tap on another area.
            if horizontalSizeClass != .regular && !navigationIsLocked && !keyboardCoversPage {
                DestinationBar(selection: $interface.destination)
                    .environment(\.colorScheme, interface.destination == .live ? .dark : systemColorScheme)
            }
        }
        .background(Ink.canvas.ignoresSafeArea())
        .foregroundStyle(Ink.primary)
        .tint(Ink.human)
        // Capture is always dark, including status bar, keyboard and menus.
        .preferredColorScheme(interface.destination == .live ? .dark : nil)
        .onKeyboardCoverage { keyboardCoversPage = $0 }
        .onChange(of: appStore.session.id, initial: true) { _, _ in interface.adopt(appStore.session) }
        .onReceive(
            liveStore.$isPreparingRecording
                .combineLatest(liveStore.$isStartingRecording, liveStore.$isRecording)
                .map { CaptureNavigationRule.isLocked(isPreparing: $0, isStarting: $1, isRecording: $2) }
                .removeDuplicates()
        ) { navigationIsLocked = $0 }
    }

    @Environment(\.colorScheme) private var systemColorScheme

    @ViewBuilder
    private var content: some View {
        switch interface.destination {
        // The reference pages need no session and stay reachable while sessions load or fail.
        case .learn: LearnRootView()
        case .info: AboutView()
        case .setup, .live, .reflect: sessionContent
        }
    }

    @ViewBuilder
    private var sessionContent: some View {
        switch appStore.bootstrapState {
        case .loading:
            ProgressView("Lokale Sitzungen werden geöffnet …")
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .accessibilityIdentifier("app.loadingSessions")
        case let .failed(message):
            ContentUnavailableView {
                Label("Sitzungen konnten nicht geöffnet werden", systemImage: "exclamationmark.triangle")
                    .font(Typeface.section)
            } description: {
                Text(message).font(Typeface.callout)
            } actions: {
                Button("Erneut versuchen") { Task { await appStore.bootstrap() } }
                    .buttonStyle(ActionButtonStyle(kind: .primary))
                    .accessibilityIdentifier("app.retryLoadingSessions")
            }
        case .ready:
            switch interface.destination {
            case .live:
                LiveGuidanceView(
                    onExit: { interface.destination = .setup },
                    onOpenReflection: { interface.destination = .reflect }
                )
            case .reflect:
                ReflectView(
                    onEditSession: { interface.destination = .setup },
                    isReflectionSelected: { interface.destination == .reflect }
                )
            default:
                SetupView(
                    onContinue: { interface.destination = .live },
                    onReflect: { interface.destination = .reflect }
                )
            }
        }
    }
}

#Preview {
    let appStore = AppStore()
    RootTabView()
        .environmentObject(appStore)
        .environmentObject(LiveStore(appStore: appStore))
        .environment(InterfaceState())
}

#Preview("Aufnahme, große Schrift", traits: .fixedLayout(width: 390, height: 844)) {
    let appStore = AppStore()
    RootTabView()
        .environmentObject(appStore)
        .environmentObject(LiveStore(appStore: appStore))
        .environment(InterfaceState(destination: .live))
        .environment(\.horizontalSizeClass, .compact)
        .dynamicTypeSize(.accessibility3)
}
