import SwiftUI
import Synchronization
import UniformTypeIdentifiers

// + in Local Games: Files, what has to be asked before a copy, the copy, and a Windows game's tile. LocalGames.swift knows
// what was picked and where it goes; here is the order: pick, look, ask, copy, then a Mac game is prepared and a Windows game
// has its tile. Nothing is written before the copy, and Cancel ends it anywhere. A game in a folder on an external drive that
// was chosen in Settings is not copied: it is played from there (ExternalDrive.swift).
enum AddQuestion: Equatable {     // the URL: what was picked; the program in it
    case needsFiles(URL, GameChoice.Program, WindowsProgram.Missing)
    case installer(URL, GameChoice.Program)
    case taken(URL, GameChoice.Program, LocalGames.Taken)
    case which(URL, [GameChoice.Program])
    case program(URL, [String])                  // a game that is there already
    case copies(URL, GameChoice.Program, hasFolder: Bool)      // from an external drive, but not one that can be played there

    var title: String {
        switch self {
        case .needsFiles(_, let program, .beside): "“\(program.file)” needs its other files"
        case .needsFiles(_, let program, .inWindows(let file)): "“\(program.file)” needs \(file), a Windows file MacShack doesn't have."
        case .installer(_, let program): "“\(program.file)” looks like an installer"
        case .taken(_, _, let there) where there.savesOnly: "“\(LocalGames.name(of: there.game))” has saves from before"
        case .taken(_, _, let there): "“\(LocalGames.name(of: there.game))” is already in Local Games"
        case .which: "Which one do you want to add?"
        case .program: "Which program is the game?"
        case .copies(let picked, _, _): "“\(picked.lastPathComponent)” will be copied to this device"
        }
    }
    var message: String {
        switch self {
        case .needsFiles(let picked, _, .beside(let file)) where picked.isExe: "It looks for \(file) beside it, and Files only hands over the file you picked. Choose the game's folder (open it, then tap Open) or its .zip."
        case .needsFiles(_, _, .beside(let file)): "It looks for \(file) beside it, and that is not in this folder. Choose the game's whole folder (open it, then tap Open) or its .zip."
        case .needsFiles: "It may not start."
        case .installer: "MacShack can't run installers yet. Install it on a PC and add the installed folder."
        case .taken(_, _, let there) where there.savesOnly: "They were kept when it was deleted. Use them, if this is the same game."
        case .taken: "Replace its files with the new ones? Its saves stay."
        case .which, .program: ""
        case .copies(let picked, _, _) where picked.pathExtension.lowercased() == "zip": "A .zip is unpacked on this device. To play from the drive instead, unpack it there with a computer, into a folder chosen in Settings > External Drive, then add the game's folder."
        case .copies(_, _, true): "It isn't in a folder chosen in Settings > External Drive. To play it from the drive instead, add the folder that holds it there, or move it into one that is there."
        case .copies: "To play it from the drive instead, first add the folder that holds your games in Settings > External Drive."
        }
    }
}

// One add on its way: a class, so that the copy, on its own thread, sees Cancel.
final class Adding: Sendable {
    let stopped = Atomic(false)
    @MainActor var copying = false
}

extension AppModel {
    func pickGame() {
        guard !busy else { return }
        tapped = nil
        picking = true
    }

