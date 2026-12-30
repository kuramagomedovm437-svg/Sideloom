import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView(selection: $model.selectedTab) {
            NavigationStack {
                InstallHomeView()
            }
            .tabItem {
                Label("Установка", systemImage: "arrow.down.app")
            }
            .tag(AppTab.install)

            NavigationStack {
                AppsView()
            }
            .tabItem {
                Label("Приложения", systemImage: "square.stack.3d.up")
            }
            .tag(AppTab.apps)

            NavigationStack {
                ScannerView()
            }
            .tabItem {
                Label("Сканер", systemImage: "magnifyingglass.circle")
            }
            .tag(AppTab.scanner)

            NavigationStack {
                AccountView()
            }
            .tabItem {
                Label("Аккаунт", systemImage: "person.crop.circle")
            }
            .tag(AppTab.account)

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("Настройки", systemImage: "gearshape")
            }
            .tag(AppTab.settings)
        }
        .tint(Color.accentColor)
        .sheet(item: $model.installState) { state in
            InstallProgressSheet(fallback: state)
                .environmentObject(model)
        }
        .alert(item: $model.alertMessage) { message in
            Alert(
                title: Text(message.title),
                message: Text(message.message),
                dismissButton: .default(Text("Понятно"))
            )
        }
    }
}

enum AppTheme {
    static let gradient = LinearGradient(
        colors: [Color.accentColor, Color(red: 0.56, green: 0.27, blue: 0.94)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

struct AppIconBadge: View {
    let systemName: String
    var size: CGFloat = 46

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(AppTheme.gradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }
}
