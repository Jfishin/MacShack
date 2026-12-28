import SwiftUI
import UIKit

// Local state behind the launcher, Local Games and Settings: what is in Documents/Staging and Documents/Games, the
// on-device prepare, starting games in MacShack Play, the Steam client (once per process: its hooks are process-wide),
// and the signing identity.
@Observable
@MainActor
final class AppModel {
    var games: [URL] = []
    var staged: [URL] = []
    var jitGames: Set<URL> = []       // Unity Mono and Intel games: both need JIT
    var intelGames: Set<URL> = []     // the x86_64 ones, run under AArchX
    var preparing = false
    var preparationStatus = ""
    var jitStatus = ""
    var error: String? { didSet { said += 1 } }
    private(set) var said = 0      // the same reason again is said again
    var launched = false   // the Steam client runs in this process
    var signingBusy = false
    var signingStatus = ""
    let steamSetup = SteamSetup()   // Valve's Steam client onto this device (SteamSetup.swift)
    let windowsSetup = WindowsSetup()   // Windows games onto this device (WindowsSetup.swift)
    var openPage: LauncherView.Page?    // a page another app asked for (MacShack Play's "Set up Windows games")
    var pendingCertificate: Data?   // a received .p12 waiting for its password (MacShackApp's prompt)
    var askPassword = false
    var certificateReady = AppModel.identityValid   // onboarding: a valid identity whose test library loaded
    var pairingReady = AppModel.hasPairingFile
    @ObservationIgnored private var autoLaunched = false
    var ended = false   // Steam quit: MacShack is back, and Big Picture needs a fresh process
    var configOffer: (game: URL, rules: [AutoConfig.Rule])?   // Local Games asks to set up auto-config (AutoConfig.swift)

    // + and Windows games (AddGame.swift). In `games` they stand among the Mac ones; a URL that doesn't end in .app is one.
    var windowsGames: [URL: WindowsGame] = [:]
    var picking = false             // Files is open
    var question: AddQuestion?
    var adding: Adding?
    var playing: URL?               // a Windows game that is out in MacShack Play
    var drives: [DriveFolder] = []  // the folders on external drives (ExternalDrive.swift)
    var drivesRead = false          // that list was read
    var driveStatus = ""
    var steamPlaces = Set(UserDefaults.standard.stringArray(forKey: "drive.steam") ?? []) { didSet { UserDefaults.standard.set(steamPlaces.sorted(), forKey: "drive.steam") } }   // Steam libraries on drives that Steam uses
    var steamWrites = Set(UserDefaults.standard.stringArray(forKey: "drive.steam.writes") ?? []) { didSet { UserDefaults.standard.set(steamWrites.sorted(), forKey: "drive.steam.writes") } }     // those of them where Steam may update and install
    var steamFound: [String: [String]] = [:]    // in each folder on a drive that is there
    var driveScans = Set(UserDefaults.standard.stringArray(forKey: "drive.scans") ?? []) { didSet { UserDefaults.standard.set(driveScans.sorted(), forKey: "drive.scans") } }
    @ObservationIgnored var looking = Set<String>()     // the drives that are being looked for
    @ObservationIgnored var unpin: (Set<String>) -> Void = { _ in }     // games, by path: LauncherView has the pins
    @ObservationIgnored var pinned = Set<String>()     // the pinned Local Games, by path
    var scans = 0                   // how often the games were read: the pins read their pictures again too
    @ObservationIgnored var tapped: String?   // the .exe whose folder Files is asked for
    @ObservationIgnored private var starting: String?   // the game `preparing` is for, when it is a start
    @ObservationIgnored private var hostRoot: UIViewController?

    // Silent Steam (ShackSteamSilent.h): this process's Steam runs without its UI, for games pinned to the desktop. A
    // game on its way or running has the screen; between games MacShack does, and Steam stays signed in behind it.
    struct SilentGame: Equatable { var title: String; var text: String; var playing = false }
    var silentSteam = false
    var silentGame: SilentGame?
    // Steam needs its UI for that game (a dialog): MacShack is on its way to starting afresh with Big Picture.
    var handingOver = false
    var canOpenNow = false   // that waits for Steam to finish (a game's saves may still upload): the player may stop waiting
    @ObservationIgnored private var silentPlayed = false   // a game ran over this silent Steam