    // What Files gave back, or an answer to a question about it. chosen: one of several, looked at as if it were alone;
    // program: goes in as it is; copies: the player knows that it is copied.
    func add(_ picked: URL, chosen: GameChoice.Program? = nil, program: GameChoice.Program? = nil, clash: LocalGames.Clash = .ask, copies: Bool = false) {
        guard !busy else { return }
        guard let group = WindowsSetup.group else { error = "MacShack has no App Group container: reinstall MacShack and MacShack Play."; return }
        let mine = Adding(), tapped = tapped, drives = driveRoots, engine = ShackWindowsGamesSetUp() ? group.appendingPathComponent("Windows/engine") : nil
        adding = mine
        preparing = true
        error = nil
        preparationStatus = "Looking at “\(picked.lastPathComponent)”…"
        Task {
            let at = copies || clash != .ask ? .here : await offMain { Self.whereabouts(picked, drives) }
            guard adding === mine else { return }
            @MainActor func go(_ program: GameChoice.Program) async {
                switch at {
                case .here: await copy(picked, program, clash, group, mine)
                case .inFolder(let library, let path): play(path.isEmpty ? program.path : path + "/" + program.path, library)
                case .elsewhere(let hasFolder):
                    await ask(.copies(picked, program, hasFolder: hasFolder), mine)
                    if adding === mine { idle() }
                }
            }
            @MainActor func play(_ path: String, _ library: String) {
                idle()
                addFromDrive(path, in: library, keep: true) { _ in self.scanWindows() }
            }
            // One program there is looked at with what lies around it, as for a pin
            if case .inFolder(let library, let path) = at, picked.isExe || picked.pathExtension.lowercased() == "app" { return play(path, library) }
            if let program { return await go(program) }
            let found = await offMain { LocalGames.look(at: picked, engine: engine, tapped: tapped, chosen: chosen) }
            guard adding === mine else { return }   // cancelled meanwhile
            if case .inFolder = at {
                switch found {
                case .needsFiles(let program, _), .installer(let program): return await go(program)      // what a pin's says
                default: break
                }
            }
            switch found {
            case .games(let all) where all.count == 1: return await go(all[0])
            case .games(let all): await ask(.which(picked, all), mine)
            case .needsFiles(let program, let missing): await ask(.needsFiles(picked, program, missing), mine)
            case .installer(let program): await ask(.installer(picked, program), mine)
            case .nothing(let why): error = why
            }
            if adding === mine { idle() }
        }
    }

    // here: on this device (or the player has said to copy); inFolder: its path in one of the folders on external
    // drives; elsewhere: on a drive, not in one of those or a .zip there. A file of this device's waits for no drive that is gone.
    private enum Whereabouts { case here, inFolder(library: String, String), elsewhere(hasFolder: Bool) }
    private nonisolated static func whereabouts(_ picked: URL, _ drives: [FileRoots.Drive]) -> Whereabouts {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let external = isExternal(picked)
        var roots = FileRoots(container: URL(fileURLWithPath: NSHomeDirectory()), group: nil)
        // The one it seems to be in is asked first: another may be slow
        let near = drives.filter { external || !$0.away }, likely = { (one: FileRoots.Drive) in
            roots.drives = [one]
            return roots.onDrive(picked) != nil
        }
        for var one in near.filter(likely) + near.filter({ !likely($0) }) {
            guard let folder = openDrive(one.library) else { continue }
            one.url = folder.resolvingSymlinksInPath()
            roots.drives = [one]
            guard let (_, path) = roots.onDrive(picked.resolvingSymlinksInPath()) else { continue }
            return picked.pathExtension.lowercased() == "zip" ? .elsewhere(hasFolder: true) : .inFolder(library: one.library, path)
        }
        return external ? .elsewhere(hasFolder: !drives.isEmpty) : .here
    }

    // Goes on behind another app, as a launch of silent Steam does.
    private func copy(_ picked: URL, _ program: GameChoice.Program, _ clash: LocalGames.Clash, _ group: URL, _ mine: Adding) async {
        let staging = Self.documents.appendingPathComponent("Staging")
        mine.copying = true
        ShackKeepScreenOn(true, "Add")
        hold()
        let result = await Self.onDisk { Result {
            var said = 0.0
            return try LocalGames.add(picked, program: program, clash: clash, group: group, staging: staging) { step, done, total in
                let now = CFAbsoluteTimeGetCurrent()
                if now - said > 0.1 {
                    said = now
                    let bytes = [done, total].map { $0.formatted(.byteCount(style: .file, spellsOutZero: false)) }
                    DispatchQueue.main.async { if mine.running { self.preparationStatus = "\(step) \(bytes[0]) of \(bytes[1])" } }
                }
                return mine.running
            }
        } }
        release(after: steamRunning ? 120 : 0)   // silent Steam may still be sending a game's saves
        ShackKeepScreenOn(false, "Add")
        if case .failure(let taken as LocalGames.Taken) = result { await ask(.taken(picked, program, taken), mine) }
        idle()
        scan()
        switch result {
        case .success(let game):
            if clash == .keepBoth { Self.forgetSettings(of: game) }     // an earlier "Racer 2" may have left some
            if game.pathExtension == "app", mine.running { prepare(game) }
        case .failure(is LocalGames.Taken): break
        case .failure(let why): if mine.running { error = why.localizedDescription }
        }
    }

