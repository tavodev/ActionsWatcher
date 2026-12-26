import ActionsWatcherCore
import SwiftUI

/// One run: the cause first, then its jobs. Each job opens in place.
struct RunDetailView: View {
    @ObservedObject var store: MonitorStore
    let record: RunRecord
    @Binding var contentHeight: CGFloat
    private var run: WorkflowRun { record.run }
    private var diagnosis: RunDiagnosis? { store.diagnoses[record.key].flatMap { $0.cause == .cancelled ? nil : $0 } }

    var body: some View {
        VStack(spacing: 12) {
            PanelHeader(title: "\(run.workflowName) · \(store.shortName(record.repository))") {
                IconButton(symbol: "chevron.left", label: "Volver") { store.closeRun() }.keyboardShortcut(.cancelAction)
            } detail: {
                LiveClock { now in
                    Text("\(run.headBranch ?? "sin rama") · #\(run.runNumber) · \(elapsed(run, now: now))").truncationMode(.middle).monospacedDigit()
                }
            } actions: {
                CopyButton { store.copy(run.htmlURL.absoluteString) } label: { copied in
                    Image(systemName: copied ? "checkmark" : "link").font(.headline.weight(.medium)).frame(width: 28, height: 28).contentShape(Rectangle())
                        .help(copied ? "Enlace copiado" : "Copiar enlace").accessibilityLabel(copied ? "Enlace copiado" : "Copiar enlace")
                }.buttonStyle(.plain)
                IconButton(symbol: "arrow.up.forward.square", label: "Abrir en GitHub") { store.open(run.htmlURL) }
            }.padding(.leading, 8)
            FittingScroll(height: $contentHeight, maxHeight: Theme.panelMaxHeight - 60) {
                VStack(alignment: .leading, spacing: 12) {
                    ErrorBanner(store: store)
                    if let diagnosis { FailureCauseView(store: store, record: record, diagnosis: diagnosis) }
                    else if store.diagnosisLoading { loading("Buscando la causa en el log…") }
                    overview
                    jobs
                }.padding(.horizontal, 16).padding(.bottom, 16)
            }
        }
    }

    private var overview: some View {
        let progress = WorkflowProgress(jobs: store.jobs)
        var facts = [run.state.label]
        if progress.total > 0, run.state.isActive { facts.append("\(progress.finished) de \(counted(progress.total, "job", "jobs"))") }
        if run.attempt > 1 { facts.append("intento \(run.attempt)") }
        return HStack(alignment: .top, spacing: 8) {
            ActivityGlyph(state: run.state).frame(width: 20, height: 17).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.title).font(.headline).lineLimit(3).textSelection(.enabled)
                MetaText(facts.joined(separator: " · "))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.groupRadius))
            .contextMenu { RunMenu(store: store, record: record) }
    }

    @ViewBuilder private var jobs: some View {
        if let error = store.jobsError {
            NoticeBanner(message: error) { Button("Reintentar") { Task { await store.loadJobs(record) } }.buttonStyle(ActionButtonStyle()) }
        }
        if !store.jobs.isEmpty {
            RowGroup(title: counted(store.jobs.count, "job", "jobs"), items: JobList.items(store.jobs)) { item in
                switch item {
                case .job(let job): JobRow(job: job, open: store.open)
                case .skipped(let jobs): SkippedJobsRow(jobs: jobs)
                }
            }
        } else if store.jobsLoading { loading("Buscando los jobs…") }
        else if store.jobsError == nil {
            if run.state.isActive {
                EmptyState(symbol: "clock", title: "Esperando al primer runner", message: "Los jobs aparecerán cuando GitHub los publique.") { EmptyView() }
            } else {
                EmptyState(symbol: "tray", title: "Sin jobs", message: "Esta ejecución terminó sin crear jobs.") { EmptyView() }
            }
        }
    }

    private func loading(_ text: String) -> some View {
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).foregroundStyle(Theme.secondary) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What broke, where, and the log lines that prove it.
struct FailureCauseView: View {
    @ObservedObject var store: MonitorStore
    let record: RunRecord
    let diagnosis: RunDiagnosis

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Causa").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(diagnosis.headline).font(.headline).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if let place { Text(place).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                if let lines = diagnosis.excerpt?.lines, !lines.isEmpty {
                    Text(lines.joined(separator: "\n")).font(.subheadline.monospaced()).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.control, in: RoundedRectangle(cornerRadius: Theme.controlRadius)).accessibilityLabel("Extracto del log")
                } else if diagnosis.cause == .failure {
                    Text("GitHub ya no conserva el log de este paso o el token no puede leerlo.").foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    if diagnosis.cause == .billing {
                        Button("Revisar facturación") { store.open(billingURL) }.buttonStyle(ActionButtonStyle(prominent: true))
                    } else {
                        Button("Arreglar con Claude") { Task { await store.fixWithClaude(record) } }.buttonStyle(ActionButtonStyle(prominent: true))
                        CopyButton { await store.copyContext(record) } label: { Text($0 ? "Copiado" : "Copiar") }.buttonStyle(ActionButtonStyle())
                            .help("Copiar el contexto del fallo").accessibilityHint("Copia el contexto del fallo")
                    }
                    if let url = diagnosis.jobURL { Button("Abrir log") { store.open(url) }.buttonStyle(ActionButtonStyle()) }
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.groupRadius))
        }
    }

    private var place: String? {
        guard let job = diagnosis.jobName else { return nil }
        var text = diagnosis.stepName.map { "\(job) › \($0)" } ?? job
        if !diagnosis.otherFailedJobs.isEmpty { text += "\nTambién falló: \(diagnosis.otherFailedJobs.prefix(3).joined(separator: ", "))" }
        return text
    }
}