    var steamRunning: Bool { launched && !ended }   // its files must stay as they are

    // Steam (or a pinned game over it) has the screen.
    var steamOnScreen: Bool { handingOver || launched && !ended && (!silentSteam || silentGame != nil) }
    var busy: Bool { steamOnScreen || preparing || signingBusy }

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var logs: URL {
        let dir = documents.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        // Before anything reads Application Support (Appearance does, right after this object: MacShackApp creates
        // AppModel first): MacShack's Library folders become links into the shared home, moved there the first time.
        _ = ShackHomeEnsure()
        _ = ShackHomePrefsSync()
        ShackHomeMirrorLogs()
        NotificationCenter.default.addObserver(forName: Notification.Name("ShackGameNotStarted"), object: nil, queue: .main) { [weak self] note in
            let why = note.object as? String
            MainActor.assumeIsolated {   // over Big Picture the island overlay says it (GameOverlay.swift)
                guard let self, !self.launched || self.ended || self.silentSteam else { return }
                self.error = why
            }
        }
        NotificationCenter.default.addObserver(forName: Notification.Name("ShackGamePreparing"), object: nil, queue: .main) { [weak self] note in
            let line = note.object as? String
            MainActor.assumeIsolated { if let self, self.preparing, let line { self.preparationStatus = line } }
        }
        NotificationCenter.default.addObserver(forName: Notification.Name("ShackGuestExited"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.gameEnded() }
        }
    }

