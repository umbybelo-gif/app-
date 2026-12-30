import Foundation
import LocalAuthentication
import Observation
import SwiftUI

@Observable
final class AuthManager {

    enum Phase: Equatable {
        case needsSetup      // primo avvio: bisogna scegliere una password
        case locked
        case unlocked
    }

    private(set) var phase: Phase = .needsSetup
    var isUnlocked: Bool { phase == .unlocked }

    /// Dal primo sblocco in poi le schermate restano aperte sotto il blocco, con ciò che si stava scrivendo.
    private(set) var hasUnlocked = false
    var needsCover: Bool { hasUnlocked && (phase == .locked || isObscured) }

    private func setUnlocked() {
        failedAttempts = 0
        errorMessage = nil
        offersBiometricsOnAppear = true
        hasUnlocked = true
        phase = .unlocked
    }

    /// Cambia a ogni rientro nell'app: è il momento di riproporre la biometria.
    private(set) var promptToken = 0
    /// La richiesta di Face ID rende l'app inattiva: non è un'uscita, e non se ne fanno due insieme.
    private var isAuthenticating = false

    /// Copre lo schermo quando l'app va in multitasking, per non mostrare i video nell'anteprima.
    var isObscured = false
    var errorMessage: String?
    private(set) var failedAttempts = 0

    /// Tipo di biometria disponibile sul dispositivo (Face ID / Touch ID).
    private(set) var biometryType: LABiometryType = .none

    private(set) var biometricsEnabled: Bool

    /// Dopo quanti secondi in background l'app si richiude a chiave. 0 = subito.
    private(set) var autoLockSeconds: Int

