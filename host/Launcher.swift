import SwiftUI

// MacShack's first screen: Steam Big Picture, Heroic Games Launcher, Local Games and Settings over Steam's dark blue,
// nothing else. A, B, X and Y press them. Only SwiftUI and PadNav here, so host/probe/test_launcher.swift shows it in the simulator;
// LauncherView.swift wires it to MacShack.
struct LauncherScreen: View {
    @Environment(PadNav.self) private var pad
    let steamReady: Bool   // the Steam client is set up on this device (else the first button sets it up)
    let heroicReady: Bool  // Heroic's kit is set up on this device (else its button sets it up)
    var modal = false      // Steam setup covers the screen: no presses here
    let bigPicture: () -> Void
    let heroic: () -> Void
    let localGames: () -> Void
    let settings: () -> Void
    var desktop: (() -> Void)? = nil   // set: a Desktop button at the bottom, and the Menu button, switch to the desktop

    private let height: CGFloat = 52

    var body: some View {
        // One row where it fits; else Steam and Heroic above Local Games and Settings.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { stores; others }
            VStack(spacing: 16) {
                HStack(spacing: 16) { stores }
                HStack(spacing: 16) { others }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { LauncherBackground() }
        .overlay(alignment: .bottom) {
            if let desktop {
                Button(action: desktop) {
                    Label("Desktop", systemImage: "menubar.dock.rectangle").font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(24)
            }
        }
        .padHandler { press in
            guard !modal else { return false }
            switch press {
            case .menu:
                guard let desktop else { return false }
                desktop()
            case .a: bigPicture()
            case .b: heroic()
            case .x: localGames()
            case .y: settings()
            default: return false
            }
            return true
        }
    }

    @ViewBuilder private var stores: some View {
        capsule(steamReady ? "Steam Big Picture" : "Set up Steam", symbol: steamReady ? "play.fill" : "arrow.down.circle.fill",
                key: "a", fill: .steamBlue, text: .black, action: bigPicture)
        capsule(heroicReady ? "Heroic Games Launcher" : "Set up Heroic Games Launcher",
                symbol: heroicReady ? "play.fill" : "arrow.down.circle.fill", key: "b", fill: .heroicViolet, text: .white,
                action: heroic)
    }

    @ViewBuilder private var others: some View {
        capsule("Local Games", symbol: "square.grid.2x2.fill", key: "x", fill: .steamSlate, text: .white, action: localGames)
        Button(action: settings) {
            Image(systemName: "gearshape.fill").font(.headline).foregroundStyle(.white)
                .frame(width: height, height: height)
                .background(Circle().fill(Color.steamSlate))
                .overlay(alignment: .topTrailing) { if pad.active { hint("y").offset(x: 4, y: -4) } }
                .contentShape(Circle())
        }
        .accessibilityLabel("Settings")
    }

    private func capsule(_ title: String, symbol: String, key: String, fill: Color, text: Color,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                Text(title)
                if pad.active { hint(key) }
            }
            .font(.headline).foregroundStyle(text)
            .padding(.horizontal, 26).frame(height: height)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
        }
    }

    private func hint(_ key: String) -> some View { Image(systemName: "\(key).circle.fill").font(.subheadline).opacity(0.8) }
}

// From a tap on Steam until Steam's own screen takes over, as Heroic shows "Starting Heroic…" (HeroicView).
struct SteamStarting: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView().tint(Color(.lightGray))
            Text("Starting Steam…").foregroundStyle(Color(.lightGray))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}

// Steam's dark blue with a soft glow of its light blue from the top left: the first screen, and behind Steam setup.
struct LauncherBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(rgb: 0x171a21), Color(rgb: 0x1b2838)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.steamBlue.opacity(0.22), .clear], center: .topLeading, startRadius: 10, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

extension Color {
    init(rgb: UInt32) { self.init(red: Double(rgb >> 16 & 0xff) / 255, green: Double(rgb >> 8 & 0xff) / 255, blue: Double(rgb & 0xff) / 255) }
    static let steamBlue = Color(rgb: 0x66c0f4), steamSlate = Color(rgb: 0x2a475e)
    static let heroicViolet = Color(rgb: 0x5b48c9)   // MacShack's own color for Heroic's button, not Heroic's brand
}
