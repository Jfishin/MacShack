import SwiftUI
import UIKit

// The desktop Settings window's look, like a Mac's System Settings: the window is one gray (light gray in light mode),
// the sidebar a Liquid Glass panel floating on its left below the window's close, minimize and zoom, the pane's
// name at the top of the right side, and each section a softly lighter card (white in light mode) with no hard lines. Only SwiftUI and DesktopModel here, so
// host/probe/test_desktop.swift shows it in the simulator; DesktopSettings.swift fills it with MacShack's panes.

extension EnvironmentValues {
    // The card color for a pane's rows: set on the desktop, nil (the stock look) on the classic screens.
    @Entry var paneCard: Color? = nil
}

extension View {
    // A pane's rows on the desktop: a soft card instead of the stock near-black one.
    func paneRow() -> some View { modifier(PaneRow()) }
    // A page pushed inside a desktop pane (a log): the window's gray behind it, not the stack's own black.
    func paneBackground() -> some View { modifier(PaneBackground()) }
}

private struct PaneBackground: ViewModifier {
    @Environment(\.paneCard) private var card
    func body(content: Content) -> some View {
        if card != nil { content.containerBackground(.clear, for: .navigation) } else { content }
    }
}

private struct PaneRow: ViewModifier {
    @Environment(\.paneCard) private var card
    func body(content: Content) -> some View { content.listRowBackground(card) }
}

struct SettingsLayout<Detail: View>: View {
    static var card: Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.07) : .white })
    }
    @Binding var pane: SettingsPane
    let shown: (SettingsPane) -> Bool   // a pane that is offered at all (Windows Games only once it's set up)
    let cardStatus: String
    let detail: Detail

    init(pane: Binding<SettingsPane>, shown: @escaping (SettingsPane) -> Bool, cardStatus: String, @ViewBuilder detail: () -> Detail) {
        _pane = pane
        self.shown = shown
        self.cardStatus = cardStatus
        self.detail = detail()
    }

    private var compact: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        let panel = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 0) {
            sidebar
                .frame(width: compact ? 190 : 220)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipShape(panel)   // rows scrolled past the panel's edge stay inside the glass
                .glassEffect(.regular, in: panel)
                .padding([.horizontal, .bottom], 8)
                .padding(.top, 38)   // the window's close, minimize and zoom sit on the gray above it
            VStack(alignment: .leading, spacing: 0) {
                Text(pane.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                    .frame(height: 38).padding(.leading, 12)
                detail
                    .environment(\.paneCard, Self.card)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                card.padding(.bottom, 8)
                ForEach(Array(SettingsPane.groups.enumerated()), id: \.offset) { _, group in
                    let rows = group.filter(shown)
                    if !rows.isEmpty {
                        ForEach(rows) { row($0) }
                        Spacer().frame(height: 10)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .contentMargins(.vertical, 8, for: .scrollContent)
    }

    // The MacShack card: About opens This Device, like a Mac's Apple Account card opens its account.
    private var card: some View {
        Button { pane = .device } label: {
            HStack(spacing: 10) {
                Image("ShackLogo").resizable().scaledToFit().frame(width: 38, height: 38)
                    .clipShape(.rect(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacShack").font(.system(size: 14, weight: .semibold))
                    Text(cardStatus).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(Color.primary.opacity(pane == .device ? 0.12 : 0.05), in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func row(_ p: SettingsPane) -> some View {
        Button { pane = p } label: {
            HStack(spacing: 9) {
                Image(systemName: p == .device && compact ? "iphone" : p.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color(rgb: p.color), in: .rect(cornerRadius: 6, style: .continuous))
                Text(p.title).font(.system(size: 14)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(pane == p ? Color.accentColor.opacity(0.85) : .clear, in: .rect(cornerRadius: 7, style: .continuous))
            .foregroundStyle(pane == p ? .white : .primary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }
}

// A Form pane on the desktop: no gap at the top, the window's gray behind it, its rows on soft cards.
struct PaneForm<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        Form { Group { content }.paneRow() }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 0, for: .scrollContent)
    }
}
