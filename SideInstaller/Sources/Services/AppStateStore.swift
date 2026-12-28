import Foundation

enum StoreError: LocalizedError {
    case notIPA
    case fileAccessDenied

    var errorDescription: String? {
        switch self {
        case .notIPA:
            return "Выбранный файл не имеет расширения .ipa."
        case .fileAccessDenied:
            return "Нет доступа к выбранному файлу."
        }
    }
}

/// Локальное хранилище: библиотека IPA, список приложений и pairing-файл.
/// Всё лежит в Application Support контейнера приложения.
final class AppStateStore {
    private let fileManager = FileManager.default
    private let rootURL: URL
    private let ipasURL: URL
    private let pairingURL: URL
    private let stateURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootURL = appSupport.appendingPathComponent("SideInstaller", isDirectory: true)
        ipasURL = rootURL.appendingPathComponent("IPAs", isDirectory: true)
        pairingURL = rootURL.appendingPathComponent("Pairing", isDirectory: true)
        stateURL = rootURL.appendingPathComponent("state.json")

        for directory in [rootURL, ipasURL, pairingURL] {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func load() -> PersistedState {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? decoder.decode(PersistedState.self, from: data) else {
            return PersistedState()
        }
        return state
    }

    func save(_ state: PersistedState) {
        do {
            let data = try encoder.encode(state)
            try data.write(to: stateURL, options: .atomic)
        } catch {
            print("[AppStateStore] Не удалось сохранить состояние: \(error)")
        }
    }

    func importIPA(from sourceURL: URL) throws -> IPAItem {
        guard sourceURL.pathExtension.lowercased() == "ipa" else {
            throw StoreError.notIPA
        }

        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let storedFileName = UUID().uuidString + ".ipa"
        let destination = ipasURL.appendingPathComponent(storedFileName)
        try fileManager.copyItem(at: sourceURL, to: destination)

        do {
            let metadata = try IPAInspector.inspect(at: destination)
            let fileSize = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                .map { Int64($0) } ?? 0
            return IPAItem(
                fileName: sourceURL.lastPathComponent,
                storedFileName: storedFileName,
                name: metadata.name,
                bundleIdentifier: metadata.bundleIdentifier,
                version: metadata.version,
                build: metadata.build,
                minimumOSVersion: metadata.minimumOSVersion,
                fileSize: fileSize
            )
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    func deleteIPASource(named storedFileName: String) {
        try? fileManager.removeItem(at: ipasURL.appendingPathComponent(storedFileName))
    }

    func ipaURL(for item: IPAItem) -> URL {
        ipasURL.appendingPathComponent(item.storedFileName)
    }

    func importPairing(from sourceURL: URL) throws -> PairingFileInfo {
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let fileExtension = sourceURL.pathExtension
        let storedName = fileExtension.isEmpty ? "pairingFile" : "pairingFile.\(fileExtension)"
        let destination = pairingURL.appendingPathComponent(storedName)

        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: sourceURL, to: destination)

        if let files = try? fileManager.contentsOfDirectory(at: pairingURL, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent != storedName {
                try? fileManager.removeItem(at: file)
            }
        }

        return PairingFileInfo(
            originalName: sourceURL.lastPathComponent,
            storedName: storedName,
            importedAt: Date()
        )
    }

    func deletePairing(named storedName: String) {
        try? fileManager.removeItem(at: pairingURL.appendingPathComponent(storedName))
    }
}
