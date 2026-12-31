import SwiftUI

// The achievement card over a game in MacShack Play: its corner and its look, tried out on a made-up game. Kept in `group`, the
// App Group, where Play reads it for each card.
struct AchievementSection: View {
    let group: URL?
    @State private var look = AchievementLook()
    var body: some View {
        Section {
            AchievementPreview(look: look).id(look)   // a new one slides in
            Picker("Position", selection: $look.place) { ForEach(AchievementLook.Place.allCases, id: \.self) { Text($0.name).tag($0) } }
            Picker("Style", selection: $look.style) { ForEach(AchievementLook.Style.allCases, id: \.self) { Text($0.name).tag($0) } }
            Toggle("Show over touch controls", isOn: $look.overControls)
        } header: { Text("Achievements") } footer: {
            Text("The card over a game when Steam reports an achievement. Off, touch controls are drawn on top of it; they work either way. To turn the cards off, turn off achievement notifications in Steam's own settings. Games started from a desktop pin show none.")
        }
        .onAppear { look = .read(group) }
        .onChange(of: look) { if look != .read(group) { look.write(group) } }
    }
}

extension AchievementLook.Place {
    var name: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }
}
extension AchievementLook.Style {
    var name: String {
        switch self {
        case .standard: "Default"
        case .glass: "Liquid Glass"
        case .blue: "Dark Blue"
        }
    }
}

private struct AchievementPreview: View {
    let look: AchievementLook
    @State private var state = AchievementCardState()
    private static let sample = AchievementCard(Data(#"{"name": "Over the Hills", "description": "Reach the last island before sunset.", "achieved": true}"#.utf8))!
    var body: some View {
        GeometryReader { g in
            let k = min(0.75, g.size.width / 640)
            AchievementCardView(card: Self.sample, picture: nil, look: look, state: state)
                .frame(width: g.size.width / k, height: g.size.height / k)
                .scaleEffect(k, anchor: .topLeading)
        }
        .background { MadeUpGame() }
        .aspectRatio(2, contentMode: .fit)
        .frame(maxWidth: 360)   // an iPhone on its side shows both pickers with it
        .clipShape(.rect(cornerRadius: 10))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { state.up = true }
    }
}

// Something as bright, dark and busy as a game's picture, for the card to be read over.
struct MadeUpGame: View {
    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height, u = h / 100
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.5), Color(red: 0.93, green: 0.45, blue: 0.42), Color(red: 1, green: 0.85, blue: 0.5)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.8)))
            func dot(_ x: Double, _ y: Double, _ r: Double, _ color: Color) { c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color)) }
            dot(w * 0.8, h * 0.2, 16 * u, .white)
            for i in 0..<14 { dot(w * Double((i * 37) % 100) / 100, h * Double((i * 23) % 40) / 100, (3 + Double(i % 4) * 2) * u, .white.opacity(0.55)) }   // clouds
            for (row, color) in [Color(red: 0.36, green: 0.25, blue: 0.5), Color(red: 0.16, green: 0.36, blue: 0.38), Color(red: 0.07, green: 0.2, blue: 0.18)].enumerated() {
                var hills = Path()
                hills.move(to: CGPoint(x: 0, y: h))
                for x in stride(from: 0, to: w + 2 * u, by: 2 * u) {
                    let t = Double(x / (u * (22 - Double(row) * 5)))
                    hills.addLine(to: CGPoint(x: x, y: h * (0.52 + Double(row) * 0.15) - (sin(t + Double(row) * 2) * 9 + sin(t * 2.7) * 5) * u))
                }
                hills.addLine(to: CGPoint(x: w, y: h))
                c.fill(hills, with: .color(color))
            }
            for i in 0..<9 {   // platforms and coins
                let x = w * (0.04 + Double(i) * 0.115), y = h * (0.62 + Double((i * 5) % 4) * 0.09)
                c.fill(Path(roundedRect: CGRect(x: x, y: y, width: 16 * u, height: 5 * u), cornerRadius: u), with: .color(i % 2 == 0 ? .orange : .mint))
                for n in 0..<3 { dot(x + (3 + Double(n) * 5) * u, y - 4 * u, 1.6 * u, .yellow) }
            }
        }
    }
}