    // Steam quit (its main returned): MacShack's own screen comes back. Big Picture needs a fresh process.
    private func gameEnded() {
        guard launched, !ended else { return }
        if silentSteam, !handingOver { release() }
        GameOverlay.hide()
        if !handingOver { silentGame = nil }
        _ = ShackHomePrefsSync()   // Steam's settings for MacShack Play
        ShackHomeMirrorLogs()
        if let root = hostRoot, let window = ShackDeviceScene()?.windows.first {
            window.rootViewController = root
            root.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        ended = true
        Task.detached { ShackSteamDriveEnd() }
        scan()
    }

    func scan() {
        guard !preparing && !steamOnScreen else { return }
        pairingReady = Self.hasPairingFile   // a pairing file can also arrive by Files or devicectl
        do { try ShackInstaller.recoverInterruptedInstalls() } catch { self.error = error.localizedDescription }
        games = apps(in: "Games")
        staged = apps(in: "Staging")
        jitGames = Set(games.filter { ShackInstaller.requiresJIT(atAppPath: $0.path) })
        intelGames = Set(games.filter { ShackInstaller.translates(atAppPath: $0.path) })
        scanWindows()
        scans += 1
    }

    // What a tile shows: the folder name, which is also the key for saves, logs and settings.
    func displayName(_ url: URL) -> String { LocalGames.name(of: url) }

    private func apps(in folder: String) -> [URL] {
        let dir = Self.documents.appendingPathComponent(folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var found = items.filter { $0.pathExtension == "app" }
        if folder == "Staging" { found = found.map { StagedFolder.gogGame(in: $0) ?? $0 } + items.compactMap(StagedFolder.game) }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func prepare(_ url: URL) {
        guard !busy else { return }
        preparing = true
        starting = nil
        error = nil
        preparationStatus = "Preparing \(url.deletingPathExtension().lastPathComponent)…"
        ShackKeepScreenOn(true, "Prepare")
        let path = url.path, log = Self.logs.appendingPathComponent("preparation.log")
        DispatchQueue.global(qos: .userInitiated).async {
            let result: String
            do {
                let app = try StagedFolder.unpack(URL(fileURLWithPath: path), staging: Self.documents.appendingPathComponent("Staging"), games: Self.documents.appendingPathComponent("Games"))
                result = try ShackInstaller.installApp(atPath: app.path)
                Self.forgetPlayCopy(app.deletingPathExtension().lastPathComponent, code: false)
            } catch { result = error.localizedDescription }
            try? result.write(to: log, atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                self.preparing = false
                ShackKeepScreenOn(false, "Prepare")
                self.preparationStatus = result
                self.scan()
            }
        }
    }

    // A tap in Local Games: the game runs in MacShack Play (host/ShackPlayMac.m), prepared for Play first when needed.
    // When it ends, its log may name a fix (auto-config).
    func launch(_ url: URL) {
        let name = displayName(url)
        guard !mustWait(name), !mustStop(before: url), !driveMissing(for: url) else { return }
        guard WindowsSetup.playInstalled else { error = ShackPlayMissing; return }
        starting = name
        guard url.pathExtension == "app" else { launchWindows(url); return }
        AutoConfig.prepare(game: url)   // remembered/known launch arguments, before Play reads the .args
        error = nil
        preparing = true
        preparationStatus = "Starting \(name) in MacShack Play…"
        DispatchQueue.global(qos: .userInitiated).async {
            var why: String?
            do {
                let (app, place) = try Self.onDrive(url)
                ShackPlayMacRun(name, app, place) { status in
                    DispatchQueue.main.async {
                        if app != nil, status == ENODEV { self.error = Self.playCannotOpenDrive } else { self.checkConfig(url) }
                    }
                }
            } catch { why = error.localizedDescription }
            DispatchQueue.main.async { self.preparing = false; self.preparationStatus = ""; if let why { self.error = why } }
        }
    }

    // Local Games' tiles are dimmed while MacShack is busy, a pin can still be tapped: it says why nothing starts, for as
    // long as that is so.
    private func mustWait(_ title: String) -> Bool {
        guard busy, !steamOnScreen else { return busy }
        say(pinWait(title, adding != nil ? .adding : signingBusy ? .signing : starting.map { .starting($0) } ?? .preparing)) { self.busy }
        return true
    }
    func showPlay() { if let url = URL(string: ShackPlayScheme(ShackPlayHostBundleID()) + "://") { UIApplication.shared.open(url) } }

    // With a pairing file the MacShackJIT extension gives MacShack Play its JIT (host/ShackPlay.m).
    static var hasPairingFile: Bool { FileManager.default.fileExists(atPath: ShackJITPairingFileURL().path) }

    func importPairingFile(_ data: Data) {
        let url = ShackJITPairingFileURL()
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            jitStatus = "Pairing file imported. JIT games now start without StikDebug."
            pairingReady = Self.hasPairingFile
        } catch { jitStatus = error.localizedDescription }
    }

    // Out of Local Games without deleting anything: Documents/Games/<Name>.app (+ .args) -> Documents/Archive.
    // Move it back with Files ("On My iPhone > MacShack") to restore.
    func archive(_ url: URL) {
        let fm = FileManager.default
        let dest = Self.documents.appendingPathComponent("Archive", isDirectory: true)
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        do {
            try fm.moveItem(at: url, to: dest.appendingPathComponent(url.lastPathComponent))
            games.removeAll { $0 == url }   // now: scan() waits while another game comes in
            let side = url.deletingPathExtension().appendingPathExtension("args")
            try? fm.moveItem(at: side, to: dest.appendingPathComponent(side.lastPathComponent))
        } catch { NSLog("[MacShack] archive %@: %@", url.lastPathComponent, "\(error)") }
        scan()
    }

    // For good: the .app (staged or installed), its .args, its prepared code in Library/Guests/<Name> and MacShack
    // Play's copy. Saves (Library/Application Support, Preferences) stay, so preparing the game again continues.
    func delete(_ url: URL) {
        let fm = FileManager.default
        let name = url.deletingPathExtension().lastPathComponent
        let games = Self.documents.appendingPathComponent("Games", isDirectory: true)
        let guests = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Guests/\(name)")
        for item in [url, guests, games.appendingPathComponent("\(name).args")] + (isOnDrive(url) ? [AutoConfig.argsURL(game: url)] : [])   // there: only its record
            where fm.fileExists(atPath: item.path) {
            do { try fm.removeItem(at: item) } catch { NSLog("[MacShack] delete %@: %@", item.path, "\(error)") }
        }
        if !fm.fileExists(atPath: url.path) { self.games.removeAll { $0 == url } }   // now, as in archive(_:)
        Self.forgetPlayCopy(name, code: true)
        // A game on a drive has its code, and its unpacked files, under its own name there: this one may be "Name (Drive)".
        if let app = windowsGames[url]?.exe.map({ URL(fileURLWithPath: $0) }), app.pathExtension == "app", let group = ShackHomeGroup() {
            try? fm.removeItem(atPath: "\(group)/Guests/Play.\(app.deletingPathExtension().lastPathComponent)")
        }
        scan()
    }

    // MacShack Play's copy of a Local Games game in the App Group (host/ShackPlayMac.m): its data, cloned at its first
    // start, and its code prepared for Play. A new import drops the data (the next start clones the new one); a delete
    // drops both (once the original is gone, the clone holds all of its space).
    nonisolated static func forgetPlayCopy(_ name: String, code: Bool) {
        guard let group = ShackHomeGroup() else { return }
        for item in ["Games/\(name).app", "Games/\(name).args"] + (code ? ["Guests/Play.\(name)"] : []) {
            try? FileManager.default.removeItem(atPath: "\(group)/\(item)")
        }
    }

    func checkConfig(_ url: URL) {
        guard let log = try? String(contentsOf: logURL(for: url), encoding: .utf8) else { return }
        let rules = AutoConfig.diagnose(log: log, current: AutoConfig.currentArgs(game: url))
        if !rules.isEmpty { configOffer = (url, rules) }
    }

    // Adds the fix and starts the game again.
    func applyConfig() {
        guard let offer = configOffer else { return }
        configOffer = nil
        AutoConfig.apply(offer.rules, game: offer.game)
        launch(offer.game)
    }

    func logURL(for url: URL) -> URL {
        guard url.pathExtension == "app" else { return url.appendingPathComponent("log.txt") }
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        let exe = info?["CFBundleExecutable"] as? String ?? url.deletingPathExtension().lastPathComponent
        return Self.logs.appendingPathComponent("\(exe).log")
    }

    // A development identity is imported and matches this install's profile (ShackSigner checks both).
    static var identityValid: Bool { (try? ShackSigner.signingContext()) != nil }

    // A signing .p12 or a JIT pairing file, from AirDrop / "Open in" (MacShackApp's onOpenURL) or a Files picker
    // (onboarding, Settings > JIT & signing). A copy iOS put in Documents/Inbox is deleted once read: a private key must
    // not stay in the folder Files shows. Contents are never logged.
    func receive(_ url: URL) {
        if url.host == "windows-games" { openPage = .windowsGames; return }   // from MacShack Play's own screen
        guard url.isFileURL else { return }   // MacShack Play's return URL comes here too
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // A coordinated read: a file in iCloud Drive that is not on the device yet is downloaded first (read directly, it
        // came back empty: "That is not a pairing file", 12-11).
        var data = Data(), coordination: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordination) { local in
            data = (try? FileHandle(forReadingFrom: local)).flatMap { file -> Data? in
                defer { try? file.close() }
                return try? file.read(upToCount: 5_242_881)
            } ?? Data()
        }
        let inbox = Self.documents.appendingPathComponent("Inbox").resolvingSymlinksInPath().path + "/"
        if url.resolvingSymlinksInPath().path.hasPrefix(inbox) { try? FileManager.default.removeItem(at: url) }
        if data.isEmpty { jitStatus = "Couldn't read that file. Download it in Files first, or AirDrop it."; signingStatus = jitStatus; return }
        switch url.pathExtension.lowercased() {
        case "p12", "pfx":
            guard (1...1_048_576).contains(data.count) else { signingStatus = "The .p12 must be a nonempty file of at most 1 MB."; return }
            pendingCertificate = data
            askPassword = true
        case "plist", "mobiledevicepairing":
            guard (128...5_242_880).contains(data.count),
                  (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] else {
                jitStatus = "That is not a pairing file."
                return
            }
            importPairingFile(data)
        default:
            jitStatus = "Not a certificate or a pairing file."
        }
    }

    // The prompt's Import: ShackSigner refuses a wrong password or another team's identity with its own words, and
    // keeps the old identity then. A good one is proven at once by signing and loading the test library.
    func importPendingCertificate(password: String) {
        guard let data = pendingCertificate else { return }
        pendingCertificate = nil
        do { try ShackSigner.importCertificate(data: data, password: password) }
        catch { signingStatus = error.localizedDescription; return }
        runSigningProof()
    }

    func runSigningProof() {
        signingBusy = true
        signingStatus = "Signing test library on device..."
        let log = Self.logs.appendingPathComponent("on-device-signing.log")
        DispatchQueue.global().async {
            let result: (report: String, ok: Bool)
            do { result = (try ShackSigner.runProbe(), true) } catch { result = (error.localizedDescription, false) }
            try? result.report.write(to: log, atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                self.signingStatus = result.report
                self.signingBusy = false
                self.certificateReady = result.ok   // onboarding's check follows the latest probe
            }
        }
    }

    // The macOS Steam client is set up on this device (host/SteamSetup.swift).
    static var steamClientReady: Bool {
        FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Guests/SteamClient/Steam/Contents/MacOS/steam_osx")
    }

    // The Steam client as the running guest (the first screen's Big Picture, or --steam-run). The island menu works over
    // Big Picture.
    func launchSteamClient(arguments: [String]) {
        guard !launched else { return }
        launched = true   // LauncherView shows "Starting Steam…" from here until Steam's own screen replaces MacShack's
        hostRoot = ShackDeviceScene()?.windows.first?.rootViewController
        // A moment first, so "Starting Steam…" is on screen before the client's setup holds this thread. By then the
        // desktop's views are gone (LauncherView); hand their freed heap back to the system for Steam and its games.
        connectSteamDrives { [self] in
            _ = malloc_zone_pressure_relief(nil, 0)
            GameOverlay.show()
            GameOverlay.withDisplay { [self] in
                do { try ShackLoader.launchSteamClient(withArguments: arguments) }
                catch let failure {
                    NSLog("[MacShack] the Steam client did not start: %@", failure.localizedDescription)
                    error = HeroicKit.plainWords(failure.localizedDescription)   // "Quit Heroic first" in plain words
                    launched = false
                    GameOverlay.hide()
                }
            }
        }
    }

    func openBigPicture() { launchSteamClient(arguments: ["-gamepadui"]) }

    // A Steam game pinned to the desktop: Steam starts without its UI, or the silent one that runs starts another game.
    // A Steam build that ShackSteamSilent doesn't know opens Big Picture instead, as Steam always did.
    func playSilently(_ steamApp: UInt32, title: String) {
        guard !mustWait(title), !mustStop(), !launched || (silentSteam && !ended) else { return }
        guard WindowsSetup.playInstalled else { error = ShackPlayMissing; return }
        error = nil
        if launched { silentGame = SilentGame(title: title, text: "Preparing the game…"); followSilently(steamApp); return }
        guard ShackLoader.canStartSteamSilently() else {
            openBigPicture()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {   // once the island overlay is up to say it
                NotificationCenter.default.post(name: Notification.Name("ShackGameNotStarted"),
                                                object: "This version of Steam only starts with its own screen. Start \(title) here.")
            }
            return
        }
        silentGame = SilentGame(title: title, text: "Signing in to Steam…")
        silentSteam = true
        launched = true
        hostRoot = ShackDeviceScene()?.windows.first?.rootViewController
        connectSteamDrives { [self] in   // as launchSteamClient
            _ = malloc_zone_pressure_relief(nil, 0)
            do {
                try ShackLoader.launchSilentSteam()
                followSilently(steamApp)
            } catch let failure {
                NSLog("[MacShack] silent Steam did not start: %@", failure.localizedDescription)
                error = HeroicKit.plainWords(failure.localizedDescription)
                silentGame = nil
                if ShackSteamSilentActive() { ended = true; return }   // half in place: Big Picture could not start over it
                silentSteam = false
                launched = false
            }
        }
    }

    @ObservationIgnored private var silentApp: UInt32?
    @ObservationIgnored private var holds = 0   // the latest hold: an older one's release does not count
    func hold() { holds += 1; ShackPlayHold(true) }
    func release(after seconds: Double = 0) {
        let mine = holds
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if holds == mine { ShackPlayHold(false) }
        }
    }

