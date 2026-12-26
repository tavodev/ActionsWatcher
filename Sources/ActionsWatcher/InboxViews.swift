import ActionsWatcherCore
import SwiftUI

/// One live problem: what broke, why, and the next action.
struct FailureCard: View {
    @ObservedObject var store: MonitorStore
    let item: AttentionItem
    private var run: WorkflowRun { item.record.run }
    private var diagnosis: RunDiagnosis? { store.diagnoses[item.record.key] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.cause == .billing ? "creditcard.trianglebadge.exclamationmark" : item.cause == .timeout ? "clock.badge.xmark" : "xmark.circle.fill")
                    .font(.system(size: 16)).foregroundStyle(Theme.failure).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Text(subtitle).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.secondary)
                        .lineLimit(1).truncationMode(.middle).help(subtitle)
                }
                Spacer(minLength: 4)
                Text(relativeAge(run.updatedAt)).font(.system(size: 10)).foregroundStyle(Theme.muted)
                Button { store.dismiss(item.key) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle())
                }.buttonStyle(HandButtonStyle()).foregroundStyle(Theme.muted)
                    .help("Descartar este fallo").accessibilityLabel("Descartar el fallo de \(run.workflowName)")
            }
            if let diagnosis, item.cause != .billing {
                Text(diagnosis.headline).font(.system(size: 11)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).help(diagnosis.headline)
            } else if item.cause == .billing {
                Text("Los jobs no inician por un problema de pagos o por el límite de gasto.").font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.isRetrying {
                Label("Ya hay un reintento en curso", systemImage: "arrow.clockwise").font(.system(size: 10)).foregroundStyle(Theme.warning)
            }
            HStack(spacing: 8) {
                if item.cause == .billing {
                    Button("Revisar facturación") { openGitHub(billingURL) }.buttonStyle(CardButton(prominent: true))
                } else {
                    Button("Arreglar con Claude") { Task { await store.fixWithClaude(item.record) } }
                        .buttonStyle(CardButton(prominent: true)).disabled(store.isDemo)
                    Button("Ver error") { store.selectRun(item.record) }.buttonStyle(CardButton())
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.failure.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.failure.opacity(0.35)))
    }

    private var title: String {
        switch item.cause {
        case .billing: item.count > 1 ? "GitHub bloqueó \(item.count) ejecuciones" : "GitHub bloqueó tus Actions"
        case .timeout: "\(run.workflowName) se quedó colgado"
        default: "Falló \(run.workflowName)"
        }
    }
    private var subtitle: String {
        item.cause == .billing ? AttentionRules.owner(item.record.repository) : "\(item.record.repository) · \(run.headBranch ?? "sin rama")"
    }
}

