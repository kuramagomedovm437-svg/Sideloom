import CryptoKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Ключи телефона для WireGuard. Приватный ключ и PSK лежат в Keychain,
/// публичный ключ вычисляется из приватного.
struct WireGuardIdentity {
    let privateKey: Data
    let publicKey: Data
    let presharedKey: Data

    var privateKeyBase64: String { privateKey.base64EncodedString() }
    var publicKeyBase64: String { publicKey.base64EncodedString() }
    var presharedKeyBase64: String { presharedKey.base64EncodedString() }

    static func loadOrCreate() throws -> WireGuardIdentity {
        if let stored = KeychainStore.readWireGuardKeys(),
           let identity = make(privateKey: stored.privateKey, presharedKey: stored.presharedKey) {
            return identity
        }

        let privateKey = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        let presharedKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        try KeychainStore.saveWireGuardKeys(privateKey: privateKey, presharedKey: presharedKey)

        guard let identity = make(privateKey: privateKey, presharedKey: presharedKey) else {
            throw WireGuardConfigError.keyGenerationFailed
        }
        return identity
    }

    private static func make(privateKey: Data, presharedKey: Data) -> WireGuardIdentity? {
        guard privateKey.count == 32, presharedKey.count == 32,
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey) else {
            return nil
        }
        return WireGuardIdentity(
            privateKey: privateKey,
            publicKey: key.publicKey.rawRepresentation,
            presharedKey: presharedKey
        )
    }
}

enum WireGuardConfigError: LocalizedError {
    case keyGenerationFailed

    var errorDescription: String? {
        switch self {
        case .keyGenerationFailed:
            return "Не удалось сгенерировать ключи WireGuard."
        }
    }
}

enum WireGuardConfig {
    /// Готовый клиентский конфиг для приложения WireGuard на iPhone.
    static func makeClientConfig(
        identity: WireGuardIdentity,
        serverPublicKey: String,
        endpoint: String
    ) -> String {
        """
        [Interface]
        PrivateKey = \(identity.privateKeyBase64)
        Address = 10.7.0.2/32

        [Peer]
        PublicKey = \(serverPublicKey)
        PresharedKey = \(identity.presharedKeyBase64)
        AllowedIPs = 10.7.0.1/32
        Endpoint = \(endpoint)

        """
    }
}

/// Документ для сохранения Sideloom.conf через системный диалог «Файлы».
struct WireGuardDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let string = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = string
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