// MARK: - Jobs

enum JobList: Identifiable {
    case job(WorkflowJob), skipped([WorkflowJob])
    var id: Int { if case .job(let job) = self { job.id } else { -1 } }

    /// What needs a look first. Cancelled and skipped jobs share one row at the end.
    static func items(_ jobs: [WorkflowJob]) -> [JobList] {
        let skipped = jobs.filter { $0.state == .cancelled || $0.state == .neutral }
        let rest = JobFocus.ordered(jobs.filter { $0.state != .cancelled && $0.state != .neutral })
        return rest.map(JobList.job) + (skipped.isEmpty ? [] : [.skipped(skipped)])
    }
}

/// A row that unfolds where it is.
struct DisclosureRow<Icon: View, Label: View, Content: View>: View {
    let canExpand: Bool
    let accessibilityLabel: String
    @ViewBuilder let icon: Icon
    @ViewBuilder let label: Label
    @ViewBuilder let content: Content
    @State private var expanded = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if canExpand {
                Button { expanded.toggle() } label: { header }.buttonStyle(.plain).onHover { hovering = $0 }
                    .accessibilityLabel(accessibilityLabel).accessibilityValue(expanded ? "Desplegado" : "Contraído")
            } else {
                header.accessibilityElement(children: .ignore).accessibilityLabel(accessibilityLabel)
            }
            if expanded && canExpand { content.padding(.leading, 40).padding(.trailing, 12).padding(.bottom, 12) }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            icon.frame(width: 20, height: 17)
            label.frame(maxWidth: .infinity, alignment: .leading)
            if canExpand {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0)).frame(height: 17)
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).background(hovering ? Theme.hover : .clear).contentShape(Rectangle())
    }
}

struct JobRow: View {
    let job: WorkflowJob
    let open: (URL) -> Void
    private var steps: [WorkflowStep] { (job.steps ?? []).sorted { $0.number < $1.number } }
    private var current: WorkflowStep? { steps.first { $0.state == .failure } ?? steps.first { $0.state == .running } }

    var body: some View {
        let steps = steps
        DisclosureRow(canExpand: !steps.isEmpty, accessibilityLabel: "\(job.name). \(job.state.label). \(status(steps))") {
            ActivityGlyph(state: job.state)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(job.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text(status(steps)).font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(1).fixedSize()
                }
                if job.state == .running || job.state == .failure, let current {
                    MetaText(current.compactName).help(current.name)
                    StepSegments(steps: steps)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(steps) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        ActivityGlyph(state: step.state, size: 11)
                        Text(step.compactName).font(.subheadline).fontWeight(step.number == current?.number ? .semibold : .regular)
                            .foregroundStyle(step.number == current?.number ? Color.primary : Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true).help(step.name)
                    }.accessibilityElement(children: .combine)
                }
                if let url = job.htmlURL { Button("Abrir job en GitHub") { open(url) }.buttonStyle(ActionButtonStyle()) }
            }
        }
    }

    private func status(_ steps: [WorkflowStep]) -> String {
        if let current, let position = steps.firstIndex(where: { $0.number == current.number }) {
            return "\(job.state == .failure ? "Falló en el paso" : "Paso") \(position + 1) de \(steps.count)"
        }
        if job.state == .queued { return "En espera" }
        return steps.isEmpty ? "Sin pasos" : counted(steps.count, "paso", "pasos")
    }
}

struct SkippedJobsRow: View {
    let jobs: [WorkflowJob]
    var body: some View {
        let title = counted(jobs.count, "job cancelado u omitido", "jobs cancelados u omitidos")
        DisclosureRow(canExpand: true, accessibilityLabel: title) { ActivityGlyph(state: .cancelled) } label: {
            Text(title).foregroundStyle(Theme.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(jobs) { Text("\($0.name) · \($0.state.label.lowercased())").font(.subheadline).foregroundStyle(Theme.secondary) }
            }
        }
    }
}
