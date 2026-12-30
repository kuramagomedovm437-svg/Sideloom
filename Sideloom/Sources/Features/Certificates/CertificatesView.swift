import SwiftUI
import UniformTypeIdentifiers

struct CertificatesView: View {
    @EnvironmentObject private var model: AppModel

    @State private var showP12Importer = false
    @State private var showProfileImporter = false
    @State private var pendingP12: PendingP12?
    @State private var p12Password = ""

    private var p12Types: [UTType] {
        var types: [UTType] = [.data]
        for ext in ["p12", "pfx"] {
            if let type = UTType(filenameExtension: ext) { types.insert(type, at: 0) }
        }
        return types
    }

    private var profileTypes: [UTType] {
        var types: [UTType] = [.data]
        for ext in ["mobileprovision", "provisionprofile"] {
            if let type = UTType(filenameExtension: ext) { types.insert(type, at: 0) }
        }
        return types
    }

    private var readyText: String {
        if model.isCustomSigningReady {
            return "Готово к подписи: \(model.activeCertificate?.commonName ?? "сертификат")"
        }
        return "Добавьте .p12 и .mobileprovision, чтобы подписывать IPA без Apple ID."
    }

    var body: some View {
        List {
            Section {
                Picker("Способ подписи", selection: $model.signingMode) {
                    ForEach(SigningMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Label(readyText, systemImage: model.isCustomSigningReady ? "checkmark.seal.fill" : "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(model.isCustomSigningReady ? .green : .secondary)
            } header: {
                Text("Способ подписи")
            } footer: {
                Text("«Apple ID» — подпись и установка через Sideloom Helper с вашим Apple ID. «Свой сертификат» — IPA подписывается прямо на iPhone сертификатом .p12 и профилем .mobileprovision, а помощник только устанавливает готовый файл.")
            }

            Section {
                if model.certificates.isEmpty {
                    Text("Сертификат не добавлен.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.certificates) { certificate in
                        Button {
                            model.selectCertificate(certificate)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: model.selectedCertificateID == certificate.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(model.selectedCertificateID == certificate.id ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(certificate.commonName)
                                        .foregroundStyle(.primary)
                                    Text(certificate.fileName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                model.removeCertificate(certificate)
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                    }
                }
                Button {
                    showP12Importer = true
                } label: {
                    Label("Импортировать .p12", systemImage: "plus.circle")
                }
            } header: {
                Text("Сертификат подписи")
            } footer: {
                Text("Поддерживаются файлы .p12 и .pfx. Пароль от .p12 хранится в связке ключей iPhone и никуда не отправляется.")
            }

            Section {
                if model.profiles.isEmpty {
                    Text("Профиль не добавлен.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.profiles) { profile in
                        Button {
                            model.selectProfile(profile)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: model.selectedProfileID == profile.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(model.selectedProfileID == profile.id ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .foregroundStyle(.primary)
                                    Text("Team \(profile.teamID) • \(profile.appIdentifier)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let expiration = profile.expirationDate {
                                        Text("Профиль: \(expiration.shortDateText)")
                                            .font(.caption2)
                                            .foregroundStyle(expiration < Date() ? .red : .secondary)
                                    }
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                model.removeProfile(profile)
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                    }
                }
                Button {
                    showProfileImporter = true
                } label: {
                    Label("Импортировать .mobileprovision", systemImage: "plus.circle")
                }
            } header: {
                Text("Профиль provisioning")
            } footer: {
                Text("Профиль должен содержать UDID этого iPhone в списке устройств. Сертификат в .p12 должен соответствовать команде разработчиков из профиля.")
            }

            Section {
                Text("1. Добавьте .p12 и введите пароль.\n2. Добавьте .mobileprovision.\n3. Выберите способ подписи «Свой сертификат».\n4. На вкладке «Установка» нажмите «Установить» — подпись выполнится на iPhone, а готовый IPA уйдёт в Sideloom Helper для установки на подключённый телефон.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Как это работает")
            }
        }
        .navigationTitle("Сертификаты")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showP12Importer, allowedContentTypes: p12Types, allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                p12Password = ""
                pendingP12 = PendingP12(url: url)
            }
        }
        .fileImporter(isPresented: $showProfileImporter, allowedContentTypes: profileTypes, allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.importProfile(from: url)
            }
        }
        .sheet(item: $pendingP12) { pending in
            NavigationStack {
                Form {
                    Section {
                        SecureField("Пароль от .p12", text: $p12Password)
                            .textContentType(.password)
                    } header: {
                        Text(pending.url.lastPathComponent)
                    } footer: {
                        Text("Оставьте поле пустым, если у сертификата нет пароля.")
                    }
                    Section {
                        Button("Импортировать") {
                            let password = p12Password
                            pendingP12 = nil
                            DispatchQueue.main.async {
                                model.importCertificate(from: pending.url, password: password)
                            }
                        }
                        .disabled(false)
                    }
                }
                .navigationTitle("Пароль сертификата")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { pendingP12 = nil }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}

private struct PendingP12: Identifiable {
    let id = UUID()
    let url: URL
}
