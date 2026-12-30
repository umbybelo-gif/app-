import SwiftUI

/// Mostra il contenuto solo dopo Face ID o password, anche se l'app è già aperta.
/// La schermata chiusa non dice cosa contiene: potresti averla aperta davanti a qualcuno.
struct PrivateGate<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(AuthManager.self) private var auth
    @State private var password = ""
    @State private var isWrong = false

    var body: some View {
        if auth.isPrivateOpen {
            content()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Area riservata").displayFont(44).foregroundStyle(Ink.text)
                    if auth.biometricsAvailable && auth.biometricsEnabled {
                        Button("Apri con \(auth.biometryLabel)") { Task { await auth.openPrivateWithBiometrics() } }
                            .buttonStyle(AccentButtonStyle())
                    }
                    SecureField("", text: $password, prompt: Text("Password dell'app").foregroundColor(Ink.dim))
                        .font(.system(size: 17)).foregroundStyle(Ink.text)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit(open)
                        .padding(15)
                        .background(Ink.surface)
                    Button("Apri con la password", action: open).buttonStyle(OutlineButtonStyle())
                        .disabled(password.isEmpty)
                    if isWrong { Text("Password errata.").font(.system(size: 15)).foregroundStyle(Ink.live) }
                }
                .padding(20)
            }
            .screen()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .task { await auth.openPrivateWithBiometrics() }
        }
    }

    private func open() {
        isWrong = !auth.openPrivate(password: password)
        password = ""
    }
}
