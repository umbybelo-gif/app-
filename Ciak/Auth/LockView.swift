import Foundation
import SwiftUI

/// Schermata di sblocco: biometria se disponibile, altrimenti password.
struct LockView: View {
    @Environment(AuthManager.self) private var auth
    @State private var password = ""
    @State private var shake = 0
    @FocusState private var passwordFocused: Bool

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()

                VStack(alignment: .leading, spacing: 18) {
                    SlateBand(height: 76)
                    Text("Ciak").displayFont(84).foregroundStyle(Ink.text).padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer()

                VStack(spacing: 12) {
                    if auth.biometricsAvailable && auth.biometricsEnabled {
                        Button {
                            Task { await auth.unlockWithBiometrics() }
                        } label: {
                            Label("Sblocca con \(auth.biometryLabel)", systemImage: auth.biometryIcon)
                        }
                        .buttonStyle(AccentButtonStyle())
                    }

                    HStack(spacing: 10) {
                        SecureField("", text: $password,
                                    prompt: Text("Password").foregroundColor(Ink.faint))
                            .textContentType(.password)
                            .font(.system(size: 15))
                            .foregroundStyle(Ink.text)
                            .focused($passwordFocused)
                            .submitLabel(.go)
                            .onSubmit(attemptUnlock)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 14)
                            .card(radius: 14)

                        Button(action: attemptUnlock) {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(password.isEmpty ? Ink.faint : Ink.onTape)
                                .frame(width: 50, height: 50)
                                .background {
                                    Rectangle()
                                        .fill(password.isEmpty ? Ink.surface : Ink.text)
                                }
                        }
                        .disabled(password.isEmpty)
                    }
                    .offset(x: shakeOffset)

                    if let error = auth.errorMessage {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Ink.live)
                            .multilineTextAlignment(.center)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 28)

                Spacer()

                Text("I video escono solo se li invii tu")
                    .techFont(9)
                    .foregroundStyle(Ink.faint.opacity(0.7))
                    .padding(.bottom, 18)
            }
        }
        .animation(.snappy, value: auth.errorMessage)
        .task(id: auth.promptToken) {
            // Se sei appena uscito tu premendo il lucchetto, non ti riapro l'app in faccia.
            if auth.offersBiometricsOnAppear { await auth.unlockWithBiometrics() }
        }
    }

    /// Piccola oscillazione dopo una password sbagliata.
    private var shakeOffset: CGFloat {
        shake == 0 ? 0 : sin(CGFloat(shake) * .pi * 4) * 8
    }

    private func attemptUnlock() {
        if auth.unlock(withPassword: password) {
            password = ""
        } else {
            password = ""
            passwordFocused = true
            withAnimation(.easeInOut(duration: 0.4)) { shake += 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { shake = 0 }
        }
    }
}

/// Primo avvio: creazione della password dell'app.
struct PasswordSetupView: View {
    @Environment(AuthManager.self) private var auth
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        SlateBand(height: 60).padding(.horizontal, -28).padding(.bottom, 12)
                        Text("Proteggi l'archivio").displayFont(32).foregroundStyle(Ink.text)
                        Text("Scegli una password di almeno 6 caratteri. Aprirà l'app; se il tuo iPhone ha \(auth.biometricsAvailable ? auth.biometryLabel : "la biometria"), potrai usare anche quello.")
                            .font(.system(size: 13))
                            .foregroundStyle(Ink.dim)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 320)
                    }
                    .padding(.top, 70)

                    VStack(spacing: 10) {
                        SecureField("", text: $password,
                                    prompt: Text("Password").foregroundColor(Ink.faint))
                            .textContentType(.newPassword)
                            .padding(14)
                            .card(radius: 14)
                        SecureField("", text: $confirmation,
                                    prompt: Text("Ripeti la password").foregroundColor(Ink.faint))
                            .textContentType(.newPassword)
                            .padding(14)
                            .card(radius: 14)
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(Ink.text)

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Ink.live)
                            .multilineTextAlignment(.center)
                    }

                    Button("Continua") {
                        error = auth.createPassword(password, confirmation: confirmation)
                    }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(password.count < 6 || confirmation.isEmpty)
                    .opacity(password.count < 6 || confirmation.isEmpty ? 0.45 : 1)

                    Text("La password non viene salvata: sul portachiavi finisce solo la sua impronta crittografica. Se la dimentichi, l'unico modo per rientrare è reinstallare l'app, perdendo i video.")
                        .font(.system(size: 11))
                        .foregroundStyle(Ink.faint)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// Copre i contenuti nel selettore app.
struct PrivacyShield: View {
    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()
            SlateBand(height: 76)
        }
    }
}
