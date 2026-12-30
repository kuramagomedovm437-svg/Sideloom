import Foundation
import Security

struct SigningCertificate: Identifiable, Codable, Hashable {
    let id: UUID
    var fileName: String
    var storedFileName: String
    var commonName: String
    var importedAt: Date
}

struct ProvisioningProfileInfo: Identifiable, Codable, Hashable {
    let id: UUID
    var fileName: String
    var storedFileName: String
    var name: String
    var teamID: String
    var appIdentifier: String
    var uuid: String
    var expirationDate: Date?
    var hasDevices: Bool
    var importedAt: Date
}

struct CertificateSnapshot: Codable {
    var certificates: [SigningCertificate] = []
    var profiles: [ProvisioningProfileInfo] = []
}

enum CertificateStoreError: LocalizedError {
    case unreadableFile
    case invalidP12(OSStatus)
    case wrongPassword
    case invalidProfile
    case noCertificateInP12
    case emptyPassword

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "Не удалось прочитать файл."
        case .invalidP12(let status):
            return "Не удалось открыть .p12 (код \(status)). Проверьте файл и пароль."
        case .wrongPassword:
            return "Неверный пароль от .p12."
        case .invalidProfile:
            return "Файл не похож на .mobileprovision: внутри нет plist с данными профиля."
        case .noCertificateInP12:
            return "В .p12 не найден сертификат с закрытым ключом."
        case .emptyPassword:
            return "Введите пароль от .p12."
        }
    }
}

/// Хранит импортированные .p12 и .mobileprovision в песочнице приложения,
/// а пароль от .p12 — в связке ключей.
final class CertificateStore {
    private let fileManager = FileManager.default
    let directory: URL
    private var metadataURL: URL { directory.appendingPathComponent("certificates.json") }

    init() {
        let base = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory
        directory = base.appendingPathComponent("Certificates", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func load() -> CertificateSnapshot {
        guard let data = try? Data(contentsOf: metadataURL) else {
            return CertificateSnapshot()
        }
        return (try? JSONDecoder().decode(CertificateSnapshot.self, from: data)) ?? CertificateSnapshot()
    }

    func save(_ snapshot: CertificateSnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }

    func fileURL(for storedFileName: String) -> URL {
        directory.appendingPathComponent(storedFileName)
    }

    func importP12(from sourceURL: URL, password: String) throws -> SigningCertificate {
        guard !password.isEmpty else { throw CertificateStoreError.emptyPassword }
        let data = try readScopedData(sourceURL)
        let commonName = try validateP12(data: data, password: password)

        let id = UUID()
        let stored = "\(id.uuidString).p12"
        try data.write(to: fileURL(for: stored), options: .atomic)
        try KeychainStore.saveP12Password(password, id: id)

        return SigningCertificate(
            id: id,
            fileName: sourceURL.lastPathComponent,
            storedFileName: stored,
            commonName: commonName,
            importedAt: Date()
        )
    }

    func importProfile(from sourceURL: URL) throws -> ProvisioningProfileInfo {
        let data = try readScopedData(sourceURL)
        let parsed = try parseProfile(data)

        let id = UUID()
        let stored = "\(id.uuidString).mobileprovision"
        try data.write(to: fileURL(for: stored), options: .atomic)

        return ProvisioningProfileInfo(
            id: id,
            fileName: sourceURL.lastPathComponent,
            storedFileName: stored,
            name: parsed.name,
            teamID: parsed.teamID,
            appIdentifier: parsed.appID,
            uuid: parsed.uuid,
            expirationDate: parsed.expiration,
            hasDevices: parsed.hasDevices,
            importedAt: Date()
        )
    }

    func deleteCertificate(_ certificate: SigningCertificate) {
        try? fileManager.removeItem(at: fileURL(for: certificate.storedFileName))
        KeychainStore.deleteP12Password(id: certificate.id)
    }

    func deleteProfile(_ profile: ProvisioningProfileInfo) {
        try? fileManager.removeItem(at: fileURL(for: profile.storedFileName))
    }

    // MARK: - Разбор файлов

    private func readScopedData(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            throw CertificateStoreError.unreadableFile
        }
        return data
    }

    private func validateP12(data: Data, password: String) throws -> String {
        var items: CFArray?
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        let status = SecPKCS12Import(data as CFData, options, &items)
        if status == errSecAuthFailed || status == errSecPkcs12VerifyFailure {
            throw CertificateStoreError.wrongPassword
        }
        guard status == errSecSuccess else {
            throw CertificateStoreError.invalidP12(status)
        }
        guard let first = (items as? [[String: Any]])?.first,
              let identityRef = first[kSecImportItemIdentity as String] else {
            throw CertificateStoreError.noCertificateInP12
        }
        let identity = identityRef as! SecIdentity
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
              let certificate else {
            throw CertificateStoreError.noCertificateInP12
        }
        return (SecCertificateCopySubjectSummary(certificate) as String?) ?? "Сертификат"
    }

    private struct ParsedProfile {
        let name: String
        let teamID: String
        let appID: String
        let uuid: String
        let expiration: Date?
        let hasDevices: Bool
    }

    private func parseProfile(_ data: Data) throws -> ParsedProfile {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), options: .backwards),
              start.lowerBound < end.upperBound else {
            throw CertificateStoreError.invalidProfile
        }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil),
              let dict = plist as? [String: Any] else {
            throw CertificateStoreError.invalidProfile
        }

        let name = dict["Name"] as? String ?? "Provisioning Profile"
        let teamID = (dict["TeamIdentifier"] as? [String])?.first ?? ""
        let uuid = dict["UUID"] as? String ?? ""
        let expiration = dict["ExpirationDate"] as? Date
        let hasDevices = (dict["ProvisionedDevices"] as? [Any]) != nil
            || (dict["ProvisionsAllDevices"] as? Bool ?? false)

        var appID = ""
        if let entitlements = dict["Entitlements"] as? [String: Any],
           let full = entitlements["application-identifier"] as? String {
            if !teamID.isEmpty, full.hasPrefix(teamID + ".") {
                appID = String(full.dropFirst(teamID.count + 1))
            } else {
                appID = full
            }
        }

        return ParsedProfile(
            name: name,
            teamID: teamID,
            appID: appID,
            uuid: uuid,
            expiration: expiration,
            hasDevices: hasDevices
        )
    }
}
