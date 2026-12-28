import SwiftUI

struct InstallProgressSheet: View {
    @EnvironmentObject private var model: AppModel
    let fallback: InstallState

    private var state: InstallState {
        model.installState ?? fallback
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Spacer(minLength: 6)

                progressRing

                VStack(spacing: 6) {
                    Text(state.ipa.name)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Text("Версия \(state.ipa.version)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(state.phase.title)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(Int(state.progress * 100))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: state.progress)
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

                if state.phase == .done {
                    Text("Демо-режим: запись добавлена в локальный список. Реальная подпись и установка ещё не подключены.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Spacer()

                actionButton
            }
            .padding(20)
            .navigationTitle("Установка")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(state.phase.isWorking)
        }
    }

    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(Color(.systemGray5), lineWidth: 10)
            Circle()
                .trim(from: 0, to: state.progress)
                .stroke(
                    state.phase == .failed ? Color.red : Color.accentColor,
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.3), value: state.progress)
            Image(systemName: iconName)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(state.phase == .failed ? Color.red : Color.accentColor)
        }
        .frame(width: 108, height: 108)
    }

    private var iconName: String {
        switch state.phase {
        case .preparing: return "doc.text"
        case .signing: return "signature"
        case .installing: return "arrow.down.circle"
        case .done: return "checkmark"
        case .failed: return "exclamationmark.triangle"
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        switch state.phase {
        case .preparing, .signing, .installing:
            Text("Не закрывайте приложение")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .done:
            Button {
                model.dismissInstall()
            } label: {
                Text("Готово")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        case .failed:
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
    }
}
