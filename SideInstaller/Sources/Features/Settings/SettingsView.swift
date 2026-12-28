import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("wireguardEnabled") private var wireguardEnabled = false
    @AppStorage("localEndpoint") private var localEndpoint = ""
    @AppStorage("anisetteServer") private var anisetteServer = ""
    @State private var showPairingImporter = false

    private var pairingFileTypes: [UTType] {
        var types: [UTType] = [.data, .propertyList]
        if let pairing = UTType(filenameExtension: "mobiledevicepairing") {
            types.insert(pairing, at: 0)
        }
        return types
    }

    private var wireGuardURL: URL? {
        let url = URL(string: "wireguard://")
        guard let url, UIApplication.shared.canOpenURL(url) else { return nil }
        return url
    }

    var body: some View {
        List {
            connectionSection
            pairingSection
            anisetteSection
            aboutSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Настройки")
        .fileImporter(isPresented: $showPairingImporter, allowedContentTypes: pairingFileTypes) { result in
            switch result {
            case .success(let url):
                model.importPairing(from: url)
            case .failure(let error):
                model.alertMessage = AlertMessage(
                    title: "Не удалось открыть файл",
                    message: error.localizedDescription
                )
            }
        }
    }

    // MARK: - Connection

    private var connectionSection: some View {
        Section {
            Toggle(isOn: $wireguardEnabled) {
                Label("WireGuard-туннель", systemImage: "lock.shield")
            }

            TextField("Локальный адрес, например http://10.7.0.2:8080", text: $localEndpoint)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            if let wireGuardURL {
                Link(destination: wireGuardURL) {
                    Label("Открыть WireGuard", systemImage: "arrow.up.right.square")
                }
            }
        } header: {
            Text("Локальное подключение")
        } footer: {
            Text("Укажите адрес компьютера в вашей WireGuard-сети, где будет запущен локальный помощник. Приложение не создаёт VPN-профиль само — туннель включается в приложении WireGuard. Сейчас это только настройки.")
        }
    }

    // MARK: - Pairing file

    @ViewBuilder
    private var pairingSection: some View {
        Section {
            if let pairing = model.pairing {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pairing.originalName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text("Добавлен \(pairing.importedAt.shortDateText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)

                Button("Заменить pairing-файл") {
                    showPairingImporter = true
                }
                Button("Удалить pairing-файл", role: .destructive) {
                    model.removePairing()
                }
            } else {
                Button {
                    showPairingImporter = true
                } label: {
                    Label("Выбрать pairing-файл", systemImage: "doc.badge.plus")
                }
            }
        } header: {
            Text("Pairing-файл")
        } footer: {
            Text("Нужен для доступа к iPhone. Файл создаётся AltServer или SideStore на компьютере; хранится только внутри приложения.")
        }
    }

    // MARK: - Anisette

    private var anisetteSection: some View {
        Section {
            TextField("URL anisette-сервера", text: $anisetteServer)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Anisette")
        } footer: {
            Text("Сервер, который выдаёт данные anisette для входа в Apple ID. В демо-режиме не используется.")
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            LabeledContent("Версия", value: "0.1.0 (демо)")
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text("Сейчас работают интерфейс, локальная библиотека IPA и список приложений. Вход в Apple ID, подпись, установка и связь с локальным помощником — следующие этапы.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("О приложении")
        }
    }
}