    private func followSilently(_ steamApp: UInt32) {
        hold()   // the launch goes on if the player looks at another app meanwhile
        silentApp = steamApp
        ShackSteamSilentPlay(steamApp) { phase, text in
            MainActor.assumeIsolated { self.silentStep(phase, text) }   // reported on the main queue
        }
    }

    private func silentStep(_ phase: ShackSilentPhase, _ text: String?) {
        guard let game = silentGame else { return }
        switch phase {
        case .starting: silentGame?.text = "Signing in to Steam…"
        case .launching: if let text { silentGame?.text = text }
        case .playing:
            silentPlayed = true
            silentGame = SilentGame(title: game.title, text: "Running in MacShack Play", playing: true)
        case .asks:
            if let silentApp { openForAnswer(silentApp, game.title, why: text ?? "Steam needs its own window.") }
        case .failed:
            if error == nil { error = text }   // MacShack's own reason (ShackGameNotStarted) says more than Steam's
            silentGame = nil
        default: silentGame = nil
        }
        if silentGame == nil {
            release(after: silentPlayed ? 120 : 0)   // Steam uploads the game's saves now
            scan()
        }
    }

    // Quit Steam, on a pinned game's screen: what that launch does from here on must not bring Steam's UI up.
    func stopFollowing() {
        silentApp = nil
        ShackSteamSilentForget()
    }

