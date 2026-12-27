import SwiftUI

struct HomeView: View {
    let close: () -> Void   // back to the first screen (also B)
    static let columns = [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 16, alignment: .top)]

    var body: some View {
        NavigationStack {
            LocalGamesContent()
            .navigationTitle("Local Games")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark", action: close) }
                ToolbarItem(placement: .topBarTrailing) { AddGameButton() }
            }
        }
        .padHandler { press in   // B closes
            guard press == .b else { return false }
            close()
            return true
        }
    }
}

// Local Games' grid, status and staged games: HomeView's page, and the desktop's Local Games window.
struct LocalGamesContent: View {
    @Environment(AppModel.self) private var app
    @Environment(PadNav.self) private var pad
    @Environment(\.unthemed) private var onDesktop
    @State private var focus = 0
    @State private var gridWidth: CGFloat = 0
    @State private var options: URL?
    private var error: String? { onDesktop ? nil : app.error }   // the desktop shows it in its card

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            StatusBanner(error: error).id("status")
            if !app.staged.isEmpty {
                Text("Ready to prepare").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                LazyVGrid(columns: HomeView.columns, spacing: 20) { ForEach(app.staged, id: \.self) { StagedTile(url: $0) } }
                    .padding(.horizontal)
            }
            LazyVGrid(columns: HomeView.columns, spacing: 20) {
                ForEach(Array(app.games.enumerated()), id: \.element) { i, url in
                    Group {
                        if url.pathExtension == "app" { GameTile(url: url, focused: pad.active && i == focus) }
                        else { WindowsTile(url: url, focused: pad.active && i == focus) }
                    }.id(url)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            .padding()
            if app.games.isEmpty && app.staged.isEmpty {
                ContentUnavailableView { Label("No games yet", systemImage: "gamecontroller") } description: {
                    Text("Add a game you own: a Windows .exe, a Mac .app, a .zip or the game's whole folder. MacShack copies it in; the original stays where it is.")
                        .frame(maxWidth: 480)
                } actions: { AddGameButton().buttonStyle(.borderedProminent) }
            }
        }
        .themed(picture: true)
        .onChange(of: focus) { _, i in
            if app.games.indices.contains(i) { withAnimation { scroll.scrollTo(app.games[i], anchor: .center) } }
        }
        .onChange(of: app.said) { if error != nil { withAnimation { scroll.scrollTo("status", anchor: .top) } } }
        .onChange(of: app.adding != nil) { _, adding in if adding { withAnimation { scroll.scrollTo("status", anchor: .top) } } }
        }
        .refreshable { app.scan() }
        .sheet(isPresented: Binding { options?.pathExtension == "app" } set: { if !$0 { options = nil } }) {
            if let options { GameOptions(url: options) }
        }
        .fullScreenCover(isPresented: Binding { options.map { $0.pathExtension != "app" } ?? false } set: { if !$0 { options = nil } }) {
            if let options { CompatibilityPanel(name: app.displayName(options)) }
        }
        .padHandler { press in   // A plays, Y opens the game's settings
            let games = app.games
            guard !games.isEmpty else { return false }
            focus = min(focus, games.count - 1)
            switch press {
            case .a: if !app.busy { app.launch(games[focus]) }
            case .y: options = games[focus]
            default:
                guard let j = gridMove(press, from: focus, count: games.count, columns: gridColumns(width: gridWidth)) else { return false }
                focus = j
            }
            return true
        }
    }
}

// The desktop's Local Games window: the count under the title, on the window's own gray, and + at its end.
struct LocalGamesWindow: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: 0) {
            Text(app.games.count == 1 ? "1 game" : "\(app.games.count) games")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.bottom, 4)
                .overlay(alignment: .trailing) {
                    Button { app.pickGame() } label: { Image(systemName: "plus").font(.system(size: 17)).frame(width: 44, height: 44).contentShape(.rect) }
                        .disabled(app.busy).accessibilityLabel("Add Game")
                }
                .zIndex(1)   // + reaches over the games below: easier to hit than it looks
            LocalGamesContent()
        }
    }
}

