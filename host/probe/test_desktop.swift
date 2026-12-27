// Simulator preview of the desktop (host/DesktopScreen.swift, DesktopDock.swift, DesktopWindow.swift) without the rest of
// MacShack, which has no simulator build. Window contents are placeholders, except Settings: its layout
// (DesktopSettingsLayout.swift) with the Desktop & Dock pane in every pane.
// Booted simulator, landscape:
// S=$(xcrun --sdk iphonesimulator --show-sdk-path); A=/tmp/Desktop.app; mkdir -p $A
// swiftc -parse-as-library -target arm64-apple-ios26.0-simulator -sdk $S -import-objc-header shims/ShackScenes.h host/Launcher.swift host/PadNav.swift \
//   host/DesktopModel.swift host/DesktopScreen.swift host/DesktopDock.swift host/DesktopWindow.swift \
//   host/DesktopSettingsLayout.swift host/DesktopPicture.swift host/FilesModel.swift host/FilesWindow.swift \
//   host/DesktopPins.swift host/DesktopIcons.swift host/VDFParser.swift \
//   host/probe/test_desktop.swift -o $A/Desktop && cp host/probe/test_desktop.plist $A/Info.plist \
//   && cp host/Assets.xcassets/ShackLogo.imageset/ShackLogo.png $A/ && codesign -fs - $A
// xcrun simctl install booted $A && xcrun simctl launch booted com.example.desktop-preview [-open games,settings,files] [-filesDemo YES [-filesAt Home/Games/Mac] [-filesView icons] [-pinDemo YES] [-driveDemo here|away]] [-silentDemo YES] \
//   [-starting YES] [-iconFile path [-iconFor steam…classic]] [-away N] [-notice words] [-desktop.ownPicture YES] [-dock.edge left|bottom|right] [-dock.size 36…84] [-dock.clear NO] [-menuBar.scale 0.8…1.5] [-menuBar.background YES]
// xcrun simctl io booted screenshot /tmp/desktop.png
import SwiftUI

