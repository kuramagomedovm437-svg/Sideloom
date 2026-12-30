import Foundation
import ObjectiveC

struct InstalledApp: Identifiable, Hashable {
    enum Kind: String {
        case manager
        case sideloaded
        case appStore
        case system
        case unknown

        var title: String {
            switch self {
            case .manager: return "Менеджер"
            case .sideloaded: return "Сайдлоад"
            case .appStore: return "App Store"
            case .system: return "Системное"
            case .unknown: return "Неизвестно"
            }
        }
    }

    let id: String
    let bundleIdentifier: String
    let name: String
    let version: String
    let teamIdentifier: String
    let signerIdentity: String
    let kind: Kind
    let managerName: String?

    var isSideloaded: Bool {
        kind == .sideloaded || kind == .manager
    }
}

struct ScanResult {
    let apps: [InstalledApp]
    let scannedAt: Date
    let restricted: Bool

    var sideloadedApps: [InstalledApp] {
        apps.filter { $0.isSideloaded }
    }
}

enum InstalledAppsScanner {
    private static let knownManagers: [(bundleID: String, name: String, keyword: String)] = [
        ("com.SideStore.SideStore", "SideStore", "sidestore"),
        ("com.rileytestut.AltStore", "AltStore", "altstore"),
        ("com.rileytestut.AltStore.Alpha", "AltStore", "altstore"),
        ("com.feather.ios", "Feather", "feather"),
        ("com.feather.ios.palera1n", "Feather", "feather"),
        ("com.opa334.TrollStore", "TrollStore", "trollstore"),
        ("com.opa334.TrollStorePersistenceHelper", "TrollStore", "trollstore"),
        ("com.esign.ios", "ESign", "esign"),
        ("com.esign.swift", "ESign", "esign"),
        ("com.scarlet", "Scarlet", "scarlet"),
        ("com.scarlet.ios", "Scarlet", "scarlet"),
        ("com.gbox", "Gbox", "gbox"),
        ("com.sideloom.app", "Sideloom", "sideloom")
    ]

    static func scan() -> ScanResult {
        let now = Date()
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") else {
            return ScanResult(apps: [], scannedAt: now, restricted: true)
        }

        guard let defaultWorkspaceVal = callClassObject(workspaceClass, "defaultWorkspace"),
              let defaultWorkspace = defaultWorkspaceVal as? NSObject else {
            return ScanResult(apps: [], scannedAt: now, restricted: true)
        }

        let candidates = ["allInstalledApplications", "allApplications"]
        var rawApps: [NSObject] = []
        for candidate in candidates {
            if let value = callObject(defaultWorkspace, candidate) as? [NSObject], !value.isEmpty {
                rawApps = value
                break
            }
        }
        guard !rawApps.isEmpty else {
            return ScanResult(apps: [], scannedAt: now, restricted: true)
        }

        var apps: [InstalledApp] = []
        for proxy in rawApps {
            let bundleID = callString(proxy, "bundleIdentifier") ?? ""
            guard !bundleID.isEmpty else { continue }
            let appType = (callString(proxy, "applicationType") ?? "").lowercased()
            if appType == "system" || appType == "hidden" { continue }

            let name = callString(proxy, "localizedName")
                ?? callString(proxy, "itemName")
                ?? bundleID
            let version = callString(proxy, "shortVersionString")
                ?? callString(proxy, "bundleVersion")
                ?? ""
            let signer = callString(proxy, "signerIdentity") ?? ""
            let team = callString(proxy, "teamIdentifier") ?? ""

            let managerName = detectManager(bundleID: bundleID, name: name)
            let lowerSigner = signer.lowercased()
            let looksLikeAppStore = lowerSigner.contains("apple iphone os application signing")
                || lowerSigner.contains("app store")
            let kind: InstalledApp.Kind
            if managerName != nil {
                kind = .manager
            } else if !signer.isEmpty && !looksLikeAppStore {
                kind = .sideloaded
            } else if !signer.isEmpty {
                kind = .appStore
            } else if appType == "user" {
                kind = .unknown
            } else {
                kind = .unknown
            }

            apps.append(
                InstalledApp(
                    id: bundleID,
                    bundleIdentifier: bundleID,
                    name: name,
                    version: version,
                    teamIdentifier: team,
                    signerIdentity: signer,
                    kind: kind,
                    managerName: managerName
                )
            )
        }

        apps.sort { lhs, rhs in
            if lhs.isSideloaded != rhs.isSideloaded { return lhs.isSideloaded }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return ScanResult(apps: apps, scannedAt: now, restricted: false)
    }

    private static func detectManager(bundleID: String, name: String) -> String? {
        for manager in knownManagers where manager.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame {
            return manager.name
        }
        let lowerName = name.lowercased()
        for manager in knownManagers where lowerName.contains(manager.keyword) {
            return manager.name
        }
        return nil
    }

    private static func callClassObject(_ cls: AnyClass, _ selectorName: String) -> AnyObject? {
        let selector = NSSelectorFromString(selectorName)
        guard let method = class_getClassMethod(cls, selector) else { return nil }
        typealias Function = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let function = unsafeBitCast(method_getImplementation(method), to: Function.self)
        return function(cls as AnyObject, selector)?.takeUnretainedValue()
    }

    private static func callObject(_ object: NSObject, _ selectorName: String) -> AnyObject? {
        let selector = NSSelectorFromString(selectorName)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    private static func callString(_ object: NSObject, _ selectorName: String) -> String? {
        if let value = callObject(object, selectorName) as? String { return value }
        return nil
    }
}
