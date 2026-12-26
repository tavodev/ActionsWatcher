import SwiftUI

struct OnboardingView: View {
    @ObservedObject var store: MonitorStore
    @Binding var contentHeight: CGFloat
    @State private var token = ""
    @State private var showToken = false

    var body: some View {
        FittingScroll(height: $contentHeight, maxHeight: Theme.panelMaxHeight) {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                    Text("Haz push. Sigue con lo tuyo.").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("ActionsWatcher vigila tus workflows de GitHub y te avisa si algo falla o si un release te espera.")
                        .foregroundStyle(Theme.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 12)

                VStack(spacing: 8) {
                    Button { Task { await store.connect(token: nil, useCLI: true) } } label: {
                        HStack(spacing: 8) {
                            if store.isConnecting { ProgressView().controlSize(.small) } else { Image(systemName: "terminal") }
                            Text(store.isConnecting ? "Conectando con GitHub…" : "Usar mi sesión de GitHub CLI")
                        }
                    }.buttonStyle(ActionButtonStyle(prominent: true, wide: true)).disabled(store.isConnecting)
                    Button("Conectar con un token personal") { showToken.toggle() }
                        .buttonStyle(ActionButtonStyle(wide: true)).accessibilityValue(showToken ? "Desplegado" : "Contraído")
                    if showToken { tokenForm }
                    ErrorBanner(store: store)
                }

                HStack {
                    Text("Solo lectura y sin servidores intermediarios.").font(.subheadline).foregroundStyle(Theme.secondary)
                    Spacer(minLength: 8)
                    Button("Ver demostración") { store.enterDemo() }.buttonStyle(ActionButtonStyle())
                }
            }.padding(16)
        }
        .overlay(alignment: .topTrailing) { MoreMenu(store: store).padding(8) }
        .onDisappear { token = "" }
    }

    private var tokenForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("Pega tu token de GitHub", text: $token).textFieldStyle(.roundedBorder).onSubmit { connectToken() }
            Text("Permisos de lectura: Actions, Metadata, Contents, Checks y Pull requests, solo en los repositorios que elijas. Se guarda en Keychain.")
                .font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Crear token…") { openGitHub(URL(string: "https://github.com/settings/personal-access-tokens/new")!) }.buttonStyle(ActionButtonStyle())
                Spacer()
                Button("Conectar") { connectToken() }.buttonStyle(ActionButtonStyle())
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isConnecting)
            }
        }.padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.groupRadius))
    }

    private func connectToken() {
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let value = token
        Task { await store.connect(token: value, useCLI: false); if store.isConnected { token = "" } }
    }
}