    func idle() {
        adding = nil
        preparing = false
        preparationStatus = ""
    }

    // An alert asked for while Files, a sheet or another alert is still closing never shows, and one asked for in the moment
    // SwiftUI takes the last alert down neither (iOS 27.2): a tenth of a second, then until nothing is in the way.
    private func ask(_ next: AddQuestion, _ mine: Adding? = nil) async {
        question = nil
        repeat { try? await Task.sleep(for: .milliseconds(100)) } while UIApplication.shared.connectedScenes.contains { scene in
            (scene as? UIWindowScene)?.windows.contains { $0.rootViewController?.presentedViewController != nil } ?? false
        }
        guard mine?.running != false else { return }
        if !steamOnScreen { question = next }       // Steam came over MacShack meanwhile
        else if mine != nil { error = "The game was not added: MacShack had a question about it while Steam was open. Add it again." }
    }

    // A look writes nothing, so its answer is dropped at once; a copy first removes what it wrote.
    func cancelAdd() {
        guard let adding else { return }
        adding.stopped.store(true, ordering: .relaxed)
        if adding.copying { preparationStatus = "Stopping…" } else { idle() }
    }

    // One button each; Cancel is the alert's own.
    func answers(to question: AddQuestion) -> [(title: String, action: () -> Void)] {
        func anyway(_ picked: URL, _ program: GameChoice.Program) -> (String, () -> Void) { ("Add Anyway", { self.add(picked, program: program) }) }
        switch question {
        case .needsFiles(let picked, let program, .beside):
            return [("Choose Folder or .zip", {
                self.tapped = program.file
                self.picking = true
            }), anyway(picked, program)]
        case .needsFiles(let picked, let program, .inWindows), .installer(let picked, let program): return [anyway(picked, program)]
        case .taken(let picked, let program, let there):
            return [(there.savesOnly ? "Use Them" : "Replace Files", {
                if self.runs(there.game) { self.say("“\(self.displayName(there.game))” is still running in MacShack Play. Stop it first.") { self.runs(there.game) } }
                else { self.add(picked, program: program, clash: .replace) }
            }), (there.savesOnly ? "Start Fresh" : "Keep Both", { self.add(picked, program: program, clash: .keepBoth) })]
        case .copies(let picked, let program, _): return [("Copy to This Device", { self.add(picked, program: program, copies: true) })]
        case .which(let picked, let programs):
            return zip(Self.labels(programs.map(\.path)), programs).map { label, program in (label, { self.add(picked, chosen: program) }) }
        case .program(let game, let exes):
            return zip(Self.labels(exes), exes).map { label, exe in (label, { self.choose(exe, for: game) }) }
        }
    }
    // The file's name; its whole path where two have the same.
    private static func labels(_ paths: [String]) -> [String] {
        let names = paths.map { ($0 as NSString).lastPathComponent }, count = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        return zip(names, paths).map { count[$0]! > 1 ? $1 : $0 }
    }

