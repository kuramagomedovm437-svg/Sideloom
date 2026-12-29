import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var model: AppModel

    @State private var email = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var savedNotice = false

    private var canSave: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (!password.isEmpty || model.hasSavedPassword)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.gradient)
                        .frame(width: 48, height: 48)
                        .overlay(
                            Image(systemName: model.accountEmail.isEmpty ? "person.crop.circle" : "person.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.accountEmail.isEmpty ? "Apple ID не добавлен" : "Apple ID сохранён")
                            .font(.headline)
                        Text(model.accountEmail.isEmpty ? "Нужен для подписи IPA" : model.accountEmail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                TextField("Apple ID (email)", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField(
                    model.hasSavedPassword ? "Новый пароль (необязательно)" : "Пароль",
                    text: $password
                )
                .textContentType(.password)
            } header: {
                Text("Учётная запись")
            } footer: {
                Text("Пароль передаётся только локальному помощнику Sideloom Helper на вашем ПК для входа в Apple и выпуска сертификата. На iPhone он хранится в связке ключей; при включённом WireGuard трафик до ПК идёт через туннель.")
            }

            Section {
                Button {
                    save()
                } label: {
                    HStack {
                        Spacer()
                        Text("Сохранить")
                        Spacer()
                    }
                }
                .disabled(!canSave)

                if savedNotice {
                    Label("Данные сохранены", systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } footer: {
                Text("Код двухфакторной аутентификации Apple запрашивается во время установки IPA.")
            }

            if !model.accountEmail.isEmpty || model.hasSavedPassword {
                Section {
                    Button("Удалить Apple ID и пароль", role: .destructive) {
                        model.signOut()
                        email = ""
                        password = ""
                        errorMessage = nil
                        savedNotice = false
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Аккаунт")
        .onAppear {
            if email.isEmpty {
                email = model.accountEmail
            }
        }
    }

    private func save() {
        errorMessage = nil
        savedNotice = false
        do {
            try model.saveCredentials(
                email: email,
                password: password.isEmpty ? nil : password
            )
            password = ""
            email = model.accountEmail
            savedNotice = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
