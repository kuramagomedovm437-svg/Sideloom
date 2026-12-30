import Foundation
import ZIPFoundation
import ZSign

enum CustomSignError: LocalizedError {
    case appNotFound
    case signingFailed(Int32)
    case packagingFailed

    var errorDescription: String? {
        switch self {
        case .appNotFound:
            return "В архиве не найден файл приложения (.app внутри Payload)."
        case .signingFailed(let code):
            return "ZSign не смог подписать приложение (код \(code)). Проверьте, что сертификат и профиль подходят друг другу и сроки действия не истекли."
        case .packagingFailed:
            return "Не удалось упаковать подписанное приложение в IPA."
        }
    }
}

/// Подпись IPA прямо на iPhone встроенной библиотекой ZSign.
enum CustomSigner {
    static func sign(
        ipaURL: URL,
        certificate: SigningCertificate,
        certificateURL: URL,
        password: String,
        profile: ProvisioningProfileInfo,
        profileURL: URL,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> URL {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("sideloom-sign-\(UUID().uuidString)", isDirectory: true)
        let extractDir = root.appendingPathComponent("extract", isDirectory: true)
        try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)

        progress(0.08, "Распаковка IPA…")
        try fileManager.unzipItem(at: ipaURL, to: extractDir)

        let payload = extractDir.appendingPathComponent("Payload", isDirectory: true)
        guard let appURL = try? fileManager.contentsOfDirectory(
            at: payload,
            includingPropertiesForKeys: nil
        ).first(where: { $0.pathExtension.lowercased() == "app" }) else {
            throw CustomSignError.appNotFound
        }

        progress(0.3, "Подпись сертификатом \(certificate.commonName)…")
        let extractPath = extractDir.path
        let certPath = certificateURL.path
        let provPath = profileURL.path

        let code: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result: Int32 = certPath.withCString { certPtr in
                    provPath.withCString { provPtr in
                        password.withCString { passPtr in
                            zsign(extractPath, certPtr, certPtr, provPtr, passPtr, nil, nil)
                        }
                    }
                }
                continuation.resume(returning: result)
            }
        }
        guard code == 0 else {
            try? fileManager.removeItem(at: root)
            throw CustomSignError.signingFailed(code)
        }

        progress(0.82, "Упаковка подписанного IPA…")
        let signedURL = root.appendingPathComponent("signed.ipa")
        do {
            try fileManager.zipItem(at: extractDir, to: signedURL, shouldKeepParent: false)
        } catch {
            try? fileManager.removeItem(at: root)
            throw CustomSignError.packagingFailed
        }
        guard fileManager.fileExists(atPath: signedURL.path) else {
            try? fileManager.removeItem(at: root)
            throw CustomSignError.packagingFailed
        }
        return signedURL
    }
}
