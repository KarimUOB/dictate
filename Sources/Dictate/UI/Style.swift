import SwiftUI

// MARK: - Shared look (after Vorssaint): rounded cards with a faint fill and a hairline border,
// uppercase section headers, tinted SF Symbol tiles, a green status dot. The menu-bar panel and
// the Settings window both use these, so they read as one app. System colors only: light and dark both work.

/// A rounded group of rows.
struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// "VOLUME MIXER"-style header above a card, with an optional trailing control.
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title.uppercased()).font(.caption.weight(.semibold)).tracking(0.6).foregroundStyle(.secondary)
            Spacer()
            trailing
        }
        .padding(.horizontal, 2)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) { self.title = title; self.trailing = EmptyView() }
}

/// A tinted symbol, the leading icon of a row.
struct IconTile: View {
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(tint)
            .frame(width: 28, height: 28)
    }
}

/// Icon, title, grey detail, then whatever goes on the right.
struct CardRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

/// "● Granted" / "● Not allowed".
struct StatusDot: View {
    let on: Bool
    var onText = "Granted"
    var offText = "Not allowed"

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(on ? Color.green : Color.orange).frame(width: 7, height: 7)
            Text(on ? onText : offText).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The wide bordered buttons at the bottom of the panel ("Settings", "Quit").
struct WideButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .contentShape(Rectangle())
    }
}