    // The dock's Steam over an idle silent one: that one quits properly and Big Picture opens in a fresh MacShack.
    func openSteamAfresh() { if !steamMustWait() { openForAnswer(nil, "Steam", why: nil) } }

    // Steam's own UI must take over, and it cannot come up in a Steam that started without it: silent Steam quits, MacShack
    // Play opens MacShack afresh (only another app can), and that one starts Big Picture with the game (resumeForAnswer),
    // where Steam shows what it wants.
    private static let answerKey = "steam.answer"
    private func openForAnswer(_ steamApp: UInt32?, _ title: String, why: String?) {
        guard !handingOver, steamRunning else { return }
        handingOver = true
        let reason = why.map { $0 + "\n" } ?? ""
        silentGame = SilentGame(title: title, text: reason + "Opening Steam…")
        ShackAppKitRequestQuit()
        Task {
            // A Steam stuck at a dialog may not quit: 15 s. After a game it may still upload saves: 2 minutes, or until told.
            for step in 0..<(silentPlayed ? 480 : 60) where !ended {
                if step == 60 {
                    silentGame?.text = reason + "Waiting for Steam to finish. It may still be uploading saves."
                    canOpenNow = true
                }
                if step > 60, !canOpenNow { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            canOpenNow = false
            silentGame?.text = reason + "Opening Steam…"
            while UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(250)) }   // only the app in front may open another
            NSLog("[MacShack] opening Steam for app %u: %@ (Steam %@)", steamApp ?? 0, why ?? "from the dock", ended ? "quit" : "did not quit")
            ShackPlayStart("back", [:]) { status in
                if status == 0 {
                    let defaults = UserDefaults.standard
                    defaults.set(["app": Int(steamApp ?? 0),   // 0: no game
                                   "at": Date().timeIntervalSince1970], forKey: Self.answerKey)
                    defaults.synchronize()
                    ShackQuickExit(0)
                }
                DispatchQueue.main.async {   // MacShack Play is missing or older than MacShack
                    self.handingOver = false
                    self.release()
                    self.silentGame = nil
                    self.error = (why.map { $0 + " " } ?? "") + "Close and reopen MacShack, then open Steam from the dock" + (steamApp == nil ? "." : " and start \(title) there.")
                }
            }
        }
    }

