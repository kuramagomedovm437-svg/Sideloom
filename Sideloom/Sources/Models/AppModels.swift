import Foundation

struct IPAItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var storedFileName: String
    var name: String
    var bundleIdentifier: String
    var version: String
    var build: String?
    var minimumOSVersion: String?
    var fileSize: Int64
    var importedAt: Date = Date()
}

struct ManagedApp: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var bundleIdentifier: String
    var name: String
    var version: String
    var installedAt: Date = Date()
    var expiresAt: Date?
}

struct PersistedState: Codable {
    var ipas: [IPAItem] = []
    var apps: [ManagedApp] = []
}

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

enum AppTab: Hashable {
    case install
    case apps
    case scanner
    case account
    case settings
}

enum SigningMode: String, CaseIterable, Identifiable {
    case appleID
    case certificate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleID: return "Apple ID"
        case .certificate: return "Свой сертификат"
        }
    }
}

enum InstallPhase: Equatable {
    case preparing
    case signing
    case installing
    case waiting
    case done
    case failed

    var title: String {
        switch self {
        case .preparing: return "Подготовка"
        case .signing: return "Подпись"
        case .installing: return "Установка"
        case .waiting: return "Нужно ваше действие"
        case .done: return "Готово"
        case .failed: return "Ошибка"
        }
    }

    var isWorking: Bool {
        switch self {
        case .preparing, .signing, .installing, .waiting: return true
        case .done, .failed: return false
        }
    }
}

struct TrustedNumberOption: Equatable, Identifiable {
    let id: Int
    let title: String
    let pushMode: String
}

struct TwoFactorPrompt: Equatable {
    var unknown: Bool
    var sms: Bool
    var lastError: String?
    var numbers: [TrustedNumberOption]
}

struct CertificatePrompt: Equatable, Identifiable {
    var serial: String
    var machineName: String
    var expirationDate: String?

    var id: String { serial }
}

enum ActionPrompt: Equatable {
    case twoFactor(TwoFactorPrompt)
    case certificates([CertificatePrompt])
}

struct InstallState: Identifiable {
    let id = UUID()
    var ipa: IPAItem
    var jobID: String?
    var progress: Double
    var phase: InstallPhase
    var message: String
    var prompt: ActionPrompt?
    var promptBusy: Bool = false
    var promptError: String?
    var errorText: String?
}

extension Int64 {
    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

enum DateText {
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

    static func shortDate(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }
}

extension Date {
    var shortDateText: String {
        DateText.shortDate(self)
    }

    var remainingText: String {
        let calendar = Calendar.current
        let now = Date()
        if self <= now { return "срок истёк" }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: self)
        ).day ?? 0
        if days <= 0 { return "истекает сегодня" }
        return "осталось \(days) \(days.russianDaysWord)"
    }
}

extension Int {
    var russianDaysWord: String {
        let mod100 = self % 100
        let mod10 = self % 10
        if mod100 >= 11 && mod100 <= 14 { return "дней" }
        switch mod10 {
        case 1: return "день"
        case 2, 3, 4: return "дня"
        default: return "дней"
        }
    }
}
