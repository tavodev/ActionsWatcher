import ActionsWatcherCore
import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: MonitorStore
    @Binding var contentHeight: CGFloat

    var body: some View {
        VStack(spacing: 12) {
            PanelHeader(title: title) { EmptyView() } detail: {
                LiveClock(every: 5) { Text(detail(now: $0)) }
            } actions: {
                if !store.isDemo {
                    if store.isRefreshing { ProgressView().controlSize(.small).frame(width: 28, height: 28).accessibilityLabel("Actualizando") }
                    else { IconButton(symbol: "arrow.clockwise", label: "Actualizar ahora (⌘R)") { Task { await store.refresh(force: true) } } }
                }
                MoreMenu(store: store)
            }.padding(.leading, 16)
            Picker("Vista", selection: $store.tab) {
                ForEach(DashboardTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16)
            if store.tab == .history { HistoryView(store: store) }
            else {
                FittingScroll(height: $contentHeight, maxHeight: Theme.panelMaxHeight - 92 - (currentAllowance == nil ? 0 : AllowanceFooter.height)) {
                    VStack(spacing: 12) { inbox }.padding(.horizontal, 16).padding(.bottom, 16)
                }
                if let currentAllowance { AllowanceFooter(store: store, allowance: currentAllowance).padding(.top, -12) }
            }
        }
    }

    /// Last month's numbers say nothing about this one.
    private var currentAllowance: ActionsAllowance? { store.allowance.flatMap { $0.resetsAt > .now ? $0 : nil } }

    // MARK: - Now

    @ViewBuilder private var inbox: some View {
        ErrorBanner(store: store)
        if let dismissal = store.lastDismissal {
            HStack {
                Text(dismissal.message).lineLimit(1)
                Spacer()
                Button("Deshacer") { store.restore(dismissal.key) }.buttonStyle(ActionButtonStyle())
            }.padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 8)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.groupRadius))
        }
        trouble
        if store.selectedRepositories.isEmpty {
            EmptyState(symbol: "square.stack.3d.up", title: "Elige qué quieres seguir", message: "Tus ejecuciones aparecerán aquí cuando elijas un repositorio.") {
                Button("Elegir repositorios") { store.openSettings(.repositories) }.buttonStyle(ActionButtonStyle(prominent: true))
            }
        } else {
            if !store.attention.isEmpty { RowGroup(title: "Requiere atención", items: store.attention) { FailureRow(store: store, item: $0) } }
            if !store.turns.isEmpty { RowGroup(title: "Te toca", items: store.turns) { TrainRow(store: store, train: $0) } }
            if !store.activeItems.isEmpty {
                RowGroup(title: "En curso", items: store.activeItems) { item in
                    switch item {
                    case .train(let train): TrainRow(store: store, train: train)
                    case .run(let record): RunRow(store: store, record: record)
                    }
                }
            }
            if !store.liveTrains.isEmpty { RowGroup(title: "Recién publicado", items: store.liveTrains) { TrainRow(store: store, train: $0) } }
            if nothingToShow { calm }
        }
        if store.isDemo {
            HStack {
                MetaText("Estás viendo datos de ejemplo.")
                Spacer()
                Button("Conectar mi cuenta") { store.exitDemo() }.buttonStyle(ActionButtonStyle())
            }
        }
    }

    private var nothingToShow: Bool {
        store.attention.isEmpty && store.turns.isEmpty && store.activeItems.isEmpty && store.liveTrains.isEmpty
    }

    /// Calm is only green when everything could be read.
    @ViewBuilder private var calm: some View {
        switch store.summary {
        case .calm(let dismissed):
            EmptyState(symbol: dismissed == 0 ? "checkmark.circle" : "tray", color: dismissed == 0 ? Theme.success : Theme.secondary, title: "Nada pendiente",
                message: dismissed == 0 ? "Te avisaremos si algo falla o si un release te espera."
                    : "\(dismissed == 1 ? "Un fallo descartado sigue" : "\(dismissed) fallos descartados siguen") sin resolverse.") {
                if dismissed > 0 { Button("Ver en Historial") { store.tab = .history }.buttonStyle(ActionButtonStyle()) }
            }
        case .empty:
            EmptyState(symbol: "tray", title: store.isRefreshing ? "Buscando ejecuciones…" : "Sin ejecuciones todavía",
                message: "Cuando ejecutes un workflow, podrás seguirlo desde aquí.") { EmptyView() }
        default:
            EmptyState(symbol: "questionmark.circle", title: "Nada pendiente, hasta donde sabemos",
                message: "Lo confirmaremos cuando podamos leer todos tus repositorios.") { EmptyView() }
        }
    }

    // MARK: - Trouble

    @ViewBuilder private var trouble: some View {
        if let message = store.connectionMessage {
            NoticeBanner(symbol: store.needsSignIn ? "person.crop.circle.badge.exclamationmark" : "wifi.exclamationmark", message: message) {
                if store.needsSignIn {
                    Button("Reintentar") { Task { await store.refresh(force: true) } }.buttonStyle(ActionButtonStyle())
                }
            }
        } else if let failed = store.repositoryErrors.sorted(by: { $0.key < $1.key }).first {
            let others = store.repositoryErrors.count - 1
            NoticeBanner(message: "\(store.shortName(failed.key)): \(failed.value)" + (others > 0 ? " Hay \(others) más sin actualizar." : "")) { EmptyView() }
        }
        // Silence only means "all good" if alerts can actually arrive.
        if !store.isDemo, store.notificationStatus == .notDetermined || store.notificationStatus == .denied {
            NoticeBanner(symbol: "bell.slash.fill", message: "Las notificaciones están apagadas.") {
                Button(store.notificationStatus == .denied ? "Abrir Ajustes" : "Activar") { store.enableNotifications() }.buttonStyle(ActionButtonStyle())
            }
        }
    }

    // MARK: - Header

    private var title: String {
        if store.selectedRepositories.isEmpty { return "Sin repositorios" }
        if store.records.isEmpty, store.isRefreshing, store.lastUpdated == nil { return "Actualizando…" }
        return store.summary.title
    }

    private func detail(now: Date) -> String {
        let updated = store.lastUpdated
        if store.hasSyncTrouble {
            let data = updated.map { "Datos de \(relativeAge($0, now: now))" } ?? "Aún sin datos"
            guard let retry = store.nextRetry, !store.needsSignIn else { return data }
            return "\(data) · reintento \(retry > now ? "en \(Int(retry.timeIntervalSince(now).rounded(.up))) s" : "en breve")"
        }
        var parts: [String] = []
        if store.urgentCount > 0, !store.turns.isEmpty { parts.append(MonitorSummary.turns(store.turns.count).title.lowercased()) }
        if store.activeCount > 0 { parts.append("\(store.activeCount) en curso") }
        if !store.dismissedFailures.isEmpty { parts.append(counted(store.dismissedFailures.count, "fallo descartado", "fallos descartados")) }
        if parts.isEmpty { parts.append(counted(store.selectedRepositories.count, "repositorio", "repositorios")) }
        if let updated, !store.isDemo, parts.count < 3 { parts.append(relativeAge(updated, now: now)) }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

// MARK: - Allowance

/// Always at the bottom of the panel, and quiet until the minutes run low.
struct AllowanceFooter: View {
    static let height: CGFloat = 44
    @ObservedObject var store: MonitorStore
    let allowance: ActionsAllowance
    @State private var hovering = false

    var body: some View {
        Button { store.open(URL(string: "https://github.com/settings/billing")!) } label: {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    if allowance.level != .comfortable {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color)
                    }
                    Text(title).foregroundStyle(allowance.level == .comfortable ? Theme.secondary : Color.primary)
                    Spacer(minLength: 8)
                    Text("Se renuevan en \(renewal)").foregroundStyle(Theme.secondary)
                }.font(.subheadline).monospacedDigit().lineLimit(1)
                Capsule().fill(Theme.control).frame(height: 4).overlay(alignment: .leading) {
                    GeometryReader { bar in Capsule().fill(color).frame(width: bar.size.width * (1 - allowance.usedFraction)) }
                }
            }.padding(.horizontal, 16).frame(height: Self.height)
                .background(hovering ? Theme.hover : .clear).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .overlay(alignment: .top) { Divider() }
            .help("Minutos de Linux incluidos en el plan de @\(store.user ?? "GitHub"). Un minuto de Windows gasta 1.7 y uno de macOS, 10. Los repositorios públicos no gastan.")
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(title). Se renuevan en \(renewal). Abrir facturación en GitHub")
    }

    private var title: String {
        allowance.level == .exhausted ? "Sin minutos de Actions"
            : "Quedan \(allowance.remainingMinutes.formatted()) de \(allowance.includedMinutes.formatted()) min de Actions"
    }
    private var renewal: String { age(.now, now: allowance.resetsAt) }
    private var color: Color {
        switch allowance.level {
        case .comfortable: Theme.accent
        case .low: Theme.warning
        case .exhausted: Theme.failure
        }
    }
}

