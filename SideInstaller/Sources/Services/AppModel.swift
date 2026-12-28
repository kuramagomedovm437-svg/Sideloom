import Combine
import Foundation
import SwiftUI
import UIKit

enum FakeSignInError: LocalizedError {
    case invalidEmail
    case invalidCode
    case invalidPassword

    var errorDescription: String? {
        switch self {
        case .invalidEmail:
            return "Введите корректный Apple ID (email)."
        case .invalidCode:
            return "Код должен состоять из 6 цифр."
        case .invalidPassword:
            return "Введите пароль."
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var selectedTab: AppTab = .install
    @Published var ipas: [IPAItem] = []
    @Published var apps: [ManagedApp] = []
    @Published var pairing: PairingFileInfo?
    @Published var installState: InstallState?
    @Published var accountEmail: String
    @Published var alertMessage: AlertMessage?
    @Published var isImportingIPA = false
    @Published var isProcessingAccount = false

    private let store = AppStateStore()
    private var pendingEmail = ""
    private let emailKey = "appleIDEmail"

    init() {
        let state = store.load()
        ipas = state.ipas
        apps = state.apps
        pairing = state.pairing
        accountEmail = UserDefaults.standard.string(forKey: emailKey) ?? ""
    }

    // MARK: - Persistence

    func save() {
        store.save(PersistedState(ipas: ipas, apps: apps, pairing: pairing))
    }

    private func reportError(_ title: String, _ error: Error) {
        alertMessage = AlertMessage(title: title, message: error.localizedDescription)
    }

    // MARK: - IPA library

    func importIPA(from url: URL) {
        guard !isImportingIPA else { return }
        isImportingIPA = true
        let store = self.store

        Task {
            defer { isImportingIPA = false }
            do {
                let item = try await Task.detached(priority: .userInitiated) {
                    try store.importIPA(from: url)
                }.value
                if let old = ipas.first(where: { $0.bundleIdentifier == item.bundleIdentifier }) {
                    store.deleteIPASource(named: old.storedFileName)
                    ipas.removeAll { $0.bundleIdentifier == item.bundleIdentifier }
                }
                ipas.insert(item, at: 0)
                save()
            } catch {
                reportError("Не удалось добавить IPA", error)
            }
        }
    }

    func removeIPA(_ item: IPAItem) {
        guard installState?.phase.isWorking != true else { return }
        store.deleteIPASource(named: item.storedFileName)
        ipas.removeAll { $0.id == item.id }
        save()
    }

    func ipaURL(for item: IPAItem) -> URL {
        store.ipaURL(for: item)
    }

    // MARK: - Pairing

    func importPairing(from url: URL) {
        do {
            pairing = try store.importPairing(from: url)
            save()
        } catch {
            reportError("Не удалось добавить pairing-файл", error)
        }
    }

    func removePairing() {
        if let pairing {
            store.deletePairing(named: pairing.storedName)
        }
        pairing = nil
        save()
    }

    // MARK: - Incoming files (Share Sheet / Files)

    func handleIncomingURL(_ url: URL) {
        guard url.isFileURL else { return }
        let name = url.lastPathComponent.lowercased()
        let fileExtension = url.pathExtension.lowercased()

        if fileExtension == "ipa" {
            importIPA(from: url)
        } else if name.contains("pairing") || fileExtension == "mobiledevicepairing" || fileExtension == "plist" {
            importPairing(from: url)
        }
    }

    // MARK: - Demo install / update

    func startInstall(_ item: IPAItem) {
        guard installState?.phase.isWorking != true else { return }
        installState = InstallState(
            ipa: item,
            progress: 0.02,
            phase: .preparing,
            message: "Проверяем архив и подпись"
        )

        Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            updateInstall(progress: 0.2, phase: .preparing, message: "Читаем параметры приложения")

            try? await Task.sleep(nanoseconds: 450_000_000)
            updateInstall(progress: 0.38, phase: .signing, message: "Подписываем IPA сертификатом")

            try? await Task.sleep(nanoseconds: 700_000_000)
            updateInstall(progress: 0.62, phase: .installing, message: "Передаём приложение на устройство")

            try? await Task.sleep(nanoseconds: 700_000_000)
            updateInstall(progress: 0.9, phase: .installing, message: "Устанавливаем и проверяем")

            try? await Task.sleep(nanoseconds: 700_000_000)
            updateInstall(progress: 1.0, phase: .done, message: "Демо-установка завершена")
            registerDemoApp(for: item)
        }
    }

    private func updateInstall(progress: Double, phase: InstallPhase, message: String) {
        guard var state = installState else { return }
        state.progress = min(max(progress, 0), 1)
        state.phase = phase
        state.message = message
        installState = state
    }

    private func registerDemoApp(for item: IPAItem) {
        let expiry = Calendar.current.date(byAdding: .day, value: 7, to: Date())
        if let index = apps.firstIndex(where: { $0.bundleIdentifier == item.bundleIdentifier }) {
            apps[index].name = item.name
            apps[index].version = item.version
            apps[index].installedAt = Date()
            apps[index].expiresAt = expiry
        } else {
            apps.insert(
                ManagedApp(
                    bundleIdentifier: item.bundleIdentifier,
                    name: item.name,
                    version: item.version,
                    installedAt: Date(),
                    expiresAt: expiry
                ),
                at: 0
            )
        }
        save()
    }

    func dismissInstall() {
        guard installState?.phase.isWorking != true else { return }
        installState = nil
    }

    // MARK: - Installed apps (demo data)

    func availableUpdate(for app: ManagedApp) -> IPAItem? {
        guard let candidate = ipas.first(where: { $0.bundleIdentifier == app.bundleIdentifier }) else {
            return nil
        }
        return candidate.version != app.version ? candidate : nil
    }

    func deleteApp(_ app: ManagedApp) {
        apps.removeAll { $0.id == app.id }
        save()
    }

    // MARK: - Account (demo flow)

    func requestTwoFactorCode(email: String) throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.contains("@"), trimmed.contains(".") else {
            throw FakeSignInError.invalidEmail
        }
        pendingEmail = trimmed
    }

    func verifyCode(_ code: String) async throws {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) else {
            throw FakeSignInError.invalidCode
        }
        isProcessingAccount = true
        try? await Task.sleep(nanoseconds: 600_000_000)
        isProcessingAccount = false
        accountEmail = pendingEmail
        UserDefaults.standard.set(accountEmail, forKey: emailKey)
    }

    func resetPendingSignIn() {
        pendingEmail = ""
        isProcessingAccount = false
    }

    func signOut() {
        accountEmail = ""
        pendingEmail = ""
        UserDefaults.standard.removeObject(forKey: emailKey)
    }
}