    func setBiometricsEnabled(_ enabled: Bool) {
        biometricsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Keys.biometricsEnabled)
    }

    func setAutoLockSeconds(_ seconds: Int) {
        autoLockSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: Keys.autoLock)
    }

    private var backgroundedAt: Date?

    /// Dopo un blocco richiesto a mano non si propone subito la biometria:
    /// il riconoscimento sarebbe immediato e il blocco sembrerebbe non funzionare.
    private(set) var offersBiometricsOnAppear = true
    private static let credentialAccount = "app-password"

    private enum Keys {
        static let biometricsEnabled = "auth.biometricsEnabled"
        static let installed = "app.installed"
        static let autoLock = "auth.autoLockSeconds"
    }

    init() {
        let defaults = UserDefaults.standard
        biometricsEnabled = defaults.object(forKey: Keys.biometricsEnabled) as? Bool ?? true
        autoLockSeconds = defaults.object(forKey: Keys.autoLock) as? Int ?? 0

        forgetSecretsAfterReinstall()
        refreshBiometryType()
        phase = hasCredential ? .locked : .needsSetup
    }

    /// Il portachiavi sopravvive alla disinstallazione: senza questo, dopo una reinstallazione
    /// l'app chiederebbe ancora la vecchia password. Se invece ci sono già dati, è un aggiornamento.
    private func forgetSecretsAfterReinstall() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Keys.installed) else { return }
        let fm = FileManager.default
        let hasData = fm.fileExists(atPath: LibraryStore.libraryFile.path)
            || !((try? fm.contentsOfDirectory(atPath: LibraryStore.mediaDirectory.path)) ?? []).isEmpty
        if !hasData {
            for account in [Self.credentialAccount, GoogleAuth.refreshAccount, DeliveryManager.telegramAccount,
                            PortalManager.sessionAccount] {
                Keychain.delete(account: account)
            }
        }
        defaults.set(true, forKey: Keys.installed)
    }

    // MARK: Stato credenziale

    var hasCredential: Bool { storedCredential != nil }

    private var storedCredential: StoredCredential? {
        guard let data = Keychain.get(account: Self.credentialAccount) else { return nil }
        return try? JSONDecoder().decode(StoredCredential.self, from: data)
    }

    private func store(_ credential: StoredCredential) {
        guard let data = try? JSONEncoder().encode(credential) else { return }
        Keychain.set(data, account: Self.credentialAccount)
    }

    private func refreshBiometryType() {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            biometryType = context.biometryType
        } else {
            biometryType = .none
        }
    }

    var biometryLabel: String {
        switch biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Biometria"
        }
    }

    var biometryIcon: String {
        switch biometryType {
        case .faceID, .opticID: return "faceid"
        case .touchID: return "touchid"
        default: return "lock.fill"
        }
    }

    var biometricsAvailable: Bool { biometryType != .none }

    // MARK: Configurazione iniziale

    /// Restituisce nil se ok, altrimenti il motivo del rifiuto.
    func createPassword(_ password: String, confirmation: String) -> String? {
        guard password.count >= 6 else { return "La password deve avere almeno 6 caratteri." }
        guard password == confirmation else { return "Le due password non coincidono." }
        store(PasswordHasher.makeCredential(password: password))
        setUnlocked()
        return nil
    }

    func changePassword(current: String, new: String, confirmation: String) -> String? {
        guard let credential = storedCredential else { return "Nessuna password impostata." }
        guard PasswordHasher.verify(password: current, against: credential) else {
            return "Password attuale errata."
        }
        guard new.count >= 6 else { return "La nuova password deve avere almeno 6 caratteri." }
        guard new == confirmation else { return "Le due password non coincidono." }
        store(PasswordHasher.makeCredential(password: new))
        return nil
    }

    // MARK: Area riservata

    /// I pagamenti chiedono una conferma in più, anche con l'app già aperta.
    /// Si richiudono quando nessuna di quelle schermate è più visibile. Uscendo dall'app restano
    /// sotto il blocco, che chiede le stesse credenziali: una volta sola, non due.
    private(set) var isPrivateOpen = false
    @ObservationIgnored private var visibleGates = 0

    func gateAppeared() { visibleGates += 1 }

    @MainActor
    func gateDisappeared() {
        visibleGates = max(visibleGates - 1, 0)
        guard visibleGates == 0 else { return }
        Task { @MainActor in
            // Passando da una schermata riservata all'altra, per un attimo può non essercene nessuna.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if visibleGates == 0 { isPrivateOpen = false }
        }
    }

    func openPrivate(password: String) -> Bool {
        guard let credential = storedCredential,
              PasswordHasher.verify(password: password, against: credential) else { return false }
        isPrivateOpen = true
        return true
    }

    @MainActor
    func openPrivateWithBiometrics() async {
        guard biometricsEnabled, biometricsAvailable, isUnlocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        context.localizedCancelTitle = "Usa la password"
        let ok = try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                   localizedReason: "Apri l'area riservata")
        if ok == true { isPrivateOpen = true }
    }

    // MARK: Sblocco

    @discardableResult
    func unlock(withPassword password: String) -> Bool {
        guard let credential = storedCredential else { return false }
        if PasswordHasher.verify(password: password, against: credential) {
            setUnlocked()
            return true
        }
        failedAttempts += 1
        errorMessage = "Password errata. Tentativi falliti: \(failedAttempts)."
        return false
    }

    @MainActor
    func unlockWithBiometrics() async {
        guard biometricsEnabled, biometricsAvailable, phase == .locked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        context.localizedCancelTitle = "Usa la password"
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                      localizedReason: "Sblocca il tuo archivio video")
            if ok { setUnlocked() }
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .userFallback, .systemCancel, .appCancel:
                break // l'utente userà la password: nessun messaggio d'errore
            case .biometryLockout:
                errorMessage = "\(biometryLabel) bloccato. Inserisci la password."
            default:
                errorMessage = error.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func lock(manual: Bool = false) {
        guard hasCredential else { return }
        phase = .locked
        errorMessage = nil
        offersBiometricsOnAppear = !manual
    }

    // MARK: Blocco automatico

    func handleScenePhase(_ newPhase: ScenePhase) {
        switch newPhase {
        case .active:
            isObscured = false
            if let since = backgroundedAt {
                let elapsed = Date().timeIntervalSince(since)
                // Con l'area riservata aperta si blocca sempre, qualunque sia l'attesa scelta.
                if isUnlocked && (elapsed >= Double(autoLockSeconds) || isPrivateOpen) { lock() }
                promptToken += 1
            }
            backgroundedAt = nil
        case .inactive:
            isObscured = isUnlocked && !isAuthenticating
        case .background:
            isObscured = isUnlocked
            // Tornando da fuori l'app la biometria torna a proporsi da sola.
            offersBiometricsOnAppear = true
            if backgroundedAt == nil { backgroundedAt = Date() }
        @unknown default:
            break
        }
    }

    /// Non si blocca mentre è in corso una registrazione: si perderebbe la ripresa.
    func suspendAutoLock(_ suspended: Bool) {
        if suspended { backgroundedAt = nil }
    }
}