// MARK: - History

struct HistoryView: View {
    @ObservedObject var store: MonitorStore
    @FocusState private var searching: Bool
    private var isFiltered: Bool { store.filter != .all || !store.search.isEmpty }

    var body: some View {
        let visible = store.visibleRecords
        let active = visible.filter(\.run.state.isActive), finished = visible.filter { !$0.run.state.isActive }
        VStack(spacing: 8) {
            SearchField(prompt: "Buscar repositorio, rama o workflow", text: $store.search).focused($searching)
            Picker("Filtro", selection: $store.filter) {
                ForEach(RunFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
        }.padding(.horizontal, 16)
            .task(id: store.wantsSearchFocus) { if store.wantsSearchFocus { searching = true; store.wantsSearchFocus = false } }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ErrorBanner(store: store)
                if !isFiltered {
                    if !store.records.isEmpty { RunActivityStrip(records: store.records) { store.selectRun($0) } }
                    dismissed
                }
                if !active.isEmpty { RowGroup(title: "En curso", items: active, lazy: true) { RunRow(store: store, record: $0) } }
                if !finished.isEmpty {
                    RowGroup(title: store.filter == .failed ? "Fallidas" : "Terminadas", items: finished, lazy: true) { RunRow(store: store, record: $0) }
                }
                if visible.isEmpty {
                    EmptyState(symbol: "tray", title: store.isRefreshing && !isFiltered ? "Buscando ejecuciones…" : "Sin ejecuciones aquí",
                        message: isFiltered ? "Prueba con otro filtro o término de búsqueda." : "Cuando ejecutes un workflow, podrás seguirlo desde aquí.") { EmptyView() }
                }
            }.padding(.horizontal, 16).padding(.bottom, 16)
        }.frame(height: Theme.panelMaxHeight - 160)
    }

    @ViewBuilder private var dismissed: some View {
        if !store.dismissedFailures.isEmpty {
            RowGroup(title: "Descartados", items: store.dismissedFailures) { item in
                DismissedRow(title: item.cause == .billing ? "Bloqueo de facturación" : "\(item.record.run.workflowName) · \(store.shortName(item.record.repository))",
                    detail: item.cause == .billing ? AttentionRules.owner(item.record.repository) : item.record.run.headBranch ?? "sin rama") { store.restore(item.key) }
            }
        }
        let turns = store.dismissedTrains.filter(\.isYourTurn)
        if !turns.isEmpty {
            RowGroup(title: "Ocultos hasta que avancen", items: turns) { train in
                DismissedRow(title: train.pull.title, detail: "\(store.shortName(train.repository)) #\(String(train.pull.number))") { store.restore(train.key) }
            }
        }
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.secondary).accessibilityLabel("Limpiar búsqueda")
            }
        }.font(.callout).padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
    }
}
