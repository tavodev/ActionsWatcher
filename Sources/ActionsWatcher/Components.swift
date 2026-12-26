import ActionsWatcherCore
import SwiftUI

// MARK: - Buttons

/// The two button weights of the app. Only the most urgent item on screen gets the prominent one.
struct ActionButtonStyle: ButtonStyle {
    var prominent = false
    var wide = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.callout.weight(prominent ? .semibold : .medium)).lineLimit(1)
            .foregroundStyle(prominent ? Theme.onAccent : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, wide ? 8 : 4)
            .frame(maxWidth: wide ? .infinity : nil)
            .background(prominent ? Theme.accent : Theme.control, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.headline.weight(.medium)).frame(width: 28, height: 28)
                .background(hovering ? Theme.control : .clear, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }.help(label).accessibilityLabel(label)
    }
}

/// Confirms only what really reached the clipboard, and only for a moment.
struct CopyButton<Label: View>: View {
    let copy: () async -> Bool
    @ViewBuilder let label: (_ copied: Bool) -> Label
    @State private var copies = 0
    @State private var copied = false
    var body: some View {
        Button { Task { if await copy() { copies += 1 } } } label: { label(copied) }
            .task(id: copies) {
                guard copies > 0 else { return }
                copied = true
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
    }
}

// MARK: - Groups and rows

/// Related items on one surface, as macOS groups its settings.
struct RowGroup<Item: Identifiable, Row: View>: View {
    var title: String?
    let items: [Item]
    var lazy = false
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .accessibilityAddTraits(.isHeader)
            }
            Group {
                if lazy { LazyVStack(spacing: 0) { rows } } else { VStack(spacing: 0) { rows } }
            }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: Theme.groupRadius))
        }
    }

    private var rows: some View {
        ForEach(items) { item in
            if item.id != items.first?.id { Divider().padding(.leading, 40) }
            row(item)
        }
    }
}

/// One item of a list. The whole row opens it, and its buttons stay independent.
struct ItemRow<Icon: View, Trailing: View, Details: View, Actions: View>: View {
    let title: String
    let label: String
    var opensDetail = true
    let open: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let details: Details
    @ViewBuilder let actions: Actions
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            icon.frame(width: 20, height: 17).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(title).font(.headline).lineLimit(2)
                        Spacer(minLength: 4)
                        trailing.font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit()
                        if opensDetail { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary) }
                    }
                    details.frame(maxWidth: .infinity, alignment: .leading)
                }.allowsHitTesting(false).accessibilityHidden(true)
                actions
            }
        }.padding(.horizontal, 12).padding(.vertical, 8)
            .background {
                Button(action: open) { Rectangle().fill(hovering ? Theme.hover : .clear).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel(label)
            }
            .onHover { hovering = $0 }
    }
}

/// Secondary line of a row.
struct MetaText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
    }
}

// MARK: - Messages

struct NoticeBanner<Action: View>: View {
    var symbol = "exclamationmark.triangle.fill"
    let message: String
    @ViewBuilder var action: Action
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Theme.warning).accessibilityHidden(true)
            Text(message).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            action
        }.font(.callout).padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.groupRadius))
    }
}

struct ErrorBanner: View {
    @ObservedObject var store: MonitorStore
    var body: some View {
        if let message = store.errorMessage {
            NoticeBanner(message: message) {
                Button { store.errorMessage = nil } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.secondary).accessibilityLabel("Cerrar aviso")
            }
        }
    }
}

struct EmptyState<Action: View>: View {
    let symbol: String
    var color = Theme.secondary
    let title: String
    let message: String
    @ViewBuilder let action: Action
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(color).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            action
        }.padding(.horizontal, 24).padding(.vertical, 20).frame(maxWidth: .infinity)
    }
}

// MARK: - Layout

/// As tall as its content until it reaches the limit, and then it scrolls.
struct FittingScroll<Content: View>: View {
    /// Shared between screens only as a starting point, so moving from one to another does not collapse the panel.
    @Binding var height: CGFloat
    @State private var measured: CGFloat?
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured = $0; height = $0 }
        }.frame(height: min(max(measured ?? height, 40), maxHeight)).scrollBounceBehavior(.basedOnSize)
    }
}
