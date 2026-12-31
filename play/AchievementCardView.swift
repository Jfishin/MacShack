import SwiftUI

@Observable final class AchievementCardState { var up = false }

// The card itself, in the corner that `look` names: over a game (AchievementOverlay) and in MacShack's Settings.
struct AchievementCardView: View {
    let card: AchievementCard, picture: CGImage?, look: AchievementLook
    var moved = CGSize.zero   // from the safe area's corner into the screen's
    let state: AchievementCardState
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private static let shape = RoundedRectangle(cornerRadius: 16)
    private var quiet: AnyShapeStyle { look.style == .standard ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white.opacity(look.style == .glass ? 1 : 0.85)) }
    private var corner: Alignment { Alignment(horizontal: look.place.isLeft ? .leading : .trailing, vertical: look.place.isTop ? .top : .bottom) }

    var body: some View {
        back(words)
            .environment(\.colorScheme, .dark)
            .opacity(state.up ? 1 : 0)
            .offset(x: state.up ? 0 : look.place.isLeft ? -30 : 30)
            .animation(.easeOut(duration: 0.3), value: state.up)
            .offset(moved)
            .padding(AchievementLook.Place.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
    }

    private var words: some View {
        HStack(spacing: 12) {
            Group {
                if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill().saturation(card.progress == nil ? 1 : 0) }
                else { Image(systemName: "trophy.fill").font(.system(size: 26)).foregroundStyle(.yellow) }
            }
            .frame(width: 56, height: 56).background(.white.opacity(0.08)).clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: card.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                if let progress = card.progress {
                    HStack(spacing: 8) {
                        ProgressView(value: progress).tint(look.style == .blue ? Color(red: 0.4, green: 0.75, blue: 0.96) : .blue)
                        Text(verbatim: card.count).font(.system(size: 13).monospacedDigit()).foregroundStyle(quiet).fixedSize()
                    }
                } else if !card.detail.isEmpty {
                    Text(verbatim: card.detail).font(.system(size: 13)).lineLimit(2).foregroundStyle(quiet)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(width: AchievementLook.Place.card.width)
        .clipShape(Self.shape)   // stacked accents reach out of their line
    }

    // Only the glass reads the game's picture back. It is the clear kind, dimmed as Settings has it, and its words have a shadow: white over a white game.
    @ViewBuilder private func back(_ words: some View) -> some View {
        switch look.style {
        case .glass where !opaque: words.shadow(color: .black.opacity(0.6), radius: 3).glassEffect(.clear.tint(.black.opacity(look.dim)), in: Self.shape)
        case .blue:
            words.background(LinearGradient(colors: [Color(red: 0.13, green: 0.27, blue: 0.42), Color(red: 0.06, green: 0.11, blue: 0.19)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), in: Self.shape)
                .overlay(Self.shape.strokeBorder(Color(red: 0.4, green: 0.75, blue: 0.96).opacity(0.35)))
        default: words.background(Color(white: 0.09).opacity(0.95), in: Self.shape)
        }
    }
}