// Tap to play; hold for the frame cap, a forced resolution, memory swap, Prepare again, the game's log and Archive.
struct GameTile: View {
    @Environment(AppModel.self) private var app
    let url: URL
    var focused = false
    @AppStorage private var cap: Int
    @AppStorage private var swapMB: Int
    @AppStorage private var hud: Bool
    @AppStorage private var displaySize: String
    @AppStorage private var scale: Double
    @AppStorage("fpsCap") private var defaultCap = 60   // ShackGameFrameCap's default
    @State private var showLog = false
    @State private var confirmDelete = false

    init(url: URL, focused: Bool = false) {
        self.url = url
        self.focused = focused
        _cap = AppStorage(wrappedValue: -1, "fpsCap.\(url.deletingPathExtension().lastPathComponent)")
        _swapMB = AppStorage(wrappedValue: 0, "swapMB.\(url.deletingPathExtension().lastPathComponent)")   // read by ShackPlayMac.m; 0 = off
        _hud = AppStorage(wrappedValue: false, "hud.\(url.deletingPathExtension().lastPathComponent)")   // ShackPlayMac.m
        _displaySize = AppStorage(wrappedValue: "", "displaySize.\(url.deletingPathExtension().lastPathComponent)")   // ShackPlayMac.m, ShackMacLaunchNote.m
        _scale = AppStorage(wrappedValue: 0, "renderScale.\(url.deletingPathExtension().lastPathComponent)")   // ShackLoader's key
    }
    // The desktop the game sees (16:9, letterboxed on the phone); "" = the phone's own screen.
    private static let displaySizes = [("540p", "960x540"), ("720p", "1280x720"), ("900p", "1600x900"), ("1080p", "1920x1080")]
    private var name: String { app.displayName(url) }

