import SwiftUI
import UserNotifications

struct GeneralSettings: View {
    @ObservedObject var store: MonitorStore
    @State private var confirmSignOut = false

    var body: some View {
        Form {
            if store.errorMessage != nil { ErrorBanner(store: store) }
            Section {
                Picker("Tema", selection: $store.theme) {
                    ForEach(AppTheme.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
            } footer: { SettingsNote("Automático usa la apariencia de tu Mac.") }
            Section {
                Picker("Actualizar cada", selection: $store.refreshInterval) {
                    Text("15 segundos").tag(15)
                    Text("30 segundos").tag(30)
                    Text("1 minuto").tag(60)
                    Text("2 minutos").tag(120)
                }.onChange(of: store.refreshInterval) { _, _ in store.persistSettings() }
                Toggle("Abrir al iniciar sesión", isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }))
            } footer: { SettingsNote("Mientras algo está en curso, se actualiza al menos cada 10 segundos.") }
            Section {
                LabeledContent {
                    Button(store.isDemo ? "Salir de la demostración" : "Desconectar…") {
                        if store.isDemo { store.exitDemo() } else { confirmSignOut = true }
                    }
                } label: { Label(store.user.map { "@\($0)" } ?? "GitHub", systemImage: "person.crop.circle") }
            } header: { Text("Cuenta") } footer: {
                if store.allowanceDenied {
                    SettingsNote("Tu token no puede leer los minutos de Actions que te quedan. Con GitHub CLI, ejecuta gh auth refresh -h github.com -s user y vuelve a abrir la app. Con un token granular, agrega el permiso de cuenta Plan en modo de lectura.")
                        .textSelection(.enabled)
                }
            }
            Section {} footer: {
                SettingsNote("La app solo lee la API de GitHub y no modifica tus repositorios. Versión \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "de desarrollo").")
            }
        }.formStyle(.grouped)
            .alert("¿Desconectar tu cuenta?", isPresented: $confirmSignOut) {
                Button("Cancelar", role: .cancel) {}
                Button("Desconectar", role: .destructive) { store.signOut() }
            } message: { Text("Se eliminarán de esta app el token guardado y los repositorios seleccionados. Tu sesión de GitHub CLI se conserva.") }
    }
}

struct RepositorySettings: View {
    @ObservedObject var store: MonitorStore
    var body: some View { RepositoryPicker(store: store).padding(20) }
}

struct NotificationSettings: View {
    @ObservedObject var store: MonitorStore

    var body: some View {
        Form {
            if store.notificationStatus == .notDetermined || store.notificationStatus == .denied {
                Section {
                    LabeledContent {
                        Button(store.notificationStatus == .denied ? "Abrir Ajustes del Sistema" : "Activar") { store.enableNotifications() }
                    } label: { Label("Las notificaciones están apagadas en macOS", systemImage: "bell.slash.fill").foregroundStyle(Theme.warning) }
                }
            }
            Section("Avisar") {
                toggle("Cuando algo falle o se quede colgado", $store.notifyFailures)
                toggle("Cuando un release te espere o llegue a producción", $store.notifyTurns)
                toggle("Cada vez que algo termine bien", $store.notifySuccesses)
            }
            Section {
                toggle("Mostrar la causa del fallo en el aviso", $store.notifyCause)
            } footer: { SettingsNote("La causa sale del log y puede verse en la pantalla de bloqueo, según tus ajustes de macOS.") }
        }.formStyle(.grouped).task { await store.updateNotificationStatus() }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).onChange(of: value.wrappedValue) { _, _ in store.persistSettings() }
    }
}

struct ClaudeSettings: View {
    @ObservedObject var store: MonitorStore

    var body: some View {
        Form {
            Section {
                if store.selectedRepositories.isEmpty { Text("Primero elige un repositorio.").foregroundStyle(Theme.secondary) }
                ForEach(store.selectedRepositories.sorted(), id: \.self) { repository in
                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.clonePaths[repository] != nil {
                                Button("Quitar") { store.setClonePath(nil, for: repository) }.accessibilityLabel("Quitar carpeta de \(repository)")
                            }
                            Button("Elegir…") { chooseFolder(for: repository) }.accessibilityLabel("Elegir carpeta de \(repository)")
                        }
                    } label: {
                        Text(store.shortName(repository)).lineLimit(1).truncationMode(.middle)
                        Text(store.clonePaths[repository].map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Automático")
                            .lineLimit(1).truncationMode(.head)
                    }
                }
            } header: { Text("Copias locales") } footer: {
                SettingsNote("Claude se abre donde lo usaste por última vez en cada repositorio. Si no lo encuentra, elige la carpeta. El contexto de un fallo sale de la app solo cuando abres Claude o lo copias.")
            }
        }.formStyle(.grouped)
    }

    private func chooseFolder(for repository: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = "Elige la copia local de \(repository)"; panel.prompt = "Usar carpeta"
        if panel.runModal() == .OK, let url = panel.url { store.setClonePath(url.path, for: repository) }
    }
}

private struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
