import ActionsWatcherCore
import AppKit
import SwiftUI

/// Semantic colors that follow the Mac's appearance and its Increase Contrast setting.
/// The app keeps its own identity in the accent: navy in light, cream in dark.
/// Text uses the system styles title3, headline, callout, subheadline and caption, so nothing goes below 10 pt.
enum Theme {
    static let accent = adaptive(0x22396F, 0xFCF1D0)
    static let onAccent = adaptive(0xFFFFFF, 0x010736)
    static let secondary = adaptive(0x55555C, 0xB0B0B7, highContrast: (0x2E2E33, 0xDADADF))
    static let success = adaptive(0x1F7A3A, 0x6FD58A, highContrast: (0x11562A, 0x9BEBB0))
    static let warning = adaptive(0x8F5400, 0xFFB454, highContrast: (0x683C00, 0xFFD08F))
    static let failure = adaptive(0xBF2C27, 0xFF8078, highContrast: (0x8F1510, 0xFFB0AB))
    static let card = adaptive(0x000000, 0xFFFFFF, alpha: (0.045, 0.07))
    static let control = adaptive(0x000000, 0xFFFFFF, alpha: (0.08, 0.13), highContrastAlpha: (0.18, 0.28))
    static let hover = adaptive(0x000000, 0xFFFFFF, alpha: (0.05, 0.06))

    static let groupRadius: CGFloat = 10
    static let controlRadius: CGFloat = 6
    static let panelWidth: CGFloat = 380
    static let panelMaxHeight: CGFloat = 600

    private static func adaptive(_ light: UInt32, _ dark: UInt32, alpha: (Double, Double) = (1, 1),
                                 highContrast: (UInt32, UInt32)? = nil, highContrastAlpha: (Double, Double)? = nil) -> Color {
        let contrast = highContrast ?? (light, dark), contrastAlpha = highContrastAlpha ?? alpha
        return Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: NSColor(hex: dark, alpha: alpha.1)
            case .accessibilityHighContrastAqua: NSColor(hex: contrast.0, alpha: contrastAlpha.0)
            case .accessibilityHighContrastDarkAqua: NSColor(hex: contrast.1, alpha: contrastAlpha.1)
            default: NSColor(hex: light, alpha: alpha.0)
            }
        })
    }
}

private extension NSColor {
    convenience init(hex: UInt32, alpha: Double) {
        self.init(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255, alpha: alpha)
    }
}

extension RunState {
    var color: Color {
        switch self {
        case .running: Theme.accent
        case .success: Theme.success
        case .queued: Theme.warning
        case .failure: Theme.failure
        case .cancelled, .neutral: Theme.secondary
        }
    }
    var symbol: String {
        switch self {
        case .running: "circle.dotted.circle"
        case .queued: "clock"
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .cancelled: "minus.circle"
        case .neutral: "circle.dashed"
        }
    }
}

// MARK: - Time

/// A clock that only ticks while the panel is open.
struct LiveClock<Content: View>: View {
    var every: TimeInterval = 1
    @ViewBuilder let content: (Date) -> Content
    @Environment(\.panelIsActive) private var panelIsActive
    var body: some View {
        if panelIsActive { TimelineView(.periodic(from: .now, by: every)) { content($0.date) } }
        else { content(.now) }
    }
}

/// How long ago, without the preposition: "16 min".
func age(_ date: Date, now: Date = .now) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(date)))
    if seconds < 60 { return "\(seconds) s" }
    if seconds < 3600 { return "\(seconds / 60) min" }
    if seconds < 86_400 { return "\(seconds / 3600) h" }
    return "\(seconds / 86_400) d"
}

func relativeAge(_ date: Date, now: Date = .now) -> String {
    now.timeIntervalSince(date) < 10 ? "ahora" : "hace \(age(date, now: now))"
}

func elapsed(_ run: WorkflowRun, now: Date = .now) -> String {
    guard let span = run.state.isActive ? now.timeIntervalSince(run.startedAt) : run.duration else { return "—" }
    let seconds = max(0, Int(span))
    if seconds >= 3600 { return "\(seconds / 3600) h \((seconds % 3600) / 60) min" }
    return seconds >= 60 ? "\(seconds / 60) min \(seconds % 60) s" : "\(seconds) s"
}

func openGitHub(_ url: URL) {
    guard url.scheme == "https", url.host == "github.com" else { return }
    NSWorkspace.shared.open(url)
}
