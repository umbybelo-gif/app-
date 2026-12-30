import SwiftUI

@main
struct CiakApp: App {
    @State private var store: LibraryStore
    @State private var auth: AuthManager
    @State private var delivery: DeliveryManager
    @State private var portal: PortalManager
    @State private var device = DeviceCalendar()
    @State private var inbox: MessageInbox
    @State private var cover = LockCover()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // L'ordine conta: AuthManager cancella i segreti rimasti da un'installazione precedente
        // prima che DeliveryManager li legga.
        let store = LibraryStore()
        _store = State(initialValue: store)
        _auth = State(initialValue: AuthManager())
        _delivery = State(initialValue: DeliveryManager(store: store))
        _portal = State(initialValue: PortalManager(store: store))
        // Prima che l'app finisca di aprirsi, altrimenti l'avviso che l'ha aperta andrebbe perso.
        let inbox = MessageInbox()
        inbox.start()
        _inbox = State(initialValue: inbox)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(auth)
                .environment(delivery)
                .environment(portal)
                .environment(device)
                .environment(inbox)
                .onOpenURL { inbox.open($0) }
                // L'app vive al buio: è pensata per il set e per la sala montaggio.
                .preferredColorScheme(.dark)
                .tint(Ink.accent)
                .onChange(of: scenePhase) { _, phase in
                    auth.handleScenePhase(phase)
                    // Subito, prima che iOS fotografi lo schermo per il selettore delle app.
                    cover.update(auth)
                    if phase == .active { portal.sync(); device.refresh() }
                }
                .onChange(of: auth.phase) { _, _ in cover.update(auth) }
        }
    }
}

struct RootView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(AuthManager.self) private var auth

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()

            if auth.phase == .needsSetup {
                PasswordSetupView().transition(.opacity)
            } else if !auth.hasUnlocked {
                LockView().transition(.opacity)
            } else if store.isLoadBlocked {
                RecoveryView().transition(.opacity)
            } else {
                // Resta montata anche quando l'app si blocca: la copre `LockCover`.
                MainView().transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: auth.phase)
    }
}
