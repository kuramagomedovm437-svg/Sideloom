import Compression
import Foundation

struct IPAMetadata: Equatable {
    let name: String
    let bundleIdentifier: String
    let version: String
    let build: String?
    let minimumOSVersion: String?
}

enum IPAInspectionError: LocalizedError {
    case notAZipArchive
    case corruptedArchive
    case infoPlistNotFound
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case invalidInfoPlist

    var errorDescription: String? {
        switch self {
        case .notAZipArchive:
            return "Файл не является корректным IPA/ZIP-архивом."
        case .corruptedArchive:
            return "Архив повреждён или имеет неожиданную структуру."
        case .infoPlistNotFound:
            return "В архиве не найден Payload/*.app/Info.plist."
        case .unsupportedCompression(let method):
            return "Неподдерживаемый метод сжатия ZIP (\(method))."
        case .decompressionFailed:
            return "Не удалось распаковать Info.plist."
        case .invalidInfoPlist:
            return "Info.plist не содержит обязательных данных приложения."
        }
    }
}

/// Минимальный ZIP-ридер, который умеет достать только `Payload/*.app/Info.plist`
/// из IPA без распаковки всего архива и без сторонних зависимостей.
enum IPAInspector {
    private static let eocdSignature: UInt32 = 0x06054B50
    private static let centralSignature: UInt32 = 0x02014B50
    private static let localSignature: UInt32 = 0x04034B50

    static func inspect(at url: URL) throws -> IPAMetadata {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let infoData = try extractInfoPlist(from: data)
        let plist = try PropertyListSerialization.propertyList(from: infoData, options: [], format: nil)
        guard let dictionary = plist as? [String: Any] else {
            throw IPAInspectionError.invalidInfoPlist
        }

        let bundleIdentifier = (dictionary["CFBundleIdentifier"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !bundleIdentifier.isEmpty else {
            throw IPAInspectionError.invalidInfoPlist
        }

        let shortVersion = (dictionary["CFBundleShortVersionString"] as? String)?.nonEmpty
        let build = (dictionary["CFBundleVersion"] as? String)?.nonEmpty
        let displayName = (dictionary["CFBundleDisplayName"] as? String)?.nonEmpty
        let bundleName = (dictionary["CFBundleName"] as? String)?.nonEmpty
        let minimumOS = (dictionary["MinimumOSVersion"] as? String)?.nonEmpty

        return IPAMetadata(
            name: displayName ?? bundleName ?? "Без названия",
            bundleIdentifier: bundleIdentifier,
            version: shortVersion ?? build ?? "—",
            build: build,
            minimumOSVersion: minimumOS
        )
    }

    // MARK: - ZIP

    private static func extractInfoPlist(from data: Data) throws -> Data {
        let count = data.count
        guard count >= 22 else { throw IPAInspectionError.notAZipArchive }

        let searchLength = min(count, 65_557)
        let searchStart = count - searchLength
        guard let eocd = findSignature(eocdSignature, in: data, from: searchStart, to: count) else {
            throw IPAInspectionError.notAZipArchive
        }
        guard eocd + 22 <= count else { throw IPAInspectionError.corruptedArchive }

        let totalEntries = Int(readU16(data, at: eocd + 10))
        let centralSize = Int(readU32(data, at: eocd + 12))
        let centralOffset = Int(readU32(data, at: eocd + 16))
        let centralEnd = centralOffset + centralSize
        guard centralOffset >= 0, centralSize >= 0, centralEnd <= count else {
            throw IPAInspectionError.corruptedArchive
        }

        var cursor = centralOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= centralEnd, readU32(data, at: cursor) == centralSignature else {
                throw IPAInspectionError.corruptedArchive
            }

            let method = readU16(data, at: cursor + 10)
            let compressedSize = Int(readU32(data, at: cursor + 20))
            let uncompressedSize = Int(readU32(data, at: cursor + 24))
            let nameLength = Int(readU16(data, at: cursor + 28))
            let extraLength = Int(readU16(data, at: cursor + 30))
            let commentLength = Int(readU16(data, at: cursor + 32))
            let localHeaderOffset = Int(readU32(data, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd <= centralEnd else { throw IPAInspectionError.corruptedArchive }

            let nameData = data.subdata(in: (data.startIndex + nameStart)..<(data.startIndex + nameEnd))
            let name = String(data: nameData, encoding: .utf8) ?? ""

            if isAppInfoPlistPath(name) {
                return try readEntry(
                    data: data,
                    localHeaderOffset: localHeaderOffset,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    method: method
                )
            }

            cursor = nameEnd + extraLength + commentLength
        }

        throw IPAInspectionError.infoPlistNotFound
    }

    private static func isAppInfoPlistPath(_ name: String) -> Bool {
        let prefix = "Payload/"
        let suffix = ".app/Info.plist"
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return false }
        let appName = name.dropFirst(prefix.count).dropLast(suffix.count)
        return !appName.isEmpty && !appName.contains("/")
    }

    private static func readEntry(
        data: Data,
        localHeaderOffset: Int,
        compressedSize: Int,
        uncompressedSize: Int,
        method: UInt16
    ) throws -> Data {
        guard localHeaderOffset >= 0, localHeaderOffset + 30 <= data.count,
              readU32(data, at: localHeaderOffset) == localSignature else {
            throw IPAInspectionError.corruptedArchive
        }

        let nameLength = Int(readU16(data, at: localHeaderOffset + 26))
        let extraLength = Int(readU16(data, at: localHeaderOffset + 28))
        let start = localHeaderOffset + 30 + nameLength + extraLength
        let finish = start + compressedSize
        guard compressedSize >= 0, uncompressedSize >= 0, start <= finish, finish <= data.count else {
            throw IPAInspectionError.corruptedArchive
        }

        let compressed = data.subdata(in: (data.startIndex + start)..<(data.startIndex + finish))

        switch method {
        case 0:
            return compressed
        case 8:
            return try inflate(compressed, expectedSize: uncompressedSize)
        default:
            throw IPAInspectionError.unsupportedCompression(method)
        }
    }

    private static func inflate(_ data: Data, expectedSize: Int) throws -> Data {
        guard expectedSize > 0 else { return Data() }
        guard !data.isEmpty else { throw IPAInspectionError.decompressionFailed }

        var output = Data(count: expectedSize)
        let decoded: Int = output.withUnsafeMutableBytes { destinationRaw in
            data.withUnsafeBytes { sourceRaw in
                guard let destination = destinationRaw.bindMemory(to: UInt8.self).baseAddress,
                      let source = sourceRaw.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    destination,
                    expectedSize,
                    source,
                    data.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }

        guard decoded > 0 else { throw IPAInspectionError.decompressionFailed }
        if decoded < output.count {
            output.removeSubrange(decoded..<output.count)
        }
        return output
    }

    private static func findSignature(_ signature: UInt32, in data: Data, from lower: Int, to upper: Int) -> Int? {
        guard upper - lower >= 4 else { return nil }
        var index = upper - 4
        while index >= lower {
            if readU32(data, at: index) == signature { return index }
            index -= 1
        }
        return nil
    }

    private static func readU16(_ data: Data, at offset: Int) -> UInt16 {
        let index = data.startIndex + offset
        return UInt16(data[index]) | (UInt16(data[index + 1]) << 8)
    }

    private static func readU32(_ data: Data, at offset: Int) -> UInt32 {
        let index = data.startIndex + offset
        return UInt32(data[index])
            | (UInt32(data[index + 1]) << 8)
            | (UInt32(data[index + 2]) << 16)
            | (UInt32(data[index + 3]) << 24)
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