/// One change and its way to production.
struct TrainCard: View {
    @ObservedObject var store: MonitorStore
    let train: ReleaseTrain

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(train.pull.title).font(.system(size: 13, weight: .semibold)).lineLimit(2).help(train.pull.title)
                    Text("\(train.repository) #\(String(train.pull.number))").font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if train.isYourTurn || train.phase == .live {
                    Button { store.dismiss(train.key) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle())
                    }.buttonStyle(HandButtonStyle()).foregroundStyle(Theme.muted)
                        .help("Ocultar hasta que avance").accessibilityLabel("Ocultar \(train.pull.title) hasta que avance")
                }
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(train.stages.enumerated()), id: \.element.id) { index, stage in
                    if index > 0 {
                        Rectangle().fill(train.stages[index - 1].state == .done ? Theme.success.opacity(0.6) : Theme.raised)
                            .frame(height: 2).frame(maxWidth: .infinity).padding(.top, 10)
                    }
                    stageView(stage)
                }
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(train.turnTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                    if let since = train.since {
                        LiveClock(every: 5) { now in
                            Text(relativeAge(since, now: now)).font(.system(size: 10)).foregroundStyle(Theme.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Button(train.phase == .readyToDeploy ? "Abrir despliegue" : "Abrir PR") { openGitHub(train.turnURL) }
                    .buttonStyle(CardButton(prominent: train.isYourTurn)).disabled(store.isDemo)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(train.isYourTurn ? Theme.accent.opacity(0.5) : Theme.border))
    }

    private var color: Color {
        switch train.phase {
        case .live: Theme.success
        case .broken: Theme.failure
        case .conflicts: Theme.warning
        default: Theme.primary
        }
    }

    @ViewBuilder private func stageView(_ stage: ReleaseTrain.Stage) -> some View {
        let label = "\(name(stage.kind)): \(state(stage.state))"
        if let run = stage.run {
            Button { store.selectRun(id: run.id, repository: train.repository) } label: { stageMark(stage) }
                .buttonStyle(HandButtonStyle()).help("Ver \(run.workflowName)").accessibilityLabel("\(label). Ver ejecución")
        } else {
            stageMark(stage).accessibilityElement(children: .ignore).accessibilityLabel(label)
        }
    }

    private func stageMark(_ stage: ReleaseTrain.Stage) -> some View {
        VStack(spacing: 5) {
            Group {
                switch stage.state {
                case .active: ActivityGlyph(state: .running, size: 18)
                case .done: ActivityGlyph(state: .success, size: 18)
                case .failed: ActivityGlyph(state: .failure, size: 18)
                case .yourTurn: Image(systemName: "hand.point.up.left.fill").font(.system(size: 16)).foregroundStyle(Theme.accent)
                case .pending: Image(systemName: "circle").font(.system(size: 16)).foregroundStyle(Theme.muted)
                }
            }.frame(width: 22, height: 22)
            Text(name(stage.kind)).font(.system(size: 10, weight: stage.state == .yourTurn ? .bold : .regular))
                .foregroundStyle(stage.state == .yourTurn ? Theme.primary : stage.state == .pending ? Theme.muted : Theme.secondary)
                .lineLimit(1).fixedSize()
        }.contentShape(Rectangle())
    }

    private func name(_ kind: ReleaseTrain.StageKind) -> String {
        switch kind {
        case .checks: "CI"
        case .merge: "Merge"
        case .mainChecks: "CI final"
        case .staging: "Staging"
        case .production: "Producción"
        }
    }
    private func state(_ state: ReleaseTrain.StageState) -> String {
        switch state {
        case .pending: "pendiente"
        case .active: "en curso"
        case .done: "terminado"
        case .failed: "falló"
        case .yourTurn: "te toca"
        }
    }
}

/// The cause of a failure at the top of the run, before any progress chart.
struct FailureDetail: View {
    @ObservedObject var store: MonitorStore
    let record: RunRecord
    let diagnosis: RunDiagnosis
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: "QUÉ PASÓ")
            Text(diagnosis.headline).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let place { Text(place).font(.system(size: 11)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            if let lines = diagnosis.excerpt?.lines, !lines.isEmpty {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line).fixedSize(horizontal: true, vertical: false)
                        }
                    }.font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.primary).textSelection(.enabled).padding(11)
                }.background(Theme.background, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Extracto del log")
            } else if diagnosis.cause == .failure {
                Text("GitHub ya no conserva el log de este paso o el token no puede leerlo.").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 8) {
                if diagnosis.cause == .billing {
                    Button("Revisar facturación") { openGitHub(billingURL) }.buttonStyle(CardButton(prominent: true))
                } else {
                    Button("Arreglar con Claude") { Task { await store.fixWithClaude(record) } }
                        .buttonStyle(CardButton(prominent: true)).disabled(store.isDemo)
                    Button(copied ? "Copiado" : "Copiar contexto") { Task { await store.copyContext(record); copied = true } }.buttonStyle(CardButton())
                }
                if let url = diagnosis.jobURL { Button("Abrir log") { openGitHub(url) }.buttonStyle(CardButton()).disabled(store.isDemo) }
            }
            if let error = store.errorMessage { ErrorBanner(message: error) { store.errorMessage = nil } }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.failure.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.failure.opacity(0.35)))
    }

    private var place: String? {
        guard let job = diagnosis.jobName else { return nil }
        var text = diagnosis.stepName.map { "\(job) › \($0)" } ?? job
        if !diagnosis.otherFailedJobs.isEmpty { text += "\nTambién fallaron: \(diagnosis.otherFailedJobs.prefix(3).joined(separator: ", "))" }
        return text
    }
}
