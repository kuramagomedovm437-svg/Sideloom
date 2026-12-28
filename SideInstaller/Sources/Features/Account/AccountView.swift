import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var model: AppModel

    private enum Step {
        case email
        case code
        case signedIn
    }

    @State private var step: Step = .email
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var errorMessage: String?

    var body: some View {
        List {
            switch step {
            case .signedIn:
                signedInContent
            case .email, .code:
                signInContent
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Аккаунт")
        .onAppear {
            step = model.accountEmail.isEmpty ? .email : .signedIn
        }
    }

    // MARK: - Signed in (demo)

    @ViewBuilder
    private var signedInContent: some View {
        Section {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppTheme.gradient)
                    .frame(width: 48, height: 48)
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.accountEmail)
                        .font(.headline)
                        .lineLimit(1)
                    Text("Бесплатный сертификат • 7 дней")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }

        Section {
            Button("Выйти из аккаунта", role: .destructive) {
                model.signOut()
                password = ""
                code = ""
                email = ""
                errorMessage = nil
                step = .email
            }
        } footer: {
            Text("Демо-режим: реальная авторизация Apple ID, выпуск сертификата и подпись будут подключены на следующем этапе.")
        }
    }

    // MARK: - Sign in (demo flow)

    @ViewBuilder
    private var signInContent: some View {
        Section {
            TextField("Apple ID (email)", text: $email)
                .keyboardType(.emailAddress)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(step == .code || model.isProcessingAccount)

            SecureField("Пароль", text: $password)
                .textContentType(.password)
                .disabled(step == .code || model.isProcessingAccount)
        } header: {
            Text("Вход в Apple ID")
        } footer: {
            Text("Пароль не сохраняется и никуда не отправляется. Демо-режим: запрос к Apple не выполняется.")
        }

        Section {
            if step == .email {
                Button {
                    requestCode()
                } label: {
                    HStack {
                        Spacer()
                        Text("Продолжить")
                        Spacer()
                    }
                }
                .disabled(email.trimmingCharacters(in: .whitespaces).isEmpty ||
                          password.isEmpty ||
                          model.isProcessingAccount)
            } else {
                TextField("Код из 6 цифр", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .onChange(of: code) { newValue in
                        code = String(newValue.filter(\.isNumber).prefix(6))
                    }

                Button {
                    verifyCode()
                } label: {
                    HStack {
                        Spacer()
                        if model.isProcessingAccount {
                            ProgressView()
                        } else {
                            Text("Подтвердить")
                        }
                        Spacer()
                    }
                }
                .disabled(code.count != 6 || model.isProcessingAccount)

                Button("Изменить Apple ID") {
                    errorMessage = nil
                    code = ""
                    model.resetPendingSignIn()
                    step = .email
                }
                .foregroundStyle(.secondary)
            }
        } header: {
            if step == .code {
                Text("Двухфакторная аутентификация")
            }
        } footer: {
            if step == .code {
                Text("Введите код, который Apple показывает на доверенном устройстве.")
            }
        }

        if let errorMessage {
            Section {
                Label(errorMessage, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    @MainActor
    private func requestCode() {
        errorMessage = nil
        do {
            try model.requestTwoFactorCode(email: email)
            code = ""
            step = .code
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func verifyCode() {
        errorMessage = nil
        Task {
            do {
                try await model.verifyCode(code)
                password = ""
                code = ""
                step = .signedIn
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