    // Everything that lists or changes Windows games on disk, one after the other.
    private static let disk = DispatchQueue(label: "macshack.local-games", qos: .userInitiated)
    static func onDisk<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in disk.async { done.resume(returning: work()) } }
    }

    // Choose Program…: every .exe the game came with. A pin may lead to a folder that only has a deleted game's saves.
    func askProgram(_ game: URL) {
        Task {
            let (record, found) = await Self.onDisk { (LocalGames.windows(at: game), Result { LocalGames.programs(of: game, drive: try Self.drive(for: game)) }) }
            guard case .success(let exes) = found else {
                if case .failure(let why) = found { error = why.localizedDescription }
                return
            }
            if record == nil { error = "“\(displayName(game))” isn't there any more. Add it again, or remove it from the desktop." }
            else if exes.isEmpty { error = "There is no Windows program (.exe) or Mac app (.app) in “\(displayName(game))”." }
            else { await ask(.program(game, exes)) }
        }
    }
    func choose(_ exe: String, for game: URL) { change { try LocalGames.choose(exe, at: game, drive: try Self.drive(for: game)) } }

    // A Windows game, by the tile's two buttons; Mac games have delete(_:). Its tile goes at once, the files after it.
    func delete(_ url: URL, saves: Bool) {
        guard !busy, !runs(url) else { return }
        windowsGames[url] = nil
        games.removeAll { $0 == url }
        change {
            try LocalGames.delete(url, saves: saves)
            if saves { Self.forgetSettings(of: url) }
        }
    }
    // They are kept under the game's name, so the next game of that name would start with them.
    private nonisolated static func forgetSettings(of game: URL) {
        for key in ["winEngine", "winScreen", "winFPS"] { UserDefaults.standard.removeObject(forKey: "\(key).\(LocalGames.name(of: game))") }
    }
    private func change(_ work: @escaping @Sendable () throws -> Void) {
        Task {
            if case .failure(let why) = await Self.onDisk({ Result(catching: work) }) { error = why.localizedDescription }
            scan()
        }
    }

    // By name: a pin's URL is not always spelled as the list's.
    func runs(_ game: URL) -> Bool { playing?.lastPathComponent == game.lastPathComponent }

    // One game at a time in MacShack Play: the tile of the one that is out leads back to it, for any other MacShack says how
    // to end that one.
    func mustStop(before game: URL? = nil) -> Bool {
        guard let playing else {
            guard ShackPlayBusy() else { return false }
            say("A game is still running in MacShack Play. Quit it first.") { ShackPlayBusy() }     // a Mac game
            return true
        }
        if let game, runs(game) { ShackPlayShow() } else {
            say("“\(displayName(playing))” is still running in MacShack Play. To end it, hold its tile in Local Games and tap Stop.") { self.playing != nil }
        }
        return true
    }
    // Steam in the dock, over an idle silent one: MacShack starts afresh, and MacShack Play has to open it again. What MacShack
    // is doing would be cut off, and with a game out there Steam would only end.
    func steamMustWait() -> Bool {
        if adding != nil { say("A game is being added. Open Steam when it is done.") { self.adding != nil } }
        else if mustStop() {}
        else if preparing { say("A game is being prepared. Open Steam when it is done.") { self.preparing } }
        else if windowsSetup.running { say("Windows games are being set up. Open Steam when that is done.") { self.windowsSetup.running } }
        else { return false }
        return true
    }
    // A reason that goes by itself, once it is none any more.
    func say(_ why: String, while still: @escaping @MainActor () -> Bool) {
        error = why
        Task {
            while still() { try? await Task.sleep(for: .milliseconds(250)) }
            if error == why { error = nil }
        }
    }

    // A Windows game's tile or pin (launch(_:) has asked for MacShack Play): it runs there without Steam, as Heroic's do.
    func launchWindows(_ url: URL) {
        let name = displayName(url), logs = Self.logs, paired = pairingReady
        error = nil
        guard ShackWindowsGamesSetUp(), let group = WindowsSetup.group else {
            error = "Windows games are not set up yet. Set them up in Settings > Windows Games, then start “\(name)” again."
            return
        }
        guard !WindowsSetup.outdated else {
            error = "Windows games need an update for this version of MacShack. Update them in Settings > Windows Games, then start “\(name)” again."
            return
        }
        func chosen(_ setting: String) -> String { UserDefaults.standard.string(forKey: "\(setting).\(name)") ?? "" }
        let engine = chosen("winEngine"), screen = chosen("winScreen"), fps = chosen("winFPS")
        preparing = true
        preparationStatus = "Starting \(name) in MacShack Play…"
        Task {
            let found = await Self.onDisk { Result { LocalGames.query(at: url, drive: try Self.drive(for: url), engine: engine, screen: screen, fps: fps) } }
            idle()
            guard case .success(let query) = found else {
                if case .failure(let why) = found { error = why.localizedDescription }
                return
            }
            guard let query else { return askProgram(url) }
            let before = playing
            playing = url
            // Answered on the bridge's queue: the next start, which takes this run's report away, waits there.
            ShackPlayStart("run", query) { status in
                let why = Self.ending(status, of: url, group: group, logs: logs, paired: paired)
                DispatchQueue.main.async {
                    if status == EAGAIN { self.playing = before } else if self.runs(url) { self.playing = nil }
                    if let why { self.error = why }
                }
            }
        }
    }

    // Play's report of the run, or MacShack's own when Play wrote none, becomes the game's log. What is said then, nil: nothing.
    private nonisolated static func ending(_ status: Int32, of game: URL, group: URL, logs: URL, paired: Bool) -> String? {
        if status == EAGAIN { return nil }      // another game is out: the report is that one's, and MacShack has said so
        let play = try? String(contentsOf: group.appendingPathComponent("play-run-play.txt"), encoding: .utf8)
        let report = play ?? (try? String(contentsOf: logs.appendingPathComponent("play-run.txt"), encoding: .utf8)) ?? ""
        try? report.write(to: game.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        let name = "“\(LocalGames.name(of: game))”"
        switch status {
        case 126:   // with a pairing file MacShack starts JIT, else the player does
            return "\(name) did not start, because JIT didn't. " + (paired ? "Keep the device unlocked and LocalDevVPN connected, then start it again."
                                                                          : "Start it again, then enable JIT for MacShack Play in StikDebug.")
        case ENOMEM: return "\(name) can't run on this device. It wants more address space in one piece than iOS gives an app here, as games made "
            + "with Unreal Engine 5.8 or later do."
        case ENODEV: return playCannotOpenDrive
        case EBUSY: return "\(name) did not start: MacShack Play is still open from the last game. Close it in the app switcher and try again."
        // Or the game runs: MacShack was ended meanwhile and doesn't know of it, and Play doesn't listen to a second start.
        case ETIMEDOUT: return "MacShack Play did not answer. If a game is still running there, quit it first. If not, close MacShack Play in the app "
            + "switcher and start \(name) again; if it won't open, install it again."
        case 0:
            // Nearly every end, so Play's own lines tell; the engine's log under them can hold any words. The first is the
            // player's Stop, and with D3DMetal frames are not counted.
            let own = report.components(separatedBy: "--- madeira-log.txt (tail)")[0]
            let isFine = ["asked the program to stop", "engine: first frame", "engine: frames not counted", "images of plain windows"].contains(where: own.contains)
            guard own.contains("engine: "), !isFine else { return nil }
            if own.contains("fills the whole screen without 3D") {
                return "\(name) stayed black: a game without 3D can't fill the whole screen. Try a larger Resolution in its menu, or set the game to run in a window."
            }
            // A program made for a console writes into one, and the engine gives it no window. But many games with a window of
            // their own are built so, too, and nothing tells them apart.
            let record = LocalGames.windows(at: game)
            let program = LocalGames.program(of: game, drive: try? drive(for: game)).flatMap { try? WindowsProgram(Data(contentsOf: URL(fileURLWithPath: $0), options: .mappedIfSafe)) }
            return "\(name) ended without showing anything. View Log in its menu says more."
                + (!own.contains("NO frame") ? "" : (record?.alone == true ? " It may need its other files: add the game's whole folder." : "")
                   + (program?.subsystem == 3 ? " If it is a text game, MacShack has no window for it." : ""))
        default: return nil     // ENOENT: said, too. -1: closed in the app switcher, or ended by iOS; nothing for a Mac game either
        }
    }

    // scan()'s other half. Until the folders are read the games known so far stay, so that no tile blinks.
    func scanWindows() {
        show(windowsGames)
        guard let group = WindowsSetup.group else { return }
        Task {
            show(await Self.onDisk { LocalGames.list(group) })
            Self.cleaned
        }
    }
    // MARK: the external drives (ShackDrive.h; its setup is in ExternalDrive.swift)

    func isOnDrive(_ game: URL) -> Bool { windowsGames[game]?.drive != nil }
    // Local Games lists what is on this device, and of a folder on an external drive what is pinned or was added with +, or
    // all while its switch is on.
    func isListed(_ game: URL, _ record: WindowsGame) -> Bool {
        guard let its = record.drive else { return true }
        return its.kept == true || driveScans.contains(its.library) || pinned.contains(game.path)
    }
    nonisolated static let playCannotOpenDrive = "MacShack Play can't open the external drive. Check that it is plugged in, then start the game again. "
        + "If it still can't, choose the folder again in Settings > External Drive."
    // The folder on it, open, for a game that is there; nil: the game is on this device. Blocks.
    nonisolated static func drive(for game: URL) throws -> URL? {
        guard let its = LocalGames.windows(at: game)?.drive else { return nil }
        let name = "“\(LocalGames.name(of: game))”", settings = "Settings > External Drive"
        guard let group = WindowsSetup.group, let folder = ShackDrive.folders(inGroup: group).first(where: { $0.library == its.library }) else {
            throw LocalGames.Failure("\(name) is in a folder that isn't in \(settings) any more. Add its folder there, then start it again.")
        }
        guard folder.state == .ready else {
            throw LocalGames.Failure("The setup of the folder “\(folder.name)” is not finished. Tap Finish Setup in \(settings), then start \(name) again.")
        }
        do { return try ShackDrive.openLibrary(its.library, inGroup: group, play: false) } catch {
            throw LocalGames.Failure("\(name) is on the external drive, which MacShack can't open. Plug it in, then start the game again. "
                + "If it is plugged in, choose its folder again in \(settings).")
        }
    }
    // For ShackPlayMacRun: a Mac game's .app there, and which one it is wherever the drive appears; (nil, nil): on this device.
    nonisolated static func onDrive(_ game: URL) throws -> (app: String?, place: String?) {
        guard let drive = try drive(for: game), let record = LocalGames.windows(at: game), let its = record.drive else { return (nil, nil) }
        guard let app = LocalGames.program(of: game, drive: drive) else {
            throw LocalGames.Failure("“\(LocalGames.name(of: game))” isn't in the drive's folder any more. Put it back, or remove it from Local Games.")
        }
        return (app, "\(its.library)/\(its.item)/\(record.exe ?? "")")
    }

    // Once per start, what an add that was cut off left behind goes; after the first list, as it can be many gigabytes.
    private static let cleaned: Void = { if let group = WindowsSetup.group { disk.async { LocalGames.cleanUp(group) } } }()
    private func show(_ found: [URL: WindowsGame]) {
        // Mac games on the external drive are among them; the others' badges are scan()'s.
        let before = Set(windowsGames.keys), drive = found.filter { $0.value.drive != nil && $0.key.pathExtension == "app" }
        windowsGames = found
        jitGames = jitGames.subtracting(before).union(drive.filter { $0.value.drive!.jit }.keys)
        intelGames = intelGames.subtracting(before).union(drive.filter { $0.value.drive!.intel }.keys)
        games = (games.filter { $0.pathExtension == "app" && !before.contains($0) && found[$0] == nil } + found.filter(isListed).keys)
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
private extension Adding { var running: Bool { !stopped.load(ordering: .relaxed) } }
private extension URL { var isExe: Bool { pathExtension.lowercased() == "exe" } }   // else its folder
private extension GameChoice.Program { var file: String { (path as NSString).lastPathComponent } }

// MARK: the screens

struct AddGameButton: View {
    @Environment(AppModel.self) private var app
    var body: some View { Button("Add Game", systemImage: "plus") { app.pickGame() }.disabled(app.busy) }
}

// Files, and the one alert for every question. On the app's first view, not on Local Games: a look goes on when that page or
// window is closed, and what it asks must show.
struct AddGameFlow: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        @Bindable var app = app
        content
            .fileImporter(isPresented: $app.picking, allowedContentTypes: [.exe, .zip, .applicationBundle, .folder]) { picked in
                switch picked {
                case .success(let url): app.add(url)
                case .failure(let why): app.error = why.localizedDescription
                }
            }
            .alert(app.question?.title ?? "", isPresented: Binding { app.question != nil } set: { if !$0 { app.question = nil } },
                   presenting: app.question) { question in
                ForEach(app.answers(to: question), id: \.title) { Button($0.title, action: $0.action) }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.message) }
    }
}

