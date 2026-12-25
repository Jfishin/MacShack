import SwiftUI
import UniformTypeIdentifiers

// Every setting, top to bottom: Big Picture, the Steam client, game defaults, look, advanced, this device. Close or B
// returns to the first screen.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    let close: () -> Void
    let setUpSteam: (SteamSetup.Mode) -> Void   // update or repair: LauncherView runs SteamSetupView
    let windowsGames: () -> Void   // LauncherView shows WindowsGamesView

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            Form {
                SteamBigPictureSection()
                SteamClientSection(setUpSteam: setUpSteam)
                WindowsGamesLinkSection(open: windowsGames)
                GameDefaultsSection()
                Section {
                    NavigationLink { CustomizeView() } label: { Label("Customization", systemImage: "paintpalette") }
                }
                AdvancedSection {
                    NavigationLink("JIT & signing") { JITSigningView() }
                    NavigationLink("Logs") { LogBrowser() }
                    NavigationLink("Self-test") { ProbeView() }
                }
                HardwareSection()
            }
            .themed()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark", action: close) } }
            .navigationDestination(isPresented: $app.showProbe) { ProbeView() }
        }
        .padHandler { press in   // ponytail: B closes Settings from a pushed page too
            guard press == .b else { return false }
            close()
            return true
        }
    }
}

// Big Picture's own frame rate and resolution. How hard Big Picture and the games it starts may work the phone. Low Power
// Mode runs the UI at 60 Hz and stays cool; uncapped, Chromium drew Big Picture at the panel's 120 Hz and full 3x
// resolution.
struct SteamBigPictureSection: View {
    @AppStorage("steamUI.fpsCap") private var uiCap = 60   // ShackSteamUIFrameCap's default
    @AppStorage("steamUI.renderScale") private var uiScale = 2.0   // ShackSteamUIRenderScale's default
    var body: some View {
        Section {
            Picker("Frame rate", selection: $uiCap) { CapChoices() }
            Picker("Resolution", selection: $uiScale) {
                ForEach(renderScales, id: \.self) { Text(scaleLabel($0)).tag($0) }
            }
        } header: { Text("Steam Big Picture") } footer: {
            Text("Lower draws fewer frames and pixels: less power, less heat. The frame rate also changes from the MacShack menu; resolution when Steam starts. Hold \(DeviceInfo.menuSpot) in Steam or in a game for the MacShack menu.")
        }
    }
}

// The Steam client: its version, the tested-version lock, update and repair.
struct SteamClientSection: View {
    let setUpSteam: (SteamSetup.Mode) -> Void   // update or repair: LauncherView runs SteamSetupView
    @Environment(AppModel.self) private var app
    @AppStorage("steamClient.lockTested") private var lockTested = true   // SteamSetup.lockTested
    var body: some View {
        Section {
            LabeledContent("Installed", value: SteamSetup.installedLabel)
            Toggle("Lock to tested version", isOn: $lockTested)
            Button("Update to latest Steam") { lockTested = false; setUpSteam(.update) }.disabled(app.steamRunning)
            Button("Repair Steam") { setUpSteam(.repair) }.disabled(app.steamRunning)
        } header: { Text("Steam client") } footer: {
            Text(app.steamRunning ? "Steam is running for your pinned games. Close and reopen MacShack to update or repair it."
                : "Tested is the Steam this MacShack was tested with. Update brings Valve's newest, untested. Repair downloads and prepares all of Steam again. Your sign-in, games and settings stay.")
        }
    }
}

// The way to Windows games, once MacShack Play is installed or they were set up.
struct WindowsGamesLinkSection: View {
    let open: () -> Void
    var body: some View {
        if WindowsSetup.playInstalled || WindowsSetup.stamp != nil {
            Section {
                Button("Windows games") { open() }
            } header: { Text("Windows games") } footer: {
                Text(WindowsSetup.stamp != nil ? "Set up: Windows games from Steam, Heroic and Local Games run in MacShack Play."
                                               : "MacShack Play is installed. Set up Windows games to play them from Steam, Heroic and Local Games.")
            }
        }
    }
}

