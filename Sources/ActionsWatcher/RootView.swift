import ActionsWatcherCore
import SwiftUI

/// The popover. Its width is fixed and its height follows the content.
struct RootView: View {
    @ObservedObject var store: MonitorStore
    @State private var contentHeight: CGFloat = 240
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let selectedRun = store.selectedRun {
                RunDetailView(store: store, record: selectedRun, contentHeight: $contentHeight).id(selectedRun.id)
            } else {
                switch store.screen {
                case .onboarding: OnboardingView(store: store, contentHeight: $contentHeight)
                case .repositories: SetupRepositoriesView(store: store)
                case .dashboard: DashboardView(store: store, contentHeight: $contentHeight)
                }
            }
        }
        .frame(width: Theme.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea() }
        .font(.callout)
        .tint(Theme.accent)
        .environment(\.panelIsActive, store.isPanelVisible)
        .transaction { transaction in
            if !store.isPanelVisible || reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}

/// The title line of every screen of the panel.
struct PanelHeader<Leading: View, Detail: View, Actions: View>: View {
    let title: String
    @ViewBuilder let leading: Leading
    @ViewBuilder let detail: Detail
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 4) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(1).help(title).accessibilityAddTraits(.isHeader)
                detail.font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            actions
        }.padding(.top, 12).padding(.trailing, 12)
    }
}

/// Everything that does not deserve a permanent button.
struct MoreMenu: View {
    @ObservedObject var store: MonitorStore
    var body: some View {
        Menu {
            if store.isConnected {
                Button("Ajustes…") { store.openSettings(.general) }.keyboardShortcut(",")
                Button("Repositorios…") { store.openSettings(.repositories) }
                Divider()
            }
            if store.isDemo { Button("Conectar mi cuenta") { store.exitDemo() }; Divider() }
            Button("Salir de ActionsWatcher") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle").font(.headline.weight(.medium))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 28, height: 28).tint(Color.primary)
            .help("Más opciones").accessibilityLabel("Más opciones")
    }
}