    // MacShack was just opened again for that: Big Picture, with the game (Steam starts it once it is signed in).
    private func resumeForAnswer() -> Bool {
        guard let note = UserDefaults.standard.dictionary(forKey: Self.answerKey) else { return false }
        UserDefaults.standard.removeObject(forKey: Self.answerKey)
        guard let steamApp = note["app"] as? Int, let at = note["at"] as? Double,
              (0..<60).contains(Date().timeIntervalSince1970 - at), SteamSetup.isReady else { return false }
        launchSteamClient(arguments: ["-gamepadui"] + (steamApp == 0 ? [] : ["-applaunch", String(steamApp)]))
        return true
    }

    // devicectl testing hooks.
    func handleLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        scan()
        if !launched, resumeForAnswer() { autoLaunched = true; return }
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        // `--heroic`: Heroic Games Launcher at start, or its setup while its kit is missing.
        if args.contains("--heroic") { openPage = HeroicKit.installedDir != nil ? .heroic : .heroicSetup }
        // MacShack Play (host/ShackPlay.m): `--play-probe [minutes]` (the bridge checks, JIT without a game) or `--play-run
        // <exe> [--play-jit MB] [--play-seconds N] [--play-engine d3dm] [--play-options <tokens>]` (a Windows program);
        // beside --steam-run they wait for Big Picture to be up.
        if args.contains("--play-probe") {
            let minutes = value("--play-probe").flatMap { UInt($0) } ?? 10
            DispatchQueue.global().asyncAfter(deadline: .now() + (args.contains("--steam-run") ? 60 : 0)) { ShackPlayStart("probe", ["minutes": "\(minutes)"], nil) }
        }
        if let exe = value("--play-run") {
            var query = ["exe": exe]
            for (flag, key) in [("--play-jit", "jitMB"), ("--play-seconds", "seconds"),
                                ("--play-engine", "engine"),   // engine d3dm: Windows/engine-d3dm (D3DMetal)
                                ("--play-options", "options")] {   // a game's launch-option tokens, as in Steam (play/PlayOptions.m)
                if let v = value(flag) { query[key] = v }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + (args.contains("--steam-run") ? 60 : 0)) { [query] in ShackPlayStart("run", query, nil) }
        }
        // Beside --steam-run, a Windows program in Play logs on to this Steam through lsteamclient (windows-kit):
        // `--play-steam-wine [seconds]`, with `--play-appid N`,
        // `--play-steam-via steamclient64|lsteamclient` (default: Valve's DLL, as a game loads it), `--play-steam-shim` (started
        // by NotProton's steam.exe, as a Steam game is), `--play-winedebug <WINEDEBUG>`.
        if args.contains("--play-steam-wine") {
            let seconds = value("--play-steam-wine").flatMap { UInt($0) }.map(String.init) ?? "30", appid = value("--play-appid") ?? "480"
            let via = value("--play-steam-via") ?? "steamclient64"   // or "lsteamclient": the DLL straight, no detour
            let query = ["exe": "steamapi-test.exe", "args": "\(appid) \(seconds) \(via)", "steam": "1", "result": "steamapi-test.txt",
                         "shim": args.contains("--play-steam-shim") ? "1" : "", "appid": appid,
                         "winedebug": value("--play-winedebug") ?? ""]
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) { ShackSteamPlaySteamProbe(query) }
        }
        guard !autoLaunched else { return }
        // `--steam-setup [latest]`: Set up Steam without tapping (Documents/Logs/steam-setup.log); Steam does
        // not start.
        if let i = args.firstIndex(of: "--steam-setup") {
            autoLaunched = true
            if i + 1 < args.count, args[i + 1] == "latest" { SteamSetup.lockTested = false; steamSetup.start(.update) }
            else { steamSetup.start(.open) }
            return
        }
        // `--windows-setup`: Set up Windows games without tapping (Documents/Logs/windows-setup.log); a verified copy
        // already in Library/Caches/WindowsSetup is used, as when tapped (an unpublished kit can be tried that way).
        if args.contains("--windows-setup") { autoLaunched = true; windowsSetup.start(); return }
        // The prepared macOS Steam client, started like a game (Documents/Logs/steam_osx.log,
        // Steam's own logs in Library/Application Support/Steam/logs). Arguments after --steam-run go to steam_osx.
        if let i = args.firstIndex(of: "--steam-run") {
            autoLaunched = true
            launchSteamClient(arguments: Array(args[(i + 1)...]))
            return
        }
        // `--steam-silent <app id>`: that Steam game as a pin on the desktop starts it (Documents/Logs/steam_osx.log).
        if let id = value("--steam-silent").flatMap({ UInt32($0) }) { autoLaunched = true; playSilently(id, title: "Steam game \(id)"); return }
        // `--copy-out <path under Steam's steamapps/common>`: that file to Documents/Logs/copied, where devicectl reaches
        // it; Steam's library itself is in the App Group, which it does not (a game's own library, to read on a Mac).
        if let path = value("--copy-out") {
            let fm = FileManager.default, out = Self.documents.appendingPathComponent("Logs/copied")
            let library = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Steam/steamapps/common")
            try? fm.removeItem(at: out)
            try? fm.createDirectory(at: out, withIntermediateDirectories: true)
            // A folder copies without what can't be copied (a Windows prefix keeps its wineserver's socket).
            let copier = FileManager(), skip = SkipUncopyable()
            copier.delegate = skip
            do { try withExtendedLifetime(skip) { try copier.copyItem(at: library.appendingPathComponent(path), to: out.appendingPathComponent((path as NSString).lastPathComponent)) } }
            catch { try? "\(error)".write(to: out.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8) }
        }
        if args.contains("--on-device-sign-probe") { autoLaunched = true; runSigningProof(); return }
        if let i = args.firstIndex(of: "--prepare"), i + 1 < args.count,
           let url = (staged + games).first(where: { $0.deletingPathExtension().lastPathComponent == args[i + 1] }) {
            autoLaunched = true; prepare(url); return
        }
        if let i = args.firstIndex(of: "--launch"), i + 1 < args.count,
           let url = games.first(where: { $0.deletingPathExtension().lastPathComponent == args[i + 1] }) {
            autoLaunched = true; launch(url); return
        }
        // + without Files: `--add <path in Documents>`; its questions are asked on the screen. `--play-local <Name>`: a Windows
        // game of Local Games, as its tile starts it.
        if let path = value("--add") { autoLaunched = true; add(Self.documents.appendingPathComponent(path)); return }
        if let name = value("--play-local"), let group = WindowsSetup.group { autoLaunched = true; launch(group.appendingPathComponent("LocalGames/\(name)")) }
    }
}

/// `--copy-out`: lists each file that would not copy in Documents/Logs/copied-skipped.txt and goes on with the rest.
private final class SkipUncopyable: NSObject, FileManagerDelegate {
    private let log = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/copied-skipped.txt")
    private var skipped = ""
    override init() { super.init(); try? "".write(to: log, atomically: true, encoding: .utf8) }
    func fileManager(_ fileManager: FileManager, shouldProceedAfterError error: Error, copyingItemAt srcURL: URL, to dstURL: URL) -> Bool {
        skipped += "\(srcURL.path): \((error as NSError).localizedDescription)\n"
        try? skipped.write(to: log, atomically: true, encoding: .utf8)
        return true
    }
}