// Tap to play; hold for Stop, its settings, its program, its log and Delete. No Archive, as a Mac game has: its folder holds its saves.
struct WindowsTile: View {
    @Environment(AppModel.self) private var app
    let url: URL
    var focused = false
    @State private var showLog = false
    @State private var confirmDelete = false

    var body: some View {
        let name = app.displayName(url), record = app.windowsGames[url], onDrive = app.isOnDrive(url)
        let version = "\(url.path) \(record?.exe ?? "") \(record?.added.timeIntervalSince1970 ?? 0)"   // another icon with other files or another program
        Button { app.launch(url) } label: {
            VStack(spacing: 6) {
                ArtTile(title: name, focused: focused) { await Self.icon(url, version) }
                    .id(version)
                    .overlay(alignment: .topTrailing) { TypeBadge(url: url) }
                    .overlay(alignment: .topLeading) { if app.isAway(url) { DriveAwayBadge().padding(6) } }
                Text(name).font(.caption).lineLimit(2).multilineTextAlignment(.center).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(app.isAway(url) ? "\(name), external drive not plugged in" : name)
        .disabled(app.busy)
        .contextMenu {
            // As Steam's and Heroic's Stop: Play has no menu with Quit for a Windows game, and one that waits for a program
            // it left running never ends by itself.
            if app.runs(url) { Button("Stop", systemImage: "stop.circle", role: .destructive) { ShackPlayRequestQuit() } }
            WindowsChoices(name: name)
            Group {
                Button("Choose Program…", systemImage: "list.bullet") { app.askProgram(url) }.disabled(app.busy || app.runs(url))
                Button("View Log", systemImage: "doc.text") { showLog = true }
                Button(onDrive ? "Remove…" : "Delete…", systemImage: "trash", role: .destructive) { confirmDelete = true }.disabled(app.busy || app.runs(url))
            }
        }
        .alert(onDrive ? "Remove “\(name)”?" : "Delete “\(name)”?", isPresented: $confirmDelete) {
            Button(onDrive ? "Remove, Keep Saves" : "Delete, Keep Saves", role: .destructive) { app.delete(url, saves: false) }
            Button(onDrive ? "Remove With Saves" : "Delete With Saves", role: .destructive) { app.delete(url, saves: true) }
            Button("Cancel", role: .cancel) {}
        } message: { if onDrive { Text("The game stays on the external drive, with anything it saved beside itself. The saves asked about are the ones on this device.") } }
        .sheet(isPresented: $showLog) { NavigationStack { LogView(file: app.logURL(for: url)) } }
    }

    // Read and decoded once, off the main thread, as Artwork does it for Mac games.
    private static let icons = NSCache<NSString, UIImage>()
    private static func icon(_ game: URL, _ version: String) async -> UIImage? {
        if let hit = icons.object(forKey: version as NSString) { return hit }
        guard let image = await offMain({ UIImage(contentsOfFile: game.appendingPathComponent("icon.png").path)?.preparingForDisplay() }) else { return nil }
        icons.setObject(image, forKey: version as NSString)
        return image
    }
}

// What a Windows game can be set to, with the choices and words of its Compatibility page in Steam (steam-compat-panel.js);
// "" is the default there too.
struct WindowsSetting {
    typealias Choice = (value: String, label: String)
    let title: String, key: String, choices: [Choice]

    static func all(points: CGSize, scale: CGFloat, hz: Int, d3dMetal: Bool) -> [WindowsSetting] {
        struct Facts: Decodable { struct Size: Decodable { let data, label: String }; let sizes: [Size] }
        let screen = try? JSONDecoder().decode(Facts.self, from: Data(ShackSteamWebFacts(points, scale, hz).utf8))
        func sizes(_ note: String, _ all: [String]) -> [Choice] { all.map { ($0, "\($0.replacingOccurrences(of: "x", with: " x ")) (\(note))") } }
        return [
            .init(title: "Engine", key: "winEngine", choices: [("", "MacShack Play")] + (d3dMetal ? [("d3dm", "MacShack Play (D3DMetal)")] : [])),
            .init(title: "Resolution", key: "winScreen", choices: [("", "Automatic (this screen's shape)")] + (screen?.sizes ?? []).map { ($0.data, $0.label) }
                + sizes("16:9", ["960x540", "1280x720", "1600x900", "1920x1080"]) + sizes("4:3", ["640x480", "800x600", "1024x768", "1280x960"])),
            .init(title: "Frame Cap", key: "winFPS", choices: [("30", "30")] + (hz >= 120 ? [("40", "40")] : []) + [("", "60")]
                + (hz > 60 ? [("max", "\(hz)")] : []) + [("uncapped", "Uncapped")]),
        ]
    }
    @MainActor static var here: [WindowsSetting] {
        guard let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen else { return [] }
        let d3dMetal = WindowsSetup.group.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Windows/engine-d3dm/MadeiraEngine.dylib").path) }
        return all(points: screen.bounds.size, scale: screen.scale, hz: screen.maximumFramesPerSecond, d3dMetal: d3dMetal == true)
    }
}

// A view of its own, so that the screen and the engines are looked up when the menu opens, not for every tile.
struct WindowsChoices: View {
    let name: String
    var body: some View { ForEach(WindowsSetting.here, id: \.key) { WindowsPicker($0, name) } }
}
struct WindowsPicker: View {
    private let setting: WindowsSetting
    @AppStorage private var value: String
    init(_ setting: WindowsSetting, _ name: String) {
        self.setting = setting
        _value = AppStorage(wrappedValue: "", "\(setting.key).\(name)")
    }
    var body: some View {
        Picker(setting.title, selection: $value) { ForEach(setting.choices, id: \.value) { Text($0.label).tag($0.value) } }.pickerStyle(.menu)
    }
}

// The same three for a controller (Y in Local Games), as well as touch, and Stop.
struct WindowsOptions: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    let name: String
    @State private var row = 0
    private var runs: Bool { app.playing.map(app.displayName) == name }

    var body: some View {
        let settings = WindowsSetting.here
        NavigationStack {
            Form {
                Section {
                    ForEach(Array(settings.enumerated()), id: \.element.key) { i, setting in
                        WindowsPicker(setting, name).listRowBackground(Color(i == row ? .systemGray4 : .secondarySystemGroupedBackground))
                    }
                } footer: { Text("▲ ▼ choose · ◀ ▶ change\(runs ? " · X stop" : "") · B close") }
                if runs { Button("Stop (X)", role: .destructive) { ShackPlayRequestQuit() }.listRowBackground(Color(.secondarySystemGroupedBackground)) }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
        .padHandler { press in
            switch press {
            case .up: row = max(row - 1, 0)
            case .down: row = min(row + 1, settings.count - 1)
            case .left: step(settings[row], -1)
            case .right: step(settings[row], 1)
            case .x: if runs { ShackPlayRequestQuit() }
            case .b: dismiss()
            default: break
            }
            return true   // modal: nothing reaches Local Games underneath
        }
    }
    private func step(_ setting: WindowsSetting, _ by: Int) {
        let key = "\(setting.key).\(name)", now = UserDefaults.standard.string(forKey: key) ?? ""
        let next = (setting.choices.firstIndex { $0.value == now } ?? 0) + by
        if setting.choices.indices.contains(next) { UserDefaults.standard.set(setting.choices[next].value, forKey: key) }
    }
}
