import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var store: MonitorStore
    @State private var confirmSignOut = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                PageHeading(title: "A tu ritmo", subtitle: "Un poco de calma para tu barra de menús.") { store.screen = .dashboard }
                if let error = store.errorMessage { ErrorBanner(message: error) { store.errorMessage = nil } }

                VStack(alignment: .leading, spacing: 15) {
                    SectionLabel(title: "MONITOREO")
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Actualizar cada").font(.system(size: 12, weight: .medium))
                            Text("Cada 10 s mientras algo está en curso.").font(.system(size: 10)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Picker("Intervalo", selection: $store.refreshInterval) {
                            Text("15 segundos").tag(15)
                            Text("30 segundos").tag(30)
                            Text("1 minuto").tag(60)
                            Text("2 minutos").tag(120)
                        }.labelsHidden().frame(width: 125).handCursor()
                            .onChange(of: store.refreshInterval) { _, _ in store.persistSettings() }
                    }
                    Divider().overlay(Theme.border)
                    Toggle(isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) })) {
                        Text("Abrir al iniciar sesión").font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                    }.toggleStyle(.switch).controlSize(.small).handCursor()
                }.surface()

                VStack(alignment: .leading, spacing: 16) {
                    SectionLabel(title: "NOTIFICACIONES")
                    toggle("Cuando algo falle o se quede colgado", "xmark.circle", $store.notifyFailures)
                    toggle("Cuando un release te espere o llegue a producción", "arrow.up.circle", $store.notifyTurns)
                    toggle("Cada vez que algo termine bien", "checkmark.circle", $store.notifySuccesses)
                    toggle("Mostrar la causa del fallo en el aviso", "text.alignleft", $store.notifyCause)
                    Text("La causa sale del log y puede verse en la pantalla de bloqueo, según tus ajustes de macOS.")
                        .font(.system(size: 10)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    if store.notificationStatus == .notDetermined {
                        Button("Activar notificaciones en macOS") { Task { await store.requestNotifications() } }
                            .font(.system(size: 11)).foregroundStyle(Theme.accent).buttonStyle(HandButtonStyle())
                    } else if store.notificationStatus == .denied {
                        Text("Notificaciones desactivadas en macOS. Puedes habilitarlas en Ajustes del Sistema → Notificaciones → ActionsWatcher.")
                            .font(.system(size: 10)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label("Notificaciones autorizadas", systemImage: "checkmark").font(.system(size: 10)).foregroundStyle(Theme.success)
                    }
                }.surface()

                VStack(alignment: .leading, spacing: 13) {
                    SectionLabel(title: "CLAUDE CODE")
                    Text("Abre Claude en tu copia local del repositorio. Si no la encuentra, elige la carpeta.")
                        .font(.system(size: 10)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(store.selectedRepositories.sorted(), id: \.self) { repository in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(repository).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                Text(store.clonePaths[repository].map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Automático")
                                    .font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.head)
                            }
                            Spacer(minLength: 4)
                            if store.clonePaths[repository] != nil {
                                Button("Quitar") { store.setClonePath(nil, for: repository) }
                                    .buttonStyle(HandButtonStyle()).foregroundStyle(Theme.secondary)
                                    .accessibilityLabel("Quitar carpeta de \(repository)")
                            }
                            Button("Elegir…") { chooseFolder(for: repository) }
                                .buttonStyle(HandButtonStyle()).foregroundStyle(Theme.accent)
                                .accessibilityLabel("Elegir carpeta de \(repository)")
                        }.font(.system(size: 11))
                    }
                }.surface()

                VStack(alignment: .leading, spacing: 13) {
                    SectionLabel(title: "CUENTA")
                    HStack {
                        Label(store.user.map { "@\($0)" } ?? "GitHub", systemImage: "person.crop.circle")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button(store.isDemo ? "Salir de demo" : "Desconectar") {
                            if store.isDemo { store.exitDemo() } else { confirmSignOut = true }
                        }.font(.system(size: 11)).buttonStyle(HandButtonStyle()).foregroundStyle(Theme.failure)
                    }
                    Text("La app solo lee la API de GitHub y no modifica tus repositorios. El contexto de un fallo sale de aquí únicamente cuando eliges abrir Claude o copiarlo.")
                        .font(.system(size: 10)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }.surface()
                Text("ACTIONSWATCHER  /  \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")").font(.system(size: 8, weight: .medium, design: .monospaced))
                    .tracking(1.8).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).padding(.vertical, 3)
            }.padding(22)
        }.scrollIndicators(.never)
            .task { await store.updateNotificationStatus() }
            .alert("¿Desconectar tu cuenta?", isPresented: $confirmSignOut) {
                Button("Cancelar", role: .cancel) {}
                Button("Desconectar", role: .destructive) { store.signOut() }
            } message: { Text("Se eliminarán de esta app el token guardado y los repositorios seleccionados. Tu sesión de GitHub CLI se conserva.") }
    }

    private func toggle(_ title: String, _ symbol: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { Label(title, systemImage: symbol).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).controlSize(.small).handCursor()
            .onChange(of: value.wrappedValue) { _, _ in store.persistSettings() }
    }

    private func chooseFolder(for repository: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = "Elige la copia local de \(repository)"; panel.prompt = "Usar carpeta"
        if panel.runModal() == .OK, let url = panel.url { store.setClonePath(url.path, for: repository) }
    }
}
