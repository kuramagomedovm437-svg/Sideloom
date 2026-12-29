import SwiftUI

struct AppsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if model.apps.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up.slash")
                            .font(.system(size: 30))
                            .foregroundStyle(.tertiary)
                        Text("Пока ничего не установлено")
                            .font(.subheadline.weight(.medium))
                        Text("Установите IPA на вкладке «Установка» — запись о приложении появится здесь.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                }
            } else {
                Section {
                    ForEach(model.apps) { app in
                        AppRow(app: app)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    model.deleteApp(app)
                                } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    Text("На устройстве")
                } footer: {
                    Text("Список ведётся локально и пополняется после успешной установки через Sideloom Helper. Удаление здесь убирает только запись; чтобы снять приложение с iPhone, удалите его обычным способом.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Приложения")
        .overlay {
            if model.installState?.phase.isWorking == true {
                installingBanner
            }
        }
    }

    private var installingBanner: some View {
        VStack {
            Spacer()
            Button {
                model.selectedTab = .install
            } label: {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text(model.installState?.phase == .waiting ? "Нужно подтверждение — открыть" : "Идёт установка — открыть")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.accentColor))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            }
            .padding(.bottom, 12)
        }
    }
}

private struct AppRow: View {
    @EnvironmentObject private var model: AppModel
    let app: ManagedApp

    private var updateCandidate: IPAItem? {
        model.availableUpdate(for: app)
    }

    private var isExpired: Bool {
        guard let expiresAt = app.expiresAt else { return false }
        return expiresAt <= Date()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AppTheme.gradient)
                .frame(width: 46, height: 46)
                .overlay(
                    Text(String(app.name.prefix(1)).uppercased())
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("Версия \(app.version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let expiresAt = app.expiresAt {
                    Text("Подпись до \(expiresAt.shortDateText) • \(expiresAt.remainingText)")
                        .font(.caption2)
                        .foregroundStyle(isExpired ? Color.red : Color.secondary)
                }

                if let update = updateCandidate {
                    Text("Доступно обновление: \(update.version)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }

            Spacer(minLength: 8)

            if let update = updateCandidate {
                Button {
                    model.startInstall(update)
                } label: {
                    Text("Обновить")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.installState?.phase.isWorking == true)
            }
        }
        .padding(.vertical, 4)
    }
}