// Advanced: the Metal HUD, JIT status and the last error. Classic Settings puts its links (JIT & signing, Logs,
// Self-test) in the middle; the desktop's Settings gives them their own panes.
struct AdvancedSection<Links: View>: View {
    @Environment(AppModel.self) private var app
    @AppStorage("metalHUD") private var metalHUD = false
    let links: Links
    init(@ViewBuilder links: () -> Links) { self.links = links() }
    var body: some View {
        Section("Advanced") {
            Toggle("Metal performance HUD", isOn: $metalHUD)
            links
            if !app.jitStatus.isEmpty { Text(app.jitStatus).font(.footnote) }
            if let e = app.error { Text(e).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
        }
    }
}

extension AdvancedSection where Links == EmptyView {
    init() { self.init { EmptyView() } }
}

// Every game's frame cap and resolution unless its own (its tile menu in Local Games, the MacShack menu) says otherwise. Lower is
// cooler: Low Power Mode holds the panel to 60, which is the default cap.
struct GameDefaultsSection: View {
    @AppStorage("fpsCap") private var defaultCap = 60   // ShackGameFrameCap's default
    @AppStorage("renderScale") private var defaultScale = 2.0   // ShackGameRenderScale's default
    var body: some View {
        Section {
            Picker("Frame cap", selection: $defaultCap) { CapChoices() }
            Picker("Resolution", selection: $defaultScale) {
                ForEach(renderScales, id: \.self) { Text(scaleLabel($0)).tag($0) }
            }
        } header: { Text("Games") } footer: {
            Text("A game's own setting wins: its tile in Local Games, or the MacShack menu while it runs. The frame cap changes at once from that menu; resolution at the next launch.")
        }
    }
}

// The one-time setup, also done by onboarding: the development identity MacShack signs games with, and the pairing file
// its own JIT needs. Each has a card that says plainly whether it's ready; the button to set it up is prominent only
// while it isn't. Both pickers (and AirDrop) go through AppModel.receive; the .p12's password prompt is MacShackApp's.
struct JITSigningView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.paneCard) private var paneCard
    @State private var showImporter = false
    @State private var showPairingImporter = false
    @State private var profileEnds: Date?   // the embedded profile's end: games can be signed until then

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { signing; jit }.fixedSize(horizontal: false, vertical: true)   // even heights
                    VStack(spacing: 16) { signing; jit }
                }
                DisclosureGroup("How to set these up") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Signing: on your Mac open Keychain Access > My Certificates, export the Apple Development identity used to sign MacShack as .p12 with a password, and AirDrop it to this device. The identity stays in this device's When Unlocked keychain.")
                        Text("JIT: Unity and Intel games need it. With an RPPairing file (idevice_pair's RPPairing format, or the one StikDebug uses) MacShack enables it itself: keep LocalDevVPN connected and Developer Mode on. After a reboot the first launch also downloads and mounts the Developer Disk Image.")
                    }
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
                }
                .padding(14)
                .background(cardFill, in: .rect(cornerRadius: 14, style: .continuous))
            }
            .padding(16)
        }
        .themed()
        .navigationTitle("JIT & Signing")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pkcs12]) { result in
            if case .success(let url) = result { app.receive(url) }
        }
        .fileImporter(isPresented: $showPairingImporter, allowedContentTypes: [.propertyList, .data]) { result in
            if case .success(let url) = result { app.receive(url) }
        }
        .task(id: app.certificateReady) {
            profileEnds = (try? ShackSigner.signingContext())?["profileExpiration"] as? Date
        }
    }

    private var cardFill: Color { paneCard ?? Color(.secondarySystemGroupedBackground) }

    private var signing: some View {
        let ready = app.certificateReady
        return card(symbol: ready ? "checkmark.seal.fill" : "exclamationmark.triangle.fill", tint: ready ? .green : .orange,
                    title: "Signing identity", state: ready ? "Ready" : "Not set up",
                    detail: ready ? profileEnds.map { "Games can be signed until \($0.formatted(date: .abbreviated, time: .omitted))." }
                                    ?? "MacShack signs your games with it."
                                  : "MacShack needs your development identity (.p12) to sign games.",
                    message: app.signingStatus) {
            if ready {
                Button("Test Signing") { app.runSigningProof() }.buttonStyle(.bordered).disabled(app.busy)
                Button("Replace .p12…") { showImporter = true }.buttonStyle(.bordered).disabled(app.busy)
            } else {
                Button("Import .p12…") { showImporter = true }.buttonStyle(.borderedProminent).disabled(app.busy)
                Button("Test Signing") { app.runSigningProof() }.buttonStyle(.bordered).disabled(app.busy)
            }
        }
    }

    private var jit: some View {
        let ready = app.pairingReady
        return card(symbol: ready ? "bolt.fill" : "bolt.slash.fill", tint: ready ? .green : .yellow,
                    title: "JIT", state: ready ? "Ready" : "Through StikDebug",
                    detail: ready ? "Pairing file imported: MacShack turns JIT on by itself."
                                  : "Without a pairing file, start JIT games from StikDebug.",
                    message: app.jitStatus) {
            if ready {
                Button("Replace Pairing File…") { showPairingImporter = true }.buttonStyle(.bordered)
            } else {
                Button("Import Pairing File…") { showPairingImporter = true }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func card(symbol: String, tint: Color, title: String, state: String, detail: String, message: String,
                      @ViewBuilder buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 46, height: 46)
                    .background(tint.opacity(0.18), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline).foregroundStyle(.secondary)
                    Text(state).font(.title3.bold())
                }
            }
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !message.isEmpty {
                Text(message).font(.footnote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) { buttons() }.controlSize(.regular)
        }
        .padding(16)
        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(cardFill, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

// Every log MacShack and its games write: Documents/Logs and the games' own logs under Library/Logs (Unity's
// Player.log), newest first.
struct LogBrowser: View {
    @State private var files: [URL] = []
    var body: some View {
        List(files, id: \.self) { file in
            NavigationLink { LogView(file: file) } label: {
                VStack(alignment: .leading) {
                    Text(file.lastPathComponent)
                    Text(file.deletingLastPathComponent().lastPathComponent).font(.caption).foregroundStyle(.secondary)
                }
            }
            .paneRow()
        }
        .navigationTitle("Logs")
        .onAppear { files = Self.scan() }
    }

    static func scan() -> [URL] {
        let fm = FileManager.default
        let roots = [AppModel.logs, fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs").resolvingSymlinksInPath()]
        var found: [URL] = []
        for root in roots {
            let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey])
            while let url = walker?.nextObject() as? URL {
                if url.pathExtension == "log" { found.append(url) }
            }
        }
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return found.sorted { date($0) > date($1) }
    }
}

// The last 200 KB of a log (game logs grow to megabytes), selectable, with a share button for the whole file.
struct LogView: View {
    let file: URL
    @State private var text = ""
    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "(empty or missing)" : text)
                .font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle(file.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ShareLink(item: file) }
        .paneBackground()
        .task { text = Self.tail(file) }
    }

    static func tail(_ file: URL, bytes: UInt64 = 200_000) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }
}
