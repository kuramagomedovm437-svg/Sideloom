import SwiftUI
import UniformTypeIdentifiers

struct InstallHomeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showImporter = false

    private var supportedTypes: [UTType] {
        if let ipa = UTType(filenameExtension: "ipa") {
            return [ipa]
        }
        return [.data]
    }

    var body: some View {
        List {
            Section {
                header
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            if model.ipas.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 30))
                            .foregroundStyle(.tertiary)
                        Text("Здесь появятся ваши IPA")
                            .font(.subheadline.weight(.medium))
                        Text("Нажмите «Выбрать IPA» или откройте файл через «Поделиться».")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                }
            } else {
                Section("Мои IPA") {
                    ForEach(model.ipas) { item in
                        IPARow(item: item)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    model.removeIPA(item)
                                } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Установка")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: supportedTypes) { result in
            switch result {
            case .success(let url):
                model.importIPA(from: url)
            case .failure(let error):
                model.alertMessage = AlertMessage(
                    title: "Не удалось открыть файл",
                    message: error.localizedDescription
                )
            }
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            AppIconBadge(systemName: "arrow.down.app.fill", size: 68)
            VStack(spacing: 6) {
                Text("Установить IPA")
                    .font(.title2.bold())
                Text(model.signingMode == .certificate
                     ? "Выберите IPA — Sideloom подпишет его вашим сертификатом прямо на iPhone, а помощник установит готовый файл на подключённый iPhone."
                     : "Выберите IPA — Sideloom Helper на компьютере подпишет его вашим Apple ID и установит на подключённый iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                showImporter = true
            } label: {
                HStack(spacing: 8) {
                    if model.isImportingIPA {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "plus")
                    }
                    Text(model.isImportingIPA ? "Обработка…" : "Выбрать IPA")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isImportingIPA)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
    }
}

private struct IPARow: View {
    @EnvironmentObject private var model: AppModel
    let item: IPAItem

    private var installedApp: ManagedApp? {
        model.apps.first(where: { $0.bundleIdentifier == item.bundleIdentifier })
    }

    private var isUpdate: Bool {
        guard let installed = installedApp else { return false }
        return installed.version != item.version
    }

    private var isBusy: Bool {
        model.installState?.phase.isWorking == true
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.12))
                .frame(width: 46, height: 46)
                .overlay(
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(item.version) • \(item.bundleIdentifier)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(item.fileSize.fileSizeText)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            Button {
                model.startInstall(item)
            } label: {
                Text(isUpdate ? "Обновить" : "Установить")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isBusy)
        }
        .padding(.vertical, 4)
    }
}
