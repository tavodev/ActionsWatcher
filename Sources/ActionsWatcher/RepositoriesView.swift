import ActionsWatcherCore
import SwiftUI

/// Last step of the first setup, inside the panel.
struct SetupRepositoriesView: View {
    @ObservedObject var store: MonitorStore
    var body: some View {
        VStack(spacing: 12) {
            PanelHeader(title: "Elige tus repositorios") { EmptyView() } detail: { Text("Puedes cambiarlos después en Ajustes.") } actions: { MoreMenu(store: store) }
                .padding(.leading, 16)
            RepositoryPicker(store: store).frame(height: 360).padding(.horizontal, 16)
            Button("Continuar") { store.screen = .dashboard; Task { await store.refresh(force: true) } }
                .buttonStyle(ActionButtonStyle(prominent: true, wide: true)).disabled(store.selectedRepositories.isEmpty)
                .padding(.horizontal, 16).padding(.bottom, 16)
        }
    }
}

/// One field that searches and adds. Changes apply at once.
struct RepositoryPicker: View {
    @ObservedObject var store: MonitorStore
    @State private var search = ""
    @State private var isAdding = false
    /// What was selected when the list opened stays on top. Rows never move while they are being clicked.
    @State private var pinned: Set<String> = []

    private var isFull: Bool { store.selectedRepositories.count >= MonitorStore.repositoryLimit }
    private var visible: [Repository] {
        var repositories = store.repositories
        let known = Set(repositories.map(\.fullName))
        for (index, name) in store.selectedRepositories.union(pinned).sorted().enumerated() where !known.contains(name) {
            repositories.append(Repository(id: -index - 1, fullName: name))
        }
        let needle = RepositoryLocator.parse(search) ?? search
        return repositories.filter { needle.isEmpty || $0.fullName.localizedCaseInsensitiveContains(needle) }.sorted {
            let first = pinned.contains($0.fullName), second = pinned.contains($1.fullName)
            return first != second ? first : $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending
        }
    }
    /// A complete name that is not in the list can be added directly.
    private var addable: String? {
        guard let name = RepositoryLocator.parse(search),
              !visible.contains(where: { $0.fullName.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        return name
    }

    var body: some View {
        let visible = visible
        VStack(alignment: .leading, spacing: 8) {
            SearchField(prompt: "Busca o escribe propietario/repositorio", text: $search).onSubmit { add() }
            ErrorBanner(store: store)
            List {
                if let addable {
                    HStack {
                        Label(addable, systemImage: "plus.circle").lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        if isAdding { ProgressView().controlSize(.small) }
                        else { Button("Añadir") { add() }.buttonStyle(ActionButtonStyle()).disabled(isFull) }
                    }
                }
                ForEach(visible, id: \.fullName) { repository in row(repository) }
                if visible.isEmpty && addable == nil {
                    Text(store.isLoadingRepositories ? "Buscando repositorios…" : "No hay coincidencias. Escribe el nombre completo para añadirlo.")
                        .foregroundStyle(Theme.secondary)
                }
                if store.canLoadMoreRepositories {
                    Button(store.isLoadingRepositories ? "Cargando…" : "Cargar más repositorios") { Task { await store.loadMoreRepositories() } }
                        .buttonStyle(ActionButtonStyle()).disabled(store.isLoadingRepositories)
                }
            }.listStyle(.plain).scrollContentBackground(.hidden)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.groupRadius))
                .clipShape(RoundedRectangle(cornerRadius: Theme.groupRadius))
            Text("\(store.selectedRepositories.count) de \(MonitorStore.repositoryLimit) seleccionados" + (isFull ? ". Quita uno para elegir otro." : ""))
                .font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit()
        }
        .onAppear { pinned = store.selectedRepositories }
        .task { await store.loadRepositoriesIfNeeded() }
    }

    private func row(_ repository: Repository) -> some View {
        let selected = store.selectedRepositories.contains(repository.fullName)
        return Toggle(isOn: Binding(get: { selected }, set: { _ in store.toggleRepository(repository.fullName) })) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(repository.name).font(.headline).lineLimit(1)
                    MetaText(AttentionRules.owner(repository.fullName))
                }
                Spacer(minLength: 0)
                if repository.archived { MetaText("Archivado") }
                if repository.isPrivate { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Theme.secondary).help("Privado").accessibilityLabel("Privado") }
            }.padding(.leading, 4).contentShape(Rectangle())
        }.toggleStyle(.checkbox).disabled(isFull && !selected).padding(.vertical, 2)
    }

    private func add() {
        guard !isAdding, let name = addable else { return }
        isAdding = true
        Task {
            if await store.addRepository(name) {
                pinned.formUnion(store.selectedRepositories); search = ""
            }
            isAdding = false
        }
    }
}
