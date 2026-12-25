import SwiftUI
import UIKit

/// Covers the whole scene while the app is not active, so that neither the app switcher nor someone
/// looking on sees classroom content. A separate window, because sheets, dialogs and system pickers
/// are drawn above every view of the main window.
@MainActor
final class PrivacyShield {
    private var windows: [ObjectIdentifier: UIWindow] = [:]
    private var observers: [any NSObjectProtocol] = []

    init(center: NotificationCenter = .default) {
        // Scene notifications arrive before the system takes its snapshot; SwiftUI's scene phase may lag.
        observe(UIScene.willDeactivateNotification, in: center) { [weak self] in self?.cover($0) }
        observe(UIScene.didEnterBackgroundNotification, in: center) { [weak self] in self?.cover($0) }
        observe(UIScene.didActivateNotification, in: center) { [weak self] in self?.uncover($0) }
        observe(UIScene.didDisconnectNotification, in: center) { [weak self] in self?.uncover($0) }
    }

    private func observe(
        _ name: Notification.Name, in center: NotificationCenter, perform: @escaping @MainActor @Sendable (UIWindowScene) -> Void
    ) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { notification in
            // UIKit posts scene notifications on the main thread.
            nonisolated(unsafe) let object = notification.object
            MainActor.assumeIsolated {
                if let scene = object as? UIWindowScene { perform(scene) }
            }
        })
    }

    private func cover(_ scene: UIWindowScene) {
        guard windows[ObjectIdentifier(scene)] == nil else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: PrivacyCover())
        window.isHidden = false
        windows[ObjectIdentifier(scene)] = window
    }

    private func uncover(_ scene: UIWindowScene) {
        windows.removeValue(forKey: ObjectIdentifier(scene))?.isHidden = true
    }
}

private struct PrivacyCover: View {
    var body: some View {
        VStack(spacing: Space.m) {
            BrandMark()
                .fill(Ink.human)
                .frame(width: 44 * BrandMark.aspectRatio, height: 44)
            Text("Inhalte geschützt").font(Typeface.heading).foregroundStyle(Ink.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.canvas.ignoresSafeArea())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Inhalte geschützt, solange die App nicht aktiv ist")
        .accessibilityIdentifier("app.privacyCover")
        .accessibilityAddTraits(.isModal)
    }
}
