import ActionsWatcherCore
import SwiftUI

private struct PanelIsActiveKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var panelIsActive: Bool {
        get { self[PanelIsActiveKey.self] }
        set { self[PanelIsActiveKey.self] = newValue }
    }
}

struct ActivityGlyph: View {
    let state: RunState
    var size: CGFloat = 16
    var reduceMotionOverride: Bool? = nil
    @Environment(\.panelIsActive) private var panelIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var animates: Bool { panelIsActive && !(reduceMotionOverride ?? reduceMotion) }

    var body: some View {
        if state == .running {
            TimelineView(.animation(minimumInterval: 1 / 24, paused: !animates)) { context in
                let phase = animates ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2 : 0.15
                ZStack {
                    Circle().stroke(state.color.opacity(0.2), lineWidth: size * 0.12)
                    Circle().trim(from: 0, to: 0.3)
                        .stroke(state.color, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                        .rotationEffect(.degrees(phase * 360 - 90))
                }.padding(size * 0.08).frame(width: size, height: size)
            }.accessibilityLabel(state.label)
        } else {
            Image(systemName: state.symbol).font(.system(size: size * 0.94, weight: .medium))
                .foregroundStyle(state.color).frame(width: size, height: size).accessibilityLabel(state.label)
        }
    }
}

/// The steps of a job as one thin bar.
struct StepSegments: View {
    let steps: [WorkflowStep]
    var body: some View {
        // One canvas keeps jobs with many steps lightweight.
        Canvas { context, size in
            let count = max(steps.count, 1)
            let gap = min(2.0, size.width / Double(count) * 0.25)
            let width = max(0.5, (size.width - gap * Double(count - 1)) / Double(count))
            for (index, step) in steps.enumerated() {
                let rect = CGRect(x: Double(index) * (width + gap), y: 0, width: width, height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: 2),
                    with: .color([.queued, .cancelled, .neutral].contains(step.state) ? Theme.control : step.state.color))
            }
        }.frame(height: 4).accessibilityHidden(true)
    }
}

/// The way of a change to production, in equal columns. A stage with a run opens it.
struct StageTrack: View {
    let stages: [ReleaseTrain.Stage]
    let open: (WorkflowRun) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(stages) { stage in
                let label = "\(stage.kind.name): \(stage.state.name)"
                if let run = stage.run {
                    Button { open(run) } label: { mark(stage) }.buttonStyle(.plain)
                        .help("\(label). Ver \(run.workflowName)").accessibilityLabel("\(label). Ver ejecución")
                } else {
                    mark(stage).help(label).accessibilityElement(children: .ignore).accessibilityLabel(label)
                }
            }
        }
    }

    private func mark(_ stage: ReleaseTrain.Stage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Capsule().fill(color(stage.state)).frame(height: 4)
            HStack(spacing: 3) {
                if let symbol = symbol(stage.state) { Image(systemName: symbol).foregroundStyle(color(stage.state)) }
                Text(stage.kind.name).foregroundStyle(stage.state == .yourTurn ? Color.primary : Theme.secondary)
                    .fontWeight(stage.state == .yourTurn ? .semibold : .regular)
            }.font(.caption).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private func color(_ state: ReleaseTrain.StageState) -> Color {
        switch state {
        case .done: Theme.success
        case .failed: Theme.failure
        case .active, .yourTurn: Theme.accent
        case .pending: Theme.control
        }
    }
    /// Shape repeats what color says.
    private func symbol(_ state: ReleaseTrain.StageState) -> String? {
        switch state {
        case .done: "checkmark"
        case .failed: "xmark"
        case .active: "ellipsis"
        case .yourTurn: "arrow.up"
        case .pending: nil
        }
    }
}

extension ReleaseTrain.StageKind {
    var name: String {
        switch self {
        case .checks: "CI"
        case .merge: "Merge"
        case .mainChecks: "CI final"
        case .staging: "Staging"
        case .production: "Producción"
        }
    }
}

extension ReleaseTrain.StageState {
    var name: String {
        switch self {
        case .pending: "pendiente"
        case .active: "en curso"
        case .done: "terminado"
        case .failed: "falló"
        case .yourTurn: "te toca"
        }
    }
}

/// The latest runs at a glance. Each block opens its run.
struct RunActivityStrip: View {
    let records: [RunRecord]
    let select: (RunRecord) -> Void
    private var recent: [RunRecord] {
        Array(records.sorted { $0.run.createdAt > $1.run.createdAt }.prefix(20).reversed())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Últimas \(counted(recent.count, "ejecución", "ejecuciones"))")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
            HStack(spacing: 4) {
                ForEach(recent) { record in
                    let state = record.run.state
                    Button { select(record) } label: {
                        RoundedRectangle(cornerRadius: 4).fill(state.color.opacity(0.18)).frame(maxWidth: .infinity).frame(height: 20)
                            .overlay {
                                Image(systemName: state == .success ? "checkmark" : state == .failure ? "xmark" : state.isActive ? "ellipsis" : "minus")
                                    .font(.caption.weight(.bold)).foregroundStyle(state.color)
                            }
                    }.buttonStyle(.plain)
                        .help("\(record.repository) · \(record.run.workflowName) · \(state.label)")
                        .accessibilityLabel("\(record.run.workflowName), \(state.label). Abrir ejecución")
                }
            }
        }.accessibilityElement(children: .contain)
    }
}
