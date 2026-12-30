import SwiftUI
import UIKit

/// Copre l'app con una finestra a parte, sopra ogni foglio e ogni schermata.
/// Sotto non si smonta niente: dopo lo sblocco si riprende esattamente da dove si era.
@MainActor
final class LockCover {
    private var window: UIWindow?

    func update(_ auth: AuthManager) {
        guard auth.needsCover else { return hide() }
        if auth.phase == .locked {
            // La tastiera vive in una finestra più alta: resterebbe sopra la schermata di blocco.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState != .background }) ?? scenes.first else { return }

        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.overrideUserInterfaceStyle = .dark
        cover.accessibilityViewIsModal = true
        cover.rootViewController = UIHostingController(rootView: LockCoverView().environment(auth).tint(Ink.accent))
        cover.makeKeyAndVisible()
        window = cover
    }

    private func hide() {
        guard let cover = window else { return }
        let main = cover.windowScene?.windows.first { $0 !== cover && $0.windowLevel == .normal }
        cover.isHidden = true
        window = nil
        main?.makeKey()
    }
}

private struct LockCoverView: View {
    @Environment(AuthManager.self) private var auth

    var body: some View {
        if auth.phase == .locked { LockView() } else { PrivacyShield() }
    }
}
