import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isPreparingWireGuard = false
    @State private var isExportingConfig = false
    @State private var configText = ""

    private let helperReleaseURL = URL(string: "https://github.com/kuramagomedovm437-svg/Sideloom/releases/latest")!

    var body: some View {
        List {
            certificatesSection
            connectionSection
            wireGuardSection
            aboutSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Настройки")
        .fileExporter(
            isPresented: $isExportingConfig,
            document: WireGuardDocument(text: configText),
            contentType: .plainText,
            defaultFilename: "Sideloom.conf"
        ) { result in
            switch result {
            case .success:
                var message = "Файл Sideloom.conf сохранён. Импортируйте его в приложении WireGuard на iPhone и включите туннель."
                if let path = model.wireGuardServerConfigPath {
                    message += "\n\nНа ПК импортируйте файл сервера:\n\(path)\nв WireGuard for Windows и включите туннель."
                }
                model.alertMessage = AlertMessage(title: "Конфигурация готова", message: message)
            case .failure(let error):
                model.alertMessage = AlertMessage(
                    title: "Не удалось сохранить файл",
                    message: error.localizedDescription
                )
            }
        }
    }

    // MARK: - Сертификаты

    private var certificatesSection: some View {
        Section {
            NavigationLink {
                CertificatesView()
            } label: {
                HStack(spacing: 12) {
                    AppIconBadge(systemName: "checkmark.seal", size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Сертификаты и профили")
                        Text(model.isCustomSigningReady
                             ? "Свой сертификат готов • \(model.signingMode.title)"
                             : "Способ подписи: \(model.signingMode.title)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Подпись IPA")
        } footer: {
            Text("Импортируйте .p12 и .mobileprovision, чтобы подписывать IPA на устройстве собственным сертификатом.")
        }
    }

    // MARK: - Локальное подключение

    private var connectionSection: some View {
        Section {
            TextField("http://192.168.1.50:8787", text: $model.helperURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button {
                Task { await model.checkHelper() }
            } label: {
                HStack {
                    if model.isCheckingHelper {
                        ProgressView()
                    } else {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                    }
                    Text("Проверить подключение")
                }
            }
            .disabled(model.isCheckingHelper)

            if let status = model.helperStatus {
                Label("Помощник на связи • версия \(status.version)", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
                if let device = status.device {
                    Label("iPhone: \(device.name), iOS \(device.version)", systemImage: "iphone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label("iPhone не найден — подключите его по USB и доверьте компьютеру", systemImage: "iphone.slash")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } else if let message = model.helperMessage {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Link(destination: helperReleaseURL) {
                Label("Скачать Sideloom Helper для ПК", systemImage: "desktopcomputer")
            }
        } header: {
            Text("Локальное подключение")
        } footer: {
            Text("Запустите Sideloom Helper на компьютере с установленным iTunes или «Apple Devices», подключите iPhone по USB и доверьте компьютеру. Укажите адрес помощника: IP-адрес компьютера в вашей Wi‑Fi сети и порт 8787. Порт должен быть разрешён в брандмауэре Windows.")
        }
    }

    // MARK: - WireGuard

    private var wireGuardSection: some View {
        Section {
            Button {
                prepareConfig()
            } label: {
                HStack {
                    if isPreparingWireGuard {
                        ProgressView()
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }
                    Text(isPreparingWireGuard ? "Готовим конфигурацию…" : "Скачать WireGuard-конфигурацию")
                }
            }
            .disabled(isPreparingWireGuard)

            if let path = model.wireGuardServerConfigPath {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Файл сервера на ПК")
                        .font(.caption.weight(.semibold))
                    Text(path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("WireGuard")
        } footer: {
            Text("Кнопка создаёт ключи WireGuard для iPhone, добавляет телефон как peer в Sideloom Helper и сохраняет файл Sideloom.conf через приложение «Файлы». Импортируйте Sideloom.conf в WireGuard на iPhone, а wireguard-server.conf — в WireGuard for Windows на компьютере. После включения туннеля помощник доступен по адресу http://10.7.0.1:8787, даже если Wi‑Fi сменится. Ключи WireGuard хранятся в связке ключей iPhone.")
        }
    }

    private func prepareConfig() {
        isPreparingWireGuard = true
        Task {
            let text = await model.prepareWireGuardConfig()
            isPreparingWireGuard = false
            if let text {
                configText = text
                isExportingConfig = true
            }
        }
    }

    // MARK: - О приложении

    private var aboutSection: some View {
        Section {
            LabeledContent("Версия", value: "1.0.0")
            LabeledContent("Установка", value: "Sideloom Helper на ПК")
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text("Sideloom — менеджер установки IPA. Само приложение не подписывает и не устанавливает приложения: вход в Apple ID, выпуск сертификата и установка выполняются на компьютере в Sideloom Helper. Пароль Apple ID и ключи WireGuard хранятся в связке ключей iPhone, список IPA — локально.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("О приложении")
        }
    }
}