    var body: some View {
        Button { app.launch(url) } label: {
            VStack(spacing: 6) {
                ArtTile(title: name, focused: focused) { await Artwork.icon(forApp: url) }
                .overlay(alignment: .topTrailing) { TypeBadge(url: url) }
                .overlay(alignment: .topLeading) { if app.isAway(url) { DriveAwayBadge().padding(6) } }
                Text(name).font(.caption).lineLimit(2).multilineTextAlignment(.center).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(app.isAway(url) ? "\(name), external drive not plugged in" : name)
        .disabled(app.busy)
        .contextMenu {
            Picker("Frame cap", selection: $cap) {
                Text("Default (\(capLabel(defaultCap)))").tag(-1)
                CapChoices()
            }
            .pickerStyle(.menu)
            // One picker for both keys: a render scale fills the screen, a forced size is letterboxed (and wins in the loader).
            Picker("Resolution", selection: Binding { displaySize.isEmpty ? String(scale) : displaySize }
                                                set: { if let s = Double($0) { scale = s; displaySize = "" } else { displaySize = $0; scale = 0 } }) {
                Text("Default").tag(String(0.0))
                Section("Full screen") { ForEach(renderScales, id: \.self) { Text(scaleLabel($0)).tag(String($0)) } }
                Section("16:9, letterboxed") { ForEach(Self.displaySizes, id: \.1) { Text($0.0).tag($0.1) } }
            }
            .pickerStyle(.menu)
            Toggle("Memory swap", systemImage: "memorychip", isOn: Binding { swapMB != 0 } set: { swapMB = $0 ? 6144 : 0 })
            Toggle("Metal HUD", systemImage: "speedometer", isOn: $hud)
            if !app.isOnDrive(url) { Button("Prepare again", systemImage: "arrow.triangle.2.circlepath") { app.prepare(url) }.disabled(app.busy) }
            Button("View log", systemImage: "doc.text") { showLog = true }
            if !app.isOnDrive(url) { Button("Archive", systemImage: "archivebox", role: .destructive) { app.archive(url) } }
            Button(app.isOnDrive(url) ? "Remove…" : "Delete…", systemImage: "trash", role: .destructive) { confirmDelete = true }.disabled(app.isOnDrive(url) && app.busy)
        }
        .deleteConfirmation($confirmDelete, name: name, onDrive: app.isOnDrive(url)) { app.delete(url) }
        .sheet(isPresented: $showLog) { NavigationStack { LogView(file: app.logURL(for: url)) } }
    }
}

// Frame cap, resolution, memory swap and the Metal HUD for one game, for a controller (Y in Local Games) as well as touch:
// left/right changes the cap, X toggles swap, A the HUD, B closes. Same settings as the tile's context menu.
struct GameOptions: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    let url: URL
    @AppStorage private var cap: Int
    @AppStorage private var swapMB: Int
    @AppStorage private var hud: Bool
    @AppStorage private var scale: Double
    @AppStorage("fpsCap") private var defaultCap = 60   // ShackGameFrameCap's default

    init(url: URL) {
        self.url = url
        _cap = AppStorage(wrappedValue: -1, "fpsCap.\(url.deletingPathExtension().lastPathComponent)")
        _swapMB = AppStorage(wrappedValue: 0, "swapMB.\(url.deletingPathExtension().lastPathComponent)")
        _hud = AppStorage(wrappedValue: false, "hud.\(url.deletingPathExtension().lastPathComponent)")
        _scale = AppStorage(wrappedValue: 0, "renderScale.\(url.deletingPathExtension().lastPathComponent)")   // ShackLoader's key
    }
    private static let scales: [Double] = [0] + renderScales
    private func stepScale(_ d: Int) {
        let i = Self.scales.firstIndex(of: scale) ?? 0
        scale = Self.scales[max(0, min(Self.scales.count - 1, i + d))]
    }
    private var title: String { app.displayName(url) }
    private var caps: [Int] { [-1, 0] + frameCaps }
    private func label(_ c: Int) -> String { c == -1 ? "Default (\(capLabel(defaultCap)))" : capLabel(c) }
    private func step(_ d: Int) {
        let i = caps.firstIndex(of: cap) ?? 0
        cap = caps[max(0, min(caps.count - 1, i + d))]
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(title).font(.title2.bold())
            HStack {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                Text("Frame cap: \(label(cap))").frame(minWidth: 220)
                Button { step(1) } label: { Image(systemName: "chevron.right") }
            }
            HStack {
                Button { stepScale(-1) } label: { Image(systemName: "chevron.up") }
                Text("Resolution: \(scaleLabel(scale))").frame(minWidth: 220)
                Button { stepScale(1) } label: { Image(systemName: "chevron.down") }
            }
            Toggle("Memory swap (X)", systemImage: "memorychip", isOn: Binding { swapMB != 0 } set: { swapMB = $0 ? 6144 : 0 })
                .frame(maxWidth: 300)
            Toggle("Metal HUD (A)", systemImage: "speedometer", isOn: $hud).frame(maxWidth: 300)
            Text("◀ ▶ frame cap · ▲ ▼ resolution · X swap · A HUD · B close").font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .presentationDetents([.medium])
        .padHandler { press in
            switch press {
            case .left: step(-1)
            case .right: step(1)
            case .up: stepScale(-1)
            case .down: stepScale(1)
            case .x: swapMB = swapMB != 0 ? 0 : 6144
            case .a: hud.toggle()
            case .b: dismiss()
            default: break
            }
            return true   // modal: nothing reaches Local Games underneath
        }
    }
}

// Which kind of game this is: Intel under AArchX, native arm64 that needs JIT (Unity Mono), or plain native arm64.
struct TypeBadge: View {
    @Environment(AppModel.self) private var app
    let url: URL

    var body: some View {
        HStack(spacing: 4) {
            if app.isOnDrive(url) { Image(systemName: "externaldrive").accessibilityLabel("On the external drive") }
            if url.pathExtension != "app" { Label("Windows", systemImage: "pc") }
            else if app.intelGames.contains(url) { Label("Intel", systemImage: "applelogo") }
            else if app.jitGames.contains(url) { Label("Arm+JIT", systemImage: "applelogo") }
            else { Label("Arm", systemImage: "applelogo") }
        }
        .font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
        .background(.ultraThinMaterial, in: Capsule()).padding(6)
        .fixedSize().dynamicTypeSize(...(.xLarge))   // larger, it covers the picture
    }
}

struct StagedTile: View {
    @Environment(AppModel.self) private var app
    let url: URL
    @State private var confirmDelete = false
    private var name: String { url.deletingPathExtension().lastPathComponent }

