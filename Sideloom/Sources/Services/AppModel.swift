import Foundation
import UIKit

@MainActor
final class AppModel: ObservableObject {
    @Published var selectedTab: AppTab = .install
    @Published var ipas: [IPAItem] = []
    @Published var apps: [ManagedApp] = []
    @Published var isImportingIPA = false
    @Published var installState: InstallState?
    @Published var alertMessage: AlertMessage?

    // Локальный помощник на ПК
    @Published var helperURL: String {
        didSet { UserDefaults.standard.set(helperURL, forKey: Self.helperURLKey) }
    }
    @Published var helperStatus: HelperStatus?
    @Published var helperMessage: String?
    @Published var isCheckingHelper = false
    @Published var wireGuardServerConfigPath: String?

    // Apple ID
    @Published var accountEmail: String
    @Published var hasSavedPassword: Bool

    // Пользовательские сертификаты
    @Published var certificates: [SigningCertificate] = []
    @Published var profiles: [ProvisioningProfileInfo] = []
    @Published var selectedCertificateID: UUID? {
        didSet { UserDefaults.standard.set(selectedCertificateID?.uuidString, forKey: Self.certKey) }
    }
    @Published var selectedProfileID: UUID? {
        didSet { UserDefaults.standard.set(selectedProfileID?.uuidString, forKey: Self.profileKey) }
    }
    @Published var signingMode: SigningMode = .appleID {
        didSet { UserDefaults.standard.set(signingMode.rawValue, forKey: Self.signingModeKey) }
    }

    // Сканер установленных приложений
    @Published var scanResult: ScanResult?
    @Published var isScanning = false
    @Published var scanMessage: String?

    private let store = AppStateStore()
    private let certificateStore = CertificateStore()
    private var installTask: Task<Void, Never>?
    private let emailKey = "accountEmail"
    private static let helperURLKey = "helperURL"
    private static let certKey = "selectedCertificateID"
    private static let profileKey = "selectedProfileID"
    private static let signingModeKey = "signingMode"

    init() {
        let state = store.load()
        ipas = state.ipas
        apps = state.apps
        helperURL = UserDefaults.standard.string(forKey: Self.helperURLKey) ?? ""
        accountEmail = UserDefaults.standard.string(forKey: "accountEmail") ?? ""
        hasSavedPassword = KeychainStore.readPassword() != nil

        let certificateSnapshot = certificateStore.load()
        certificates = certificateSnapshot.certificates
        profiles = certificateSnapshot.profiles
        selectedCertificateID = UserDefaults.standard.string(forKey: Self.certKey).flatMap(UUID.init(uuidString:))
        selectedProfileID = UserDefaults.standard.string(forKey: Self.profileKey).flatMap(UUID.init(uuidString:))
        if let rawMode = UserDefaults.standard.string(forKey: Self.signingModeKey),
           let mode = SigningMode(rawValue: rawMode) {
            signingMode = mode
        }
    }

    // MARK: - Сохранение и библиотека

    func save() {
        store.save(PersistedState(ipas: ipas, apps: apps))
    }

    func importIPA(from url: URL) {
        guard !isImportingIPA else { return }
        isImportingIPA = true
        defer { isImportingIPA = false }

        do {
            let item = try store.importIPA(from: url)
            guard !ipas.contains(where: { $0.storedFileName == item.storedFileName }) else { return }
            ipas.insert(item, at: 0)
            save()
        } catch {
            alertMessage = AlertMessage(
                title: "Не удалось добавить IPA",
                message: error.localizedDescription
            )
        }
    }

    /// Открытие IPA из «Файлов» или другого приложения через системный обработчик документов.
    func handleIncomingURL(_ url: URL) {
        guard url.isFileURL else { return }
        importIPA(from: url)
        selectedTab = .install
    }

    func removeIPA(_ item: IPAItem) {
        ipas.removeAll { $0.id == item.id }
        store.deleteIPASource(named: item.storedFileName)
        save()
    }

