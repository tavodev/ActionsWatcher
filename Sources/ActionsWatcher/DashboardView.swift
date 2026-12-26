import ActionsWatcherCore
import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: MonitorStore
    private var active: [RunRecord] { store.visibleRecords.filter { $0.run.state.isActive } }
    private var recent: [RunRecord] { store.visibleRecords.filter { !$0.run.state.isActive } }

    var body: some View {
        VStack(spacing: 14) {
            summary.padding(.horizontal, 22).padding(.top, 18)
            segments(DashboardTab.allCases, selection: store.tab, title: \.rawValue) { store.tab = $0 }.padding(.horizontal, 22)
            if store.tab == .history { historyControls }
            ScrollView {
                LazyVStack(spacing: 11) {
                    banners
                    if store.selectedRepositories.isEmpty { emptyRepositories }
                    else if store.tab == .now { inbox }
                    else { history }
                }.padding(.horizontal, 22).padding(.bottom, 20)
            }.scrollIndicators(.never)
        }
    }

    // MARK: - Now

    @ViewBuilder private var inbox: some View {
        let turns = store.turns, onTheWay = store.trainsOnTheWay, others = store.otherActiveRuns
        if !store.attention.isEmpty {
            SectionLabel(title: "NECESITA TU ATENCIÓN", trailing: "\(store.attention.count)").padding(.top, 2)
            ForEach(store.attention) { FailureCard(store: store, item: $0) }
        }
        if !turns.isEmpty {
            SectionLabel(title: "TE TOCA", trailing: "\(turns.count)").padding(.top, 6)
            ForEach(turns) { TrainCard(store: store, train: $0) }
        }
        if !onTheWay.isEmpty {
            SectionLabel(title: "EN CAMINO", trailing: "\(onTheWay.count)").padding(.top, 6)
            ForEach(onTheWay) { TrainCard(store: store, train: $0) }
        }
        if !others.isEmpty {
            SectionLabel(title: "EN CURSO", trailing: "\(others.count)").padding(.top, 6)
            ForEach(others) { row($0) }
        }
        if store.attention.isEmpty && turns.isEmpty && onTheWay.isEmpty && others.isEmpty {
            if store.records.isEmpty { emptyRuns }
            else {
                EmptyState(symbol: "checkmark.circle", title: "Nada pendiente",
                    message: "Te avisaremos si algo falla o cuando un release te espere.") {
                    Button("Ver historial") { store.tab = .history }.buttonStyle(CardButton())
                }
            }
        }
    }

    // MARK: - History

    private var historyControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Buscar repositorio, rama o workflow…", text: $store.search)
                    .textFieldStyle(.plain).font(.system(size: 11))
                if !store.search.isEmpty {
                    Button { store.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(HandButtonStyle()).foregroundStyle(Theme.muted).accessibilityLabel("Limpiar búsqueda")
                }
            }
            HStack(spacing: 6) {
                ForEach(RunFilter.allCases, id: \.self) { filter in
                    Button(filter.rawValue) { store.filter = filter }
                        .buttonStyle(HandButtonStyle()).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(store.filter == filter ? Theme.primary : Theme.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(store.filter == filter ? Theme.raised : .clear, in: Capsule())
                        .accessibilityAddTraits(store.filter == filter ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 22)
    }

    @ViewBuilder private var history: some View {
        if store.visibleRecords.isEmpty { emptyRuns }
        else {
            if store.filter == .all && store.search.isEmpty { RunActivityStrip(records: store.records) { store.selectRun($0) } }
            if !active.isEmpty {
                SectionLabel(title: "EN CURSO", trailing: "\(active.count)").padding(.top, 2)
                ForEach(active) { record in row(record) }
            }
            if !recent.isEmpty {
                SectionLabel(title: store.filter == .failed ? "FALLIDAS" : "TERMINADAS", trailing: "\(recent.count)")
                    .padding(.top, active.isEmpty ? 2 : 8)
                ForEach(recent) { record in row(record) }
            }
        }
    }

    // MARK: - Shared

    @ViewBuilder private var banners: some View {
        if let error = store.errorMessage { ErrorBanner(message: error) { store.errorMessage = nil } }
        if let message = store.connectionMessage {
            ErrorBanner(message: store.needsSignIn ? message : "\(message) Mostramos el último estado conocido.")
            if store.needsSignIn {
                Button("Reintentar conexión") { Task { await store.refresh(force: true) } }.buttonStyle(CardButton(prominent: true))
            }
        } else if let failed = store.repositoryErrors.sorted(by: { $0.key < $1.key }).first {
            ErrorBanner(message: "\(failed.key): \(failed.value)" + (store.repositoryErrors.count > 1 ? " Hay \(store.repositoryErrors.count - 1) más sin actualizar." : ""))
        }
        // Silence only means "all good" if alerts can actually arrive.
        if !store.isDemo, store.tab == .now, store.notificationStatus == .notDetermined || store.notificationStatus == .denied {
            HStack(spacing: 10) {
                Image(systemName: "bell.slash").foregroundStyle(Theme.warning)
                Text("Las notificaciones están apagadas.").font(.system(size: 11))
                Spacer(minLength: 0)
                Button(store.notificationStatus == .denied ? "Abrir Ajustes" : "Activar") {
                    if store.notificationStatus == .denied {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    } else { Task { await store.requestNotifications() } }
                }.buttonStyle(CardButton())
            }.padding(12).background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        if store.isDemo {
            Text("Vista de demostración · los estados no se actualizan.")
                .font(.system(size: 10)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func segments<T: Hashable>(_ options: [T], selection: T, title: KeyPath<T, String>, select: @escaping (T) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                Button { select(option) } label: {
                    Text(option[keyPath: title]).font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(selection == option ? Theme.primary : Theme.secondary)
                        .background(selection == option ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }.buttonStyle(HandButtonStyle()).accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }.padding(4).background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 12) {
            StatusIcon(state: store.summary, size: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(.system(size: 17, weight: .semibold)).tracking(-0.4)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }

    private var headline: String {
        let urgent = store.urgentCount, turns = store.turns.count
        if urgent > 0 { return urgent == 1 ? "Un fallo necesita tu atención" : "\(urgent) fallos necesitan tu atención" }
        if turns > 0 { return turns == 1 ? "Un cambio te espera" : "\(turns) cambios te esperan" }
        if store.activeCount > 0 { return "Todo en marcha" }
        return store.records.isEmpty ? "Tu próximo push empieza aquí" : "Todo en verde"
    }

    private var detail: String {
        var parts = ["\(store.selectedRepositories.count) \(store.selectedRepositories.count == 1 ? "repositorio" : "repositorios")"]
        if store.activeCount > 0 { parts.append("\(store.activeCount) en curso") }
        if store.urgentCount > 0, !store.turns.isEmpty { parts.append(store.turns.count == 1 ? "un cambio te espera" : "\(store.turns.count) cambios te esperan") }
        return parts.joined(separator: " · ")
    }

    private func row(_ record: RunRecord) -> some View {
        Button { store.selectRun(record) } label: {
            RunRow(record: record, stale: store.repositoryErrors[record.repository] != nil)
        }.buttonStyle(HandButtonStyle()).accessibilityLabel("\(record.repository), \(record.run.workflowName) número \(record.run.runNumber), \(record.run.title), rama \(record.run.headBranch ?? "desconocida"), \(record.run.state.label). Ver jobs y pasos")
    }

    private var emptyRepositories: some View {
        EmptyState(symbol: "square.stack.3d.up", title: "Elige qué quieres seguir", message: "Tus workflows aparecerán aquí después de seleccionar un repositorio.") {
            Button("Elegir repositorios") { store.screen = .repositories }.buttonStyle(AccentButton())
        }
    }

    private var emptyRuns: some View {
        EmptyState(symbol: store.isRefreshing ? "arrow.clockwise" : "tray", title: store.isRefreshing ? "Buscando ejecuciones…" : "Sin ejecuciones aquí",
            message: store.search.isEmpty && store.filter == .all ? "Cuando ejecutes un workflow, podrás seguirlo desde aquí." : "Prueba con otro filtro o término de búsqueda.") { EmptyView() }
    }
}

struct RunRow: View {
    let record: RunRecord
    var stale = false
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusIcon(state: record.run.state, size: 18).padding(.top, 2)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(record.run.workflowName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(stale ? "Sin actualizar" : record.run.state.label)
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(stale ? Theme.warning : record.run.state.color)
                }
                Text(record.repository).font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.secondary).lineLimit(1)
                Text(record.run.title).font(.system(size: 11)).foregroundStyle(Theme.secondary.opacity(0.85)).lineLimit(1)
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 9))
                    Text(record.run.headBranch ?? "sin rama").lineLimit(1).truncationMode(.middle)
                    Text("· #\(record.run.runNumber)")
                    Spacer(minLength: 4)
                    Image(systemName: "stopwatch").font(.system(size: 9))
                    LiveClock { now in
                        Text(elapsed(record.run, now: now)).monospacedDigit()
                    }
                }.font(.system(size: 9)).foregroundStyle(Theme.muted)
            }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(hovering ? Theme.accent.opacity(0.22) : Theme.border))
            .contentShape(RoundedRectangle(cornerRadius: 11)).onHover { hovering = $0 }
    }
}

struct EmptyState<Action: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder let action: () -> Action
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 29, weight: .light)).foregroundStyle(Theme.accent).padding(.top, 28)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(message).font(.system(size: 11)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }.padding(24).frame(maxWidth: .infinity)
    }
}