@main
struct DesktopPreview: App {
    // -filesDemo YES: an App Group as on a device, in tmp: the shared home with Steam's folder and a Heroic prefix,
    // Windows, Steam's library with a game's prefix (z: → /, as Wine makes), links (one broken), an app with an icon.
    static func filesDemo() -> URL {
        let fm = FileManager.default
        let g = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("FilesDemoGroup", isDirectory: true)
        try? fm.removeItem(at: g)
        func file(_ path: String, _ text: String = "") {
            let u = g.appendingPathComponent(path)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: u)
        }
        func link(_ path: String, _ to: String) { try? fm.createSymbolicLink(atPath: g.appendingPathComponent(path).path, withDestinationPath: to) }
        file("Home/Library/Application Support/Steam/config/config.vdf", "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\" { \"AutoUpdateWindowEnabled\" \"0\" }\n\t\t}\n\t}\n}\n")
        file("Home/Library/Application Support/Steam/logs/bootstrap_log.txt", String(repeating: "[2026-12-14 22:00:00] Startup - updater built Dec 10 2026\n", count: 400))
        file("Home/Library/Preferences/.keep")
        let library = "Home/Library/Application Support/Steam/steamapps"   // two installed games: pinned by -pinDemo YES
        for (id, name) in [("1001", "Lantern Keep"), ("1002", "Hollow Wanderer Deluxe")] {
            file("\(library)/appmanifest_\(id).acf", "\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"name\"\t\t\"\(name)\"\n\t\"installdir\"\t\t\"\(name)\"\n}\n")
            file("\(library)/common/\(name)/readme.txt")
        }
        try? PropertyListSerialization.data(fromPropertyList: ["AutoUpdate": false, "Volume": 0.8], format: .binary, options: 0)
            .write(to: g.appendingPathComponent("Home/Library/Preferences/com.example.game.plist"))
        file("Home/Games/Heroic/Hollow Wanderer/Game.exe", "MZ")
        file("Home/Prefixes/Hollow Wanderer/system.reg", "WINE REGISTRY Version 2")
        file("Home/Prefixes/Hollow Wanderer/drive_c/users/steamuser/Documents/save1.dat", "save")
        let pfx = "SteamLibrary/steamapps/compatdata/1145360/pfx"
        file("\(pfx)/system.reg", "WINE REGISTRY Version 2")
        file("\(pfx)/drive_c/users/steamuser/AppData/Roaming/Game/settings.ini", "[Video]\nFullscreen=1\n")
        try? fm.createDirectory(at: g.appendingPathComponent("\(pfx)/dosdevices"), withIntermediateDirectories: true)
        link("\(pfx)/dosdevices/c:", "../drive_c")
        link("\(pfx)/dosdevices/z:", "/")
        link("\(pfx)/drive_c/users/steamuser/My Documents", "Documents")
        file("Windows/setup.json", "{\"version\": 3}")
        link("Home/Old Saves", "../Gone")
        file("Home/Games/Mac/Lantern.app/Contents/MacOS/Lantern", "")
        try? PropertyListSerialization.data(fromPropertyList: ["CFBundleIconFile": "Lantern"], format: .xml, options: 0)
            .write(to: g.appendingPathComponent("Home/Games/Mac/Lantern.app/Contents/Info.plist"))
        if let icns = UserDefaults.standard.string(forKey: "filesIcon"), let data = fm.contents(atPath: icns) {
            try? fm.createDirectory(at: g.appendingPathComponent("Home/Games/Mac/Lantern.app/Contents/Resources"), withIntermediateDirectories: true)
            try? data.write(to: g.appendingPathComponent("Home/Games/Mac/Lantern.app/Contents/Resources/Lantern.icns"))
        }
        return g
    }

    @State private var pad = PadNav()
    @State private var shell = ShellSettings()
    @State private var desk = DesktopState()
    @State private var pressed = ""
    @State private var notice = UserDefaults.standard.string(forKey: "notice")   // -notice "words": the error card
    @State private var away = false   // -away N: as LauncherView while Steam runs, after N s and for 20 s
    @State private var search = ""   // a text field, to see that the on-screen keyboard leaves the desktop alone

    var body: some Scene {
        WindowGroup {
          Group {
           if away {
            SteamStarting()
           } else {
            DesktopScreen(state: desk, status: MenuStatus(controller: true, battery: 0.82), notice: $notice, launch: { pressed = $0.title }, play: { pressed = "play \($0.title) \($0.app ?? 0)" }) { app in
                if app == .settings {
                    SettingsLayout(pane: Binding { desk.pane } set: { desk.pane = $0 }, shown: { _ in true },
                                   cardStatus: "Signing and JIT ready") {
                        NavigationStack {   // as DesktopSettings: a stack per pane
                            PaneForm {
                                DesktopDockPane()
                                Section {   // a pushed page, as Logs opens a log
                                    NavigationLink("Pushed page") {
                                        ScrollView { Text("A log's lines").font(.system(.caption2, design: .monospaced)).padding() }
                                            .navigationTitle("example.log").navigationBarTitleDisplayMode(.inline).paneBackground()
                                    }
                                    .paneRow()
                                }
                            }
                            .toolbar(.hidden, for: .navigationBar)
                                .containerBackground(.clear, for: .navigation)
                        }
                    }
                } else {
                    VStack(spacing: 16) {
                        TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(width: 240)
                        Text("\(app.title) window").font(.title2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(alignment: .center) { Text(pressed).font(.headline).foregroundStyle(.white).offset(y: 220) }
           }
          }
            .overlay { if UserDefaults.standard.bool(forKey: "starting") { SteamStarting() } }
            .overlay {
                if UserDefaults.standard.bool(forKey: "silentDemo") {
                    SilentSteamScreen(title: "Lantern Keep", text: "Checking Steam Cloud saves…", playing: false, quitting: false, stuck: false, opening: false, openNow: nil, quit: {}, forceQuit: {})
                }
            }
            .environment(pad)
            .environment(shell)
            .task {   // -iconFile <path> [-iconFor games]: that file as a dock icon, as Desktop & Dock's Files choice saves it
                guard let path = UserDefaults.standard.string(forKey: "iconFile"), let data = FileManager.default.contents(atPath: path) else { return }
                let app = DeskApp(rawValue: UserDefaults.standard.string(forKey: "iconFor") ?? "") ?? .games
                if DockIcon.save(data, for: app) { shell.iconStamp += 1 } else { pressed = "icon not read" }
            }
            .task {
                let after = UserDefaults.standard.double(forKey: "away")
                guard after > 0 else { return }
                try? await Task.sleep(for: .seconds(after)); away = true
                try? await Task.sleep(for: .seconds(0.5))
                _ = malloc_zone_pressure_relief(nil, 0)   // as AppModel.launchSteamClient
                try? await Task.sleep(for: .seconds(20)); away = false
            }
            .onAppear {
                if UserDefaults.standard.bool(forKey: "filesDemo") { desk.fileRoots.group = Self.filesDemo() }
                if UserDefaults.standard.bool(forKey: "pinDemo"), let group = desk.fileRoots.group {
                    for name in ["Lantern Keep", "Hollow Wanderer Deluxe"] {
                        let url = group.appendingPathComponent("Home/Library/Application Support/Steam/steamapps/common/\(name)")
                        if let pin = try? DeskPin.make(url, .folder, roots: desk.fileRoots) { desk.pins.add(pin) }
                    }
                }
                if let drive = UserDefaults.standard.string(forKey: "driveDemo"), let group = desk.fileRoots.group {   // a folder of games on an external drive, one pinned
                    let fm = FileManager.default, folder = group.deletingLastPathComponent().appendingPathComponent("DemoDrive/test", isDirectory: true)
                    for (at, text) in [(folder.appendingPathComponent("Star Hopper/Star Hopper.exe"), "MZ"), (group.appendingPathComponent("LocalGames/Star Hopper/game.json"), "{}")] {
                        try? fm.createDirectory(at: at.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? Data(text.utf8).write(to: at)
                    }
                    desk.fileRoots.drives = [.init(library: "one", name: folder.lastPathComponent, url: folder, away: drive == "away"),
                                            .init(library: "two", name: "More Games", url: folder.deletingLastPathComponent().appendingPathComponent("More Games"), away: true)]
                    desk.driveGames = ["one/Star Hopper/Star Hopper.exe": "LocalGames/Star Hopper"]
                    if drive == "away" { desk.away = ["LocalGames/Star Hopper"] }
                    if let pin = try? DeskPin.make(group.appendingPathComponent("LocalGames/Star Hopper"), .folder, roots: desk.fileRoots) { desk.pins.add(pin) }
                }
                pad.start()
                desk.pane = .desktop
                for name in (UserDefaults.standard.string(forKey: "open") ?? "").split(separator: ",") {
                    if let app = DeskApp(rawValue: String(name)) { desk.open(app) }
                }
            }
            .task {   // -filesAt <path under the demo group> [-filesView icons]: the first Files window there (once it's open)
                guard let at = UserDefaults.standard.string(forKey: "filesAt"), let group = desk.fileRoots.group else { return }
                try? await Task.sleep(for: .seconds(1))
                guard let w = desk.stack.windows.first(where: { $0.app == .files }) else { return }
                var s = FilesWindowState(history: FileHistory(current: at == "drive" ? desk.fileRoots.drives.first?.url ?? group : group.appendingPathComponent(at)))
                s.view = FilesView(rawValue: UserDefaults.standard.string(forKey: "filesView") ?? "") ?? .list
                desk.files[w.id] = s
            }
        }
    }
}