    func ipaURL(for item: IPAItem) -> URL {
        store.ipaURL(for: item)
    }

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

    // MARK: - Аккаунт

    /// Сохраняет Apple ID. Если пароль не передан, используется ранее сохранённый в Keychain.
    func saveCredentials(email: String, password: String?) throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.contains("@"), trimmed.contains(".") else {
            throw CredentialError.invalidEmail
        }
        if let password, !password.isEmpty {
            try KeychainStore.savePassword(password)
            hasSavedPassword = true
        }
        guard hasSavedPassword, KeychainStore.readPassword() != nil else {
            throw CredentialError.emptyPassword
        }
        accountEmail = trimmed
        UserDefaults.standard.set(trimmed, forKey: emailKey)
    }

    func signOut() {
        accountEmail = ""
        hasSavedPassword = false
        UserDefaults.standard.removeObject(forKey: emailKey)
        KeychainStore.deletePassword()
    }

    // MARK: - Сертификаты и профили

    var activeCertificate: SigningCertificate? {
        guard let id = selectedCertificateID else { return nil }
        return certificates.first { $0.id == id }
    }

    var activeProfile: ProvisioningProfileInfo? {
        guard let id = selectedProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    var isCustomSigningReady: Bool {
        activeCertificate != nil && activeProfile != nil
    }

    @discardableResult
    func importCertificate(from url: URL, password: String) -> Bool {
        do {
            let item = try certificateStore.importP12(from: url, password: password)
            certificates.append(item)
            saveCertificates()
            selectedCertificateID = item.id
            signingMode = .certificate
            return true
        } catch {
            alertMessage = AlertMessage(
                title: "Не удалось импортировать сертификат",
                message: error.localizedDescription
            )
            return false
        }
    }

    @discardableResult
    func importProfile(from url: URL) -> Bool {
        do {
            let item = try certificateStore.importProfile(from: url)
            profiles.append(item)
            saveCertificates()
            selectedProfileID = item.id
            return true
        } catch {
            alertMessage = AlertMessage(
                title: "Не удалось импортировать профиль",
                message: error.localizedDescription
            )
            return false
        }
    }

    func selectCertificate(_ item: SigningCertificate) {
        selectedCertificateID = item.id
    }

    func selectProfile(_ item: ProvisioningProfileInfo) {
        selectedProfileID = item.id
    }

    func removeCertificate(_ item: SigningCertificate) {
        certificates.removeAll { $0.id == item.id }
        certificateStore.deleteCertificate(item)
        if selectedCertificateID == item.id {
            selectedCertificateID = certificates.first?.id
        }
        saveCertificates()
    }

    func removeProfile(_ item: ProvisioningProfileInfo) {
        profiles.removeAll { $0.id == item.id }
        certificateStore.deleteProfile(item)
        if selectedProfileID == item.id {
            selectedProfileID = profiles.first?.id
        }
        saveCertificates()
    }

    func certificateFileURL(for item: SigningCertificate) -> URL {
        certificateStore.fileURL(for: item.storedFileName)
    }

    func profileFileURL(for item: ProvisioningProfileInfo) -> URL {
        certificateStore.fileURL(for: item.storedFileName)
    }

    private func saveCertificates() {
        certificateStore.save(
            CertificateSnapshot(certificates: certificates, profiles: profiles)
        )
    }

    // MARK: - Сканер приложений

    func scanInstalledApps() {
        guard !isScanning else { return }
        isScanning = true
        scanMessage = nil
        let result = InstalledAppsScanner.scan()
        scanResult = result
        isScanning = false
        if result.restricted {
            scanMessage = "iOS не разрешила приложению получить список установленных программ. Проверьте, что Sideloom установлен и запущен на iPhone (не в симуляторе)."
        }
    }

    // MARK: - Помощник

    var helperBaseURL: URL? {
        HelperClient.normalizeBaseURL(helperURL)
    }

    func checkHelper() async {
        guard let base = helperBaseURL else {
            helperStatus = nil
            helperMessage = "Укажите адрес помощника, например http://192.168.1.50:8787"
            return
        }
        isCheckingHelper = true
        defer { isCheckingHelper = false }
        do {
            let status = try await HelperClient.status(base: base)
            helperStatus = status
            if let device = status.device {
                helperMessage = "Помощник на связи • iPhone «\(device.name)» (iOS \(device.version))"
            } else {
                helperMessage = "Помощник на связи, но iPhone не виден. Подключите его по USB и откройте доступ к устройству."
            }
        } catch {
            helperStatus = nil
            helperMessage = "Нет связи: \(error.localizedDescription)"
        }
    }

    /// Регистрирует телефон как WireGuard-пир и возвращает готовый текст Sideloom.conf.
    func prepareWireGuardConfig() async -> String? {
        guard let base = helperBaseURL else {
            alertMessage = AlertMessage(
                title: "Не указан адрес помощника",
                message: "Сначала укажите адрес Sideloom Helper на ПК и проверьте подключение."
            )
            return nil
        }
        do {
            let identity = try WireGuardIdentity.loadOrCreate()
            let info = try await HelperClient.registerWireGuard(
                base: base,
                publicKey: identity.publicKeyBase64,
                presharedKey: identity.presharedKeyBase64,
                deviceName: UIDevice.current.name
            )
            wireGuardServerConfigPath = info.serverConfigPath
            if var status = helperStatus {
                status = HelperStatus(
                    name: status.name,
                    version: status.version,
                    device: status.device,
                    wireguard: info
                )
                helperStatus = status
            }
            return WireGuardConfig.makeClientConfig(
                identity: identity,
                serverPublicKey: info.serverPublicKey,
                endpoint: info.endpoint
            )
        } catch {
            alertMessage = AlertMessage(
                title: "Не удалось подготовить WireGuard",
                message: error.localizedDescription
            )
            return nil
        }
    }

    // MARK: - Установка через помощника

    func startInstall(_ item: IPAItem) {
        guard installState?.phase.isWorking != true else { return }
        guard let base = helperBaseURL else {
            alertMessage = AlertMessage(
                title: "Не указан адрес помощника",
                message: "Откройте «Настройки», укажите адрес Sideloom Helper на компьютере и проверьте подключение."
            )
            return
        }
        let fileURL = ipaURL(for: item)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            alertMessage = AlertMessage(
                title: "Файл IPA не найден",
                message: "Удалите запись из библиотеки и добавьте IPA заново."
            )
            return
        }

        if signingMode == .certificate {
            guard let certificate = activeCertificate,
                  let profile = activeProfile,
                  let password = KeychainStore.readP12Password(id: certificate.id) else {
                alertMessage = AlertMessage(
                    title: "Нужны сертификат и профиль",
                    message: "Откройте «Настройки» → «Сертификаты и профили», импортируйте .p12 с паролем и .mobileprovision и выберите оба файла."
                )
                return
            }
            let p12URL = certificateFileURL(for: certificate)
            let profileURL = profileFileURL(for: profile)
            guard FileManager.default.fileExists(atPath: p12URL.path),
                  FileManager.default.fileExists(atPath: profileURL.path) else {
                alertMessage = AlertMessage(
                    title: "Файлы сертификата не найдены",
                    message: "Импортируйте .p12 и .mobileprovision заново."
                )
                return
            }

            installState = InstallState(
                ipa: item,
                jobID: nil,
                progress: 0.02,
                phase: .signing,
                message: "Подписываем IPA на устройстве…"
            )
            installTask?.cancel()
            installTask = Task { [weak self] in
                await self?.runCertificateInstall(
                    item: item,
                    fileURL: fileURL,
                    base: base,
                    certificate: certificate,
                    p12URL: p12URL,
                    password: password,
                    profile: profile,
                    profileURL: profileURL
                )
            }
            return
        }

        let email = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, let password = KeychainStore.readPassword(), !password.isEmpty else {
            alertMessage = AlertMessage(
                title: "Нужен Apple ID",
                message: "Откройте вкладку «Аккаунт» и сохраните Apple ID и пароль. Они нужны помощнику, чтобы подписать IPA."
            )
            return
        }

        installState = InstallState(
            ipa: item,
            jobID: nil,
            progress: 0.01,
            phase: .preparing,
            message: "Отправляем IPA на компьютер…"
        )
        installTask?.cancel()
        installTask = Task { [weak self] in
            await self?.runInstall(item: item, fileURL: fileURL, base: base, email: email, password: password, anisette: nil)
        }
    }

    private func runCertificateInstall(
        item: IPAItem,
        fileURL: URL,
        base: URL,
        certificate: SigningCertificate,
        p12URL: URL,
        password: String,
        profile: ProvisioningProfileInfo,
        profileURL: URL
    ) async {
        do {
            let signedURL = try await CustomSigner.sign(
                ipaURL: fileURL,
                certificate: certificate,
                certificateURL: p12URL,
                password: password,
                profile: profile,
                profileURL: profileURL
            ) { [weak self] progress, message in
                Task { @MainActor [weak self] in
                    guard let self, var state = self.installState, state.ipa.id == item.id else { return }
                    state.phase = .signing
                    state.progress = 0.02 + progress * 0.85
                    state.message = message
                    self.installState = state
                }
            }
            defer { try? FileManager.default.removeItem(at: signedURL.deletingLastPathComponent()) }
            guard !Task.isCancelled, installState?.ipa.id == item.id else { return }

            installState?.phase = .installing
            installState?.progress = 0.9
            installState?.message = "Отправляем подписанный IPA на компьютер…"
            let jobID = try await HelperClient.installSigned(base: base, ipaURL: signedURL)
            guard !Task.isCancelled, installState?.ipa.id == item.id else { return }
            installState?.jobID = jobID
            installState?.message = "Помощник получил подписанный IPA…"
            try await pollJob(base: base, jobID: jobID, item: item)
        } catch is CancellationError {
            return
        } catch {
            guard installState?.ipa.id == item.id else { return }
            failInstall(
                message: "Не удалось подписать IPA",
                detail: error.localizedDescription
            )
        }
    }

    private func runInstall(
        item: IPAItem,
        fileURL: URL,
        base: URL,
        email: String,
        password: String,
        anisette: String?
    ) async {
        do {
            let jobID = try await HelperClient.startInstall(
                base: base,
                ipaURL: fileURL,
                email: email,
                password: password,
                anisetteServer: anisette
            )
            guard !Task.isCancelled, installState?.ipa.id == item.id else { return }
            installState?.jobID = jobID
            installState?.message = "Помощник получил IPA и готовит установку…"
            try await pollJob(base: base, jobID: jobID, item: item)
        } catch is CancellationError {
            return
        } catch {
            guard installState?.ipa.id == item.id else { return }
            failInstall(
                message: "Не удалось запустить установку",
                detail: error.localizedDescription
            )
        }
    }

    private func pollJob(base: URL, jobID: String, item: IPAItem) async throws {
        var misses = 0
        while !Task.isCancelled {
            do {
                let job = try await HelperClient.job(base: base, jobID: jobID)
                misses = 0
                let finished = apply(job, item: item)
                if finished { return }
            } catch {
                misses += 1
                if misses >= 4 {
                    failInstall(
                        message: "Связь с помощником потеряна",
                        detail: error.localizedDescription
                    )
                    return
                }
            }
            try await Task.sleep(nanoseconds: 700_000_000)
        }
    }

    /// Возвращает true, когда задача завершена (успешно или с ошибкой).
    private func apply(_ job: HelperJob, item: IPAItem) -> Bool {
        guard var state = installState, state.jobID == job.id else { return true }
        let progress = min(max(job.progress, 0), 1)

        switch job.state {
        case "done":
            state.progress = 1
            state.phase = .done
            state.prompt = nil
            state.message = job.message.isEmpty ? "Приложение установлено на iPhone." : job.message
            installState = state
            registerInstalledApp(for: item)
            return true

        case "failed":
            state.phase = .failed
            state.prompt = nil
            state.errorText = job.error ?? job.message
            state.message = "Установка не выполнена"
            installState = state
            return true

        case "needs_2fa", "needs_certs":
            state.phase = .waiting
            state.progress = progress
            state.message = job.message
            if let prompt = job.actionPrompt(), state.promptBusy == false {
                state.prompt = prompt
                state.promptError = nil
            }
            installState = state
            return false

        default:
            state.phase = phase(for: job.stage)
            state.progress = progress
            state.message = job.message
            state.prompt = nil
            state.promptBusy = false
            state.promptError = nil
            installState = state
            return false
        }
    }

    private func phase(for stage: String?) -> InstallPhase {
        switch stage {
        case "signing", "sign":
            return .signing
        case "installing", "install":
            return .installing
        default:
            return .preparing
        }
    }

    private func registerInstalledApp(for item: IPAItem) {
        let now = Date()
        let expiry = Calendar.current.date(byAdding: .day, value: 7, to: now)
        apps.removeAll { $0.bundleIdentifier == item.bundleIdentifier }
        apps.insert(
            ManagedApp(
                bundleIdentifier: item.bundleIdentifier,
                name: item.name,
                version: item.version,
                installedAt: now,
                expiresAt: expiry
            ),
            at: 0
        )
        save()
    }

    private func failInstall(message: String, detail: String) {
        guard var state = installState else { return }
        state.phase = .failed
        state.prompt = nil
        state.errorText = detail
        state.message = message
        installState = state
    }

    // MARK: - Ответы на запросы помощника

    func submitTwoFactorCode(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) else {
            installState?.promptError = "Код должен состоять из 6 цифр."
            return
        }
        performPromptAction { base, jobID in
            try await HelperClient.submitTwoFactor(
                base: base,
                jobID: jobID,
                action: "code",
                code: trimmed
            )
        }
    }

    func requestTwoFactorAction(_ action: String, numberID: Int? = nil) {
        performPromptAction { base, jobID in
            try await HelperClient.submitTwoFactor(
                base: base,
                jobID: jobID,
                action: action,
                numberID: numberID
            )
        }
    }

    func submitCertificates(_ serials: [String]) {
        performPromptAction { base, jobID in
            try await HelperClient.submitCertificates(
                base: base,
                jobID: jobID,
                serials: serials
            )
        }
    }

    private func performPromptAction(_ operation: @escaping (URL, String) async throws -> Void) {
        guard let base = helperBaseURL,
              var state = installState,
              let jobID = state.jobID,
              state.promptBusy == false else {
            return
        }
        state.promptBusy = true
        state.promptError = nil
        installState = state

        Task { [weak self] in
            do {
                try await operation(base, jobID)
                guard let self, var current = self.installState, current.jobID == jobID else { return }
                current.promptBusy = false
                current.prompt = nil
                current.promptError = nil
                current.phase = .preparing
                current.message = "Передаём ответ помощнику…"
                self.installState = current
            } catch {
                guard let self, var current = self.installState, current.jobID == jobID else { return }
                current.promptBusy = false
                current.promptError = error.localizedDescription
                self.installState = current
            }
        }
    }

    // MARK: - Завершение и отмена

    func cancelInstall() {
        let jobID = installState?.jobID
        let base = helperBaseURL
        installTask?.cancel()
        installTask = nil
        installState = nil
        if let jobID, let base {
            Task {
                try? await HelperClient.abortJob(base: base, jobID: jobID)
            }
        }
    }

    func dismissInstall() {
        guard installState?.phase.isWorking != true else { return }
        installTask?.cancel()
        installTask = nil
        installState = nil
    }
}

enum CredentialError: LocalizedError {
    case invalidEmail
    case emptyPassword

    var errorDescription: String? {
        switch self {
        case .invalidEmail:
            return "Введите Apple ID в формате email."
        case .emptyPassword:
            return "Введите пароль Apple ID."
        }
    }
}
