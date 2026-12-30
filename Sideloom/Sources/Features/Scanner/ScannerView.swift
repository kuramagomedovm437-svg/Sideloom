import SwiftUI

struct ScannerView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showAll = false

    private var displayedApps: [InstalledApp] {
        let all = model.scanResult?.apps ?? []
        let filtered = showAll ? all : all.filter { $0.kind == .sideloaded || $0.kind == .manager }
        return filtered.sorted {
            if $0.kind.sortOrder != $1.kind.sortOrder { return $0.kind.sortOrder < $1.kind.sortOrder }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        AppIconBadge(systemName: "magnifyingglass", size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Установленные приложения")
                                .font(.headline)
                            Text("Поиск приложений, установленных через SideStore, AltStore, Sideloadly, ESign и другие инструменты.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        model.scanInstalledApps()
                    } label: {
                        HStack {
                            Spacer()
                            if model.isScanning {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(model.scanResult == nil ? "Сканировать" : "Сканировать снова")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isScanning)
                }
                .padding(.vertical, 4)
            }

            if let message = model.scanMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if let result = model.scanResult, !result.restricted {
                Section {
                    HStack {
                        Label("Сайдлоад-приложения", systemImage: "app.badge.checkmark")
                        Spacer()
                        Text("\(result.apps.filter { $0.kind == .sideloaded }.count)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Label("Менеджеры установки", systemImage: "wrench.and.screwdriver")
                        Spacer()
                        Text("\(result.apps.filter { $0.kind == .manager }.count)")
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Показывать все приложения", isOn: $showAll)
                    HStack {
                        Text("Последнее сканирование")
                        Spacer()
                        Text(result.scannedAt.formatted(date: .omitted, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                    .font(.footnote)
                } header: {
                    Text("Результат")
                } footer: {
                    Text("Сканер использует системный список приложений iOS. Приложение, подписанное сертификатом разработчика или Enterprise, помечается как сайдлоад. Встроенные и App Store приложения скрыты, пока не включён показ всех.")
                }

                Section {
                    if displayedApps.isEmpty {
                        Text(showAll ? "Приложения не найдены." : "Сайдлоад-приложения не найдены. Если они установлены, включите «Показывать все приложения» — iOS могла скрыть сведения о подписи.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(displayedApps) { app in
                            InstalledAppRow(app: app)
                        }
                    }
                } header: {
                    Text(showAll ? "Все приложения" : "Найденные приложения")
                }
            }
        }
        .navigationTitle("Сканер")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct InstalledAppRow: View {
    let app: InstalledApp

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(app.kind.tint.opacity(0.15))
                .frame(width: 42, height: 42)
                .overlay {
                    Image(systemName: app.kind.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(app.kind.tint)
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(1)
                    if let manager = app.managerName {
                        Text(manager)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(app.kind.tint.opacity(0.15), in: Capsule())
                            .foregroundStyle(app.kind.tint)
                    } else {
                        Text(app.kind.badgeTitle)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(app.kind.tint.opacity(0.15), in: Capsule())
                            .foregroundStyle(app.kind.tint)
                    }
                }
                Text(app.bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if !app.version.isEmpty {
                        Text("v\(app.version)")
                    }
                    if !app.teamIdentifier.isEmpty {
                        Text("Team \(app.teamIdentifier)")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                if !app.signerIdentity.isEmpty {
                    Text(app.signerIdentity)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

private extension InstalledApp.Kind {
    var sortOrder: Int {
        switch self {
        case .manager: return 0
        case .sideloaded: return 1
        case .appStore: return 2
        case .system: return 3
        case .unknown: return 4
        }
    }

    var badgeTitle: String {
        switch self {
        case .manager: return "Менеджер"
        case .sideloaded: return "Сайдлоад"
        case .appStore: return "App Store"
        case .system: return "Системное"
        case .unknown: return "Неизвестно"
        }
    }

    var icon: String {
        switch self {
        case .manager: return "wrench.and.screwdriver.fill"
        case .sideloaded: return "arrow.down.app.fill"
        case .appStore: return "bag.fill"
        case .system: return "gearshape.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .manager: return .orange
        case .sideloaded: return .accentColor
        case .appStore: return .blue
        case .system: return .secondary
        case .unknown: return .gray
        }
    }
}
