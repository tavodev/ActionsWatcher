import ActionsWatcherCore
import SwiftUI

/// One live problem: what broke, why, and the next action.
struct FailureRow: View {
    @ObservedObject var store: MonitorStore
    let item: AttentionItem
    private var record: RunRecord { item.record }
    private var isBilling: Bool { item.cause == .billing }

    var body: some View {
        ItemRow(title: title, label: "\(title). \(cause). \(place). \(isBilling ? "Revisar facturación" : "Ver error")", opensDetail: !isBilling) {
            if isBilling { store.open(billingURL) } else { store.selectRun(record) }
        } icon: {
            Image(systemName: isBilling ? "creditcard.fill" : item.cause == .timeout ? "clock.badge.xmark.fill" : "xmark.circle.fill")
                .font(.system(size: 15)).foregroundStyle(Theme.failure)
        } trailing: {
            LiveClock(every: 30) { Text(age(record.run.updatedAt, now: $0)) }
        } details: {
            VStack(alignment: .leading, spacing: 2) {
                Text(cause).font(.callout).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                MetaText(place)
                if item.isRetrying {
                    Label("Ya hay un reintento en curso", systemImage: "arrow.clockwise").font(.subheadline).foregroundStyle(Theme.warning)
                }
            }
        } actions: {
            HStack(spacing: 8) {
                let prominent = store.mostUrgentKey == item.key
                if isBilling {
                    Button("Revisar facturación") { store.open(billingURL) }.buttonStyle(ActionButtonStyle(prominent: prominent))
                } else {
                    Button("Arreglar con Claude") { Task { await store.fixWithClaude(record) } }
                        .buttonStyle(ActionButtonStyle(prominent: prominent))
                }
                Button("Descartar") { store.dismiss(item) }.buttonStyle(ActionButtonStyle())
                    .accessibilityLabel("Descartar el fallo de \(record.run.workflowName)")
            }
        }.contextMenu {
            RunMenu(store: store, record: record)
            Divider()
            Button("Descartar") { store.dismiss(item) }
        }
    }

    private var title: String {
        if isBilling { return item.count > 1 ? "GitHub bloqueó \(item.count) ejecuciones" : "GitHub bloqueó tus Actions" }
        return "\(record.run.workflowName) · \(store.shortName(record.repository))"
    }
    private var cause: String {
        if isBilling { return "Los jobs no inician por un problema de pagos o por el límite de gasto." }
        return store.diagnoses[record.key]?.headline ?? (item.cause == .timeout ? "Superó su tiempo máximo." : "La ejecución falló.")
    }
    private var place: String {
        if isBilling { return AttentionRules.owner(record.repository) }
        let branch = record.run.headBranch ?? "sin rama"
        return store.releaseBlocked(by: record).map { "\(branch) · detiene «\($0.pull.title)»" } ?? branch
    }
}

/// One change and its way to production.
struct TrainRow: View {
    @ObservedObject var store: MonitorStore
    let train: ReleaseTrain
    /// The run behind the current stage.
    private var currentRun: WorkflowRun? { train.stages.first { $0.state == .active }?.run }

    var body: some View {
        ItemRow(title: train.pull.title, label: "\(train.pull.title). \(train.turnTitle). \(place). \(currentRun == nil ? "Abrir en GitHub" : "Ver ejecución")",
                opensDetail: currentRun != nil) {
            if let currentRun { store.selectRun(currentRun, repository: train.repository) } else { store.open(train.turnURL) }
        } icon: {
            icon
        } trailing: {
            if let since = train.since { LiveClock(every: 30) { Text(age(since, now: $0)) } }
        } details: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(train.turnTitle).font(.callout).foregroundStyle(train.phase == .conflicts ? Theme.warning : Color.primary)
                    .lineLimit(1).layoutPriority(1)
                MetaText(place)
            }
        } actions: {
            if train.phase != .live {
                StageTrack(stages: train.stages) { store.selectRun($0, repository: train.repository) }
            }
            if train.isYourTurn {
                HStack(spacing: 8) {
                    Button(train.phase == .readyToDeploy ? "Abrir despliegue" : "Abrir PR") { store.open(train.turnURL) }
                        .buttonStyle(ActionButtonStyle(prominent: store.mostUrgentKey == train.key))
                    Button("Ocultar") { store.dismiss(train) }.buttonStyle(ActionButtonStyle())
                        .help("Ocultar hasta que avance").accessibilityLabel("Ocultar \(train.pull.title) hasta que avance")
                }
            }
        }.contextMenu {
            Button("Abrir PR en GitHub") { store.open(train.pull.htmlURL) }
            Button("Copiar enlace del PR") { store.copy(train.pull.htmlURL.absoluteString) }
            if train.isYourTurn || train.phase == .live {
                Divider()
                Button(train.phase == .live ? "Ocultar" : "Ocultar hasta que avance") { store.dismiss(train) }
            }
        }
    }

    private var place: String { "\(store.shortName(train.repository)) #\(String(train.pull.number))" }

    @ViewBuilder private var icon: some View {
        switch train.phase {
        case .live: ActivityGlyph(state: .success)
        case .validating, .deploying: ActivityGlyph(state: .running)
        case .conflicts: Image(systemName: "arrow.triangle.merge").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.warning)
        case .readyToMerge, .readyToDeploy: Image(systemName: "arrow.up.square.fill").font(.system(size: 15)).foregroundStyle(Theme.accent)
        case .waiting, .broken: ActivityGlyph(state: .neutral)
        }
    }
}

struct RunRow: View {
    @ObservedObject var store: MonitorStore
    let record: RunRecord
    private var run: WorkflowRun { record.run }
    private var isStale: Bool { store.repositoryErrors[record.repository] != nil }

    var body: some View {
        ItemRow(title: "\(run.workflowName) · \(store.shortName(record.repository))",
                label: "\(record.repository), \(run.workflowName) número \(run.runNumber), \(run.title), rama \(run.headBranch ?? "desconocida"), \(run.state.label)\(isStale ? ", sin actualizar" : ""). Ver jobs y pasos") {
            store.selectRun(record)
        } icon: {
            ActivityGlyph(state: run.state)
        } trailing: {
            LiveClock { now in Text(run.state.isActive ? elapsed(run, now: now) : age(run.updatedAt, now: now)) }
        } details: {
            VStack(alignment: .leading, spacing: 2) {
                Text(run.title).font(.callout).lineLimit(1)
                MetaText([run.headBranch ?? "sin rama", "#\(run.runNumber)", isStale ? "sin actualizar" : run.state.label.lowercased()].joined(separator: " · "))
            }
        } actions: { EmptyView() }
            .contextMenu { RunMenu(store: store, record: record) }
    }
}

/// A failure or a turn that the owner hid.
struct DismissedRow: View {
    let title: String
    let detail: String
    let restore: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash").foregroundStyle(Theme.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1)
                MetaText(detail)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button("Recuperar", action: restore).buttonStyle(ActionButtonStyle()).accessibilityLabel("Recuperar \(title)")
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// The actions of a run in its context menu.
struct RunMenu: View {
    @ObservedObject var store: MonitorStore
    let record: RunRecord
    var body: some View {
        Button("Abrir en GitHub") { store.open(record.run.htmlURL) }
        Button("Copiar enlace") { store.copy(record.run.htmlURL.absoluteString) }
        if record.run.state == .failure {
            Divider()
            Button("Arreglar con Claude") { Task { await store.fixWithClaude(record) } }
            Button("Copiar contexto") { Task { _ = await store.copyContext(record) } }
        }
    }
}