    var body: some View {
        VStack(spacing: 6) {
            ArtTile(title: name) { await Artwork.icon(forApp: url) }.opacity(0.6)
            Text(name).font(.caption).lineLimit(2).multilineTextAlignment(.center)
            Button("Prepare") { app.prepare(url) }.buttonStyle(.borderedProminent).controlSize(.small).disabled(app.busy)
        }
        .contextMenu { Button("Delete…", systemImage: "trash", role: .destructive) { confirmDelete = true }.disabled(app.busy) }
        .deleteConfirmation($confirmDelete, name: name) { app.delete(url) }
    }
}

extension View {
    // Deleting a game cannot be undone (Archive can): ask first.
    // onDrive: only MacShack's own record of it goes.
    func deleteConfirmation(_ shown: Binding<Bool>, name: String, onDrive: Bool = false, delete: @escaping () -> Void) -> some View {
        confirmationDialog(onDrive ? "Remove \(name)?" : "Delete \(name)?", isPresented: shown, titleVisibility: .visible) {
            Button(onDrive ? "Remove" : "Delete", role: .destructive, action: delete)
        } message: { Text(onDrive ? "The game stays on the external drive, and its saves stay too. Its prepared code goes." : "Removes the game and its prepared code. Saves stay.") }
    }
}

// Prepare and launch progress, JIT instructions and the last error, above the grid.
struct StatusBanner: View {
    @Environment(AppModel.self) private var app
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let offer = app.configOffer {
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(offer.game.deletingPathExtension().lastPathComponent) needs configuration to start. Set up auto-config?",
                          systemImage: "wrench.and.screwdriver")
                    HStack {
                        Button("Set up auto-config") { app.applyConfig() }.buttonStyle(.borderedProminent)
                        Button("Not now") { app.configOffer = nil }
                    }
                }.font(.footnote)
            }
            if app.ended {
                Label(LauncherView.steamEnded, systemImage: "checkmark.circle").font(.footnote)
            }
            if app.preparing {
                HStack(alignment: .lastTextBaseline, spacing: 16) {
                    ProgressView { Text(app.preparationStatus).monospacedDigit() }   // Cancel stays put while it counts
                    if app.adding != nil { Button("Cancel") { app.cancelAdd() } }
                }
            }
            else if !app.preparationStatus.isEmpty { Text(app.preparationStatus).font(.footnote).foregroundStyle(.secondary) }
            if !app.jitStatus.isEmpty { Label(app.jitStatus, systemImage: "bolt.fill").font(.footnote) }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
    }
}

// Frame caps are whole numbers of display refreshes (120 Hz: 60/40/30/24) so every frame stays on screen equally
// long; 0 = uncapped (up to the display's rate). The loader reads `fpsCap.<Name>`, else the default `fpsCap`.
@MainActor var displayHz: Int { UIScreen.main.maximumFramesPerSecond }   // ponytail: main screen; games only run on the device's own panel
@MainActor var frameCaps: [Int] { (1...5).map { displayHz / $0 }.filter { 24...60 ~= $0 } }   // 60, the default, on a 60 Hz screen too
@MainActor func capLabel(_ cap: Int) -> String { cap == 0 ? "\(displayHz) (uncapped)" : "\(cap) fps" }
// Render scales (`renderScale.<Name>`): full screen, fewer pixels, cooler GPU. 0 = the default (`renderScale`, else 2x).
let renderScales: [Double] = [3, 2, 1.5, 1]
@MainActor func scaleName(_ s: Double) -> String {
    let screen = UIScreen.main
    return s == screen.scale ? "Full Retina" : s == screen.scale / 2 ? "Half Retina" : "\(s.formatted())x"
}
@MainActor func scaleLabel(_ s: Double) -> String {
    let p = UIScreen.main.bounds.size
    return s == 0 ? "Default" : "\(scaleName(s)) (\(Int(max(p.width, p.height) * s))×\(Int(min(p.width, p.height) * s)))"
}

struct CapChoices: View {
    var body: some View {
        Text(capLabel(0)).tag(0)
        ForEach(frameCaps, id: \.self) { Text(capLabel($0)).tag($0) }
    }
}
