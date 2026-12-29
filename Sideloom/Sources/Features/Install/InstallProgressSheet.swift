import SwiftUI

struct InstallProgressSheet: View {
    @EnvironmentObject private var model: AppModel
    let fallback: InstallState

    private var state: InstallState {
        model.installState ?? fallback
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state.phase {
                case .waiting:
                    waitingContent
                case .done:
                    doneContent
                case .failed:
                    failedContent
                default:
                    workingContent
                }
            }
            .padding(20)
            .navigationTitle("Установка")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(state.phase.isWorking)
        }
    }

    // MARK: - Заголовок

    private var titleBlock: some View {
        VStack(spacing: 6) {
            Text(state.ipa.name)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("Версия \(state.ipa.version)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Идёт установка

    private var workingContent: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 6)

            progressRing

            titleBlock

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(state.phase.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int((state.progress * 100).rounded()))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: min(max(state.progress, 0), 1))
                Text(state.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

            Spacer()

            Text("Не закрывайте приложение и держите iPhone подключённым к компьютеру.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(Color(.systemGray5), lineWidth: 10)
            Circle()
                .trim(from: 0, to: min(max(state.progress, 0), 1))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.3), value: state.progress)
            Image(systemName: "signature")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        }
        .frame(width: 108, height: 108)
    }

    // MARK: - Ожидание действия

    @ViewBuilder
    private var waitingContent: some View {
        switch state.prompt {
        case .twoFactor(let prompt):
            VStack(spacing: 18) {
                titleBlock
                TwoFactorPromptView(prompt: prompt, isBusy: state.promptBusy, errorText: state.promptError)
                    .id("2fa-\(prompt.numbers.map(\.id))-\(prompt.unknown)-\(prompt.sms)")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .certificates(let certificates):
            VStack(spacing: 18) {
                titleBlock
                CertificatePromptView(certificates: certificates, isBusy: state.promptBusy, errorText: state.promptError)
                    .id(certificates.map(\.serial).joined(separator: ","))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .none:
            VStack(spacing: 18) {
                Spacer()
                ProgressView()
                titleBlock
                Text(state.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
                Button("Отменить установку", role: .destructive) {
                    model.cancelInstall()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Готово

    private var doneContent: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.green)
            titleBlock
            Text(state.message.isEmpty ? "Приложение установлено на iPhone." : state.message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("Подпись действует 7 дней. Чтобы продлить её, установите IPA повторно.")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Spacer()
            Button {
                model.dismissInstall()
            } label: {
                Text("Готово")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Ошибка

    private var failedContent: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.red)
            titleBlock
            ScrollView {
                Text(state.errorText ?? state.message)
                    .font(.footnote)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
            }
            .frame(maxHeight: 220)
            Spacer()
            VStack(spacing: 10) {
                Button {
                    model.startInstall(state.ipa)
                } label: {
                    Text("Повторить")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Закрыть") {
                    model.dismissInstall()
                }
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Двухфакторная аутентификация

private struct TwoFactorPromptView: View {
    @EnvironmentObject private var model: AppModel
    let prompt: TwoFactorPrompt
    let isBusy: Bool
    let errorText: String?

    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Apple запросил подтверждение входа", systemImage: "lock.shield")
                .font(.subheadline.weight(.semibold))

            if let lastError = prompt.lastError, !lastError.isEmpty {
                Text(lastError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if prompt.unknown || prompt.sms {
                Text(prompt.unknown
                     ? "Выберите, куда отправить код подтверждения."
                     : "Код отправлен. Если он не пришёл, запросите его другим способом.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if prompt.unknown {
                    Button {
                        model.requestTwoFactorAction("devices")
                    } label: {
                        Label("На доверенные устройства Apple", systemImage: "iphone.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }

                ForEach(prompt.numbers) { number in
                    Button {
                        model.requestTwoFactorAction("sms", numberID: number.id)
                    } label: {
                        Label("СМС на \(number.title)", systemImage: "message")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
            }

            Divider()

            Text("Введите код из уведомления Apple")
                .font(.subheadline.weight(.semibold))

            TextField("6 цифр", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.title3.monospacedDigit())
                .multilineTextAlignment(.center)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .onChange(of: code) { newValue in
                    let filtered = String(newValue.filter { $0.isNumber }.prefix(6))
                    if filtered != newValue { code = filtered }
                }

            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Button {
                model.submitTwoFactorCode(code)
            } label: {
                HStack {
                    Spacer()
                    if isBusy {
                        ProgressView()
                    } else {
                        Text("Подтвердить код")
                    }
                    Spacer()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(code.count != 6 || isBusy)

            HStack {
                Button("Запросить код ещё раз") {
                    model.requestTwoFactorAction("resend")
                }
                .font(.footnote)
                .disabled(isBusy)

                Spacer()

                Button("Отменить установку", role: .destructive) {
                    model.cancelInstall()
                }
                .font(.footnote)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}

// MARK: - Лимит сертификатов

private struct CertificatePromptView: View {
    @EnvironmentObject private var model: AppModel
    let certificates: [CertificatePrompt]
    let isBusy: Bool
    let errorText: String?

    @State private var selected: Set<String>

    init(certificates: [CertificatePrompt], isBusy: Bool, errorText: String?) {
        self.certificates = certificates
        self.isBusy = isBusy
        self.errorText = errorText
        _selected = State(initialValue: Set(certificates.map(\.serial)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Достигнут лимит сертификатов", systemImage: "exclamationmark.shield")
                .font(.subheadline.weight(.semibold))

            Text("Apple разрешает ограниченное число активных сертификатов разработки. Выберите старые сертификаты, которые можно отозвать, чтобы выпустить новый. Приложения, подписанные ими (например, установленные через Sideloadly), перестанут запускаться до переподписи.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(certificates) { certificate in
                        Button {
                            toggle(certificate.serial)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(certificate.serial) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(certificate.serial) ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(certificate.machineName.isEmpty ? "Сертификат" : certificate.machineName)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(certificate.serial)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.tertiarySystemGroupedBackground))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 220)

            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Button {
                model.submitCertificates(Array(selected))
            } label: {
                HStack {
                    Spacer()
                    if isBusy {
                        ProgressView()
                    } else {
                        Text("Отозвать и продолжить")
                    }
                    Spacer()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(selected.isEmpty || isBusy)

            Button("Отменить установку", role: .destructive) {
                model.cancelInstall()
            }
            .font(.footnote)
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func toggle(_ serial: String) {
        if selected.contains(serial) {
            selected.remove(serial)
        } else {
            selected.insert(serial)
        }
    }
}
