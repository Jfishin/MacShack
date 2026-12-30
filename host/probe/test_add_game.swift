// + in Local Games and a Windows game's tile (host/AddGame.swift, HomeView.swift) without the rest of MacShack, which has no
// simulator build: the real LocalGames.swift underneath, a stand-in for AppModel on top.
// S=$(xcrun --sdk iphonesimulator --show-sdk-path); A=/tmp/AddGame.app; mkdir -p $A; T="-target arm64-apple-ios26.0-simulator"
// for f in ShackArchive ShackSteamWeb ShackDrive; do clang -c -fobjc-arc $=T -isysroot $S host/$f.m -o /tmp/$f.o; done
// swiftc -parse-as-library $=T -sdk $S -import-objc-header host/MacShack-Bridging-Header.h host/{AddGame,HomeView,LocalGames,PlayPanel}.swift \
//   host/{GameChoice,WindowsProgram,StagedFolder,AutoConfig,Artwork,Theme,Launcher,PadNav,FilesModel,FilesWindow,VDFParser}.swift \
//   host/Desktop{Model,Screen,Dock,Window,SettingsLayout,Picture,Pins,Icons}.swift host/probe/test_add_game.swift \
//   /tmp/Shack{Archive,SteamWeb,Drive}.o -larchive -o $A/AddGame
// The order of the questions and their words, on little games made here (any simulator, none is booted; expect `add game ok`):
//   xcrun simctl spawn --standalone 'iPhone 17 Pro' $A/AddGame --check $PWD/host/steam-compat-panel.js
// The screens, in a booted simulator: a Mac game and three Windows ones, and + works on what Files has. A tap on a Windows game
// (or -running YES, for Dash) is as if it were out in MacShack Play, until Stop.
//   cp host/steam-compat-panel.js $A/ && cp host/probe/test_add_game.plist $A/Info.plist && codesign -fs - $A && xcrun simctl install booted $A
//   xcrun simctl launch booted com.example.add-game-preview [-desktop YES] [-running YES]
//     [-show empty|adding|needs|windows|installer|taken|saves|which|program|options|failed]
import SwiftUI

@main enum AddGameCheck {
    static let checks = CommandLine.arguments.contains("--check")
    static let base = FileManager.default.temporaryDirectory.appendingPathComponent(checks ? "add-game-\(UUID().uuidString)" : "", isDirectory: true)

    static func main() {
        guard checks else { return AddGamePreview.main() }
        Task { @MainActor in
            await check()
            try? FileManager.default.removeItem(at: base)
            print("add game ok")
            exit(0)
        }
        RunLoop.main.run()
    }

    @MainActor static let app = AppModel()
    static func game(_ name: String) -> URL { WindowsSetup.group!.appendingPathComponent("LocalGames/\(name)", isDirectory: true) }

    static func fail(_ what: String, _ line: Int) -> Never { print("FAIL, line \(line): \(what)"); try? FileManager.default.removeItem(at: base); exit(1) }
    static func expect(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) { if !ok { fail(what(), line) } }
    @MainActor static func until(_ what: String, line: Int = #line, _ ok: () -> Bool) async {
        for _ in 0..<1000 where !ok() { try? await Task.sleep(for: .milliseconds(10)) }
        expect(ok(), "\(what): never. question \(String(describing: app.question)), error \(app.error ?? "none"), \(app.preparationStatus)", line: line)
    }
    /// +, and what Files gives back.
    @MainActor static func pick(_ path: String, line: Int = #line) {
        app.pickGame()
        expect(app.picking, "Files opens", line: line)
        app.picking = false
        app.add(base.appendingPathComponent(path))
    }
    /// The next question has these words and buttons; then one is tapped (none: Cancel). SwiftUI takes the alert down after its button's action.
    @MainActor static func asked(_ title: String, _ message: String, _ buttons: [String], tap: Int? = nil, line: Int = #line) async {
        await until(title, line: line) { app.question != nil }
        guard let question = app.question else { return }
        expect(!app.busy && app.adding == nil && app.held == 0, "nothing goes on behind a question", line: line)
        expect(question.title == title && question.message == message, "\(question.title) / \(question.message)", line: line)
        let answers = app.answers(to: question)
        expect(answers.map(\.title) == buttons, "\(answers.map(\.title))", line: line)
        if let tap { answers[tap].action() }
        app.question = nil
    }
    @MainActor static func done(line: Int = #line) async {
        await until("done", line: line) { !app.busy }
        expect(app.adding == nil && app.preparationStatus == "" && app.held == 0 && screenOn.isEmpty && !app.picking, "all is over: \(app.preparationStatus)", line: line)
        try? await Task.sleep(for: .milliseconds(150))     // the list is read off the main thread
    }
    /// Nothing was added, nothing is asked, nothing is left.
    @MainActor static func nothing(_ name: String, _ error: String? = nil, line: Int = #line) async {
        await done(line: line)
        expect(app.question == nil && app.error == error, "\(String(describing: app.question)), \(app.error ?? "no error")", line: line)
        expect(!app.games.contains { app.displayName($0) == name } && !FileManager.default.fileExists(atPath: game(name).path), "no \(name)", line: line)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: game(".incoming").path)) ?? []
        expect(left.isEmpty, "left behind: \(left)", line: line)
    }

    @MainActor static func check() async {
        for dll in ["KERNEL32.dll", "d3d11.dll"] { write("Group/Windows/engine/arm64ec-windows/\(dll)") }
        write("Documents/Games/Lantern.app/Contents/Info.plist"); write("Documents/Games/Zebra.app/Contents/Info.plist")
        write("Group/LocalGames/.incoming/1/half a game.pak")      // MacShack was ended in the middle of an add
        app.scan()
        await adding()
        await asking()
        await stopping()
        await playing()
        await gone()
        await driving()
        settings()
        await controller()
        await statusBar()
    }

    // MARK: +

    @MainActor static func adding() async {
        // One .exe that has all it needs: no question. A second + while it is added does nothing
        write("in/Dash.exe", exe(["KERNEL32.dll"])); write("in/Mr. Shifty é/Mr. Shifty é.exe", exe())
        pick("in/Dash.exe")
        expect(app.busy && app.adding != nil && app.preparationStatus == "Looking at “Dash.exe”…", app.preparationStatus)
        app.add(base.appendingPathComponent("in/Mr. Shifty é")); app.pickGame()
        expect(!app.picking, "one at a time")
        expect(app.steamMustWait() && app.error == "A game is being added. Open Steam when it is done.", app.error ?? "nothing said")
        await done()
        await until("that goes with it") { app.error == nil }
        expect(app.windowsGames[game("Dash")]?.alone == true && app.error == nil && app.question == nil, "Dash: \(app.windowsGames), \(app.error ?? "")")
        pick("in/Mr. Shifty é")
        await done()
        expect(app.games.map(app.displayName) == ["Dash", "Lantern", "Mr. Shifty é", "Zebra"], "in one list: \(app.games.map(app.displayName))")
        // A Mac game goes straight on to Prepare; the ones that are there stay as they are
        write("in/Racer.app/Contents/Info.plist"); write("in/Racer.app/Contents/MacOS/Racer")
        pick("in/Racer.app")
        await done()
        expect(app.prepared.map(\.path) == [AppModel.documents.appendingPathComponent("Staging/Racer.app").path], "\(app.prepared)")
        // No game in there
        write("in/Photos/1.jpg")
        pick("in/Photos")
        await nothing("Photos", "There is no Windows program (.exe) or Mac app (.app) in “Photos”.")
    }

    @MainActor static func asking() async {
        let lone = "It looks for SDL2.dll beside it, and Files only hands over the file you picked. Choose the game's folder (open it, then tap Open) or its .zip."
        let ways = ["Choose Folder or .zip", "Add Anyway"]
        // The .exe that was tapped is the game in the folder picked next, also after a folder that does not have it all
        write("in/Part/Old School.exe", exe(["SDL2.dll"])); write("in/Part/read me.txt")
        for file in ["Old School.exe", "Editor.exe"] { write("in/Old School/\(file)", exe(["SDL2.dll"])) }
        write("in/Old School/sdl2.dll")
        pick("in/Part/Old School.exe")
        await asked("“Old School.exe” needs its other files", lone, ways)
        await nothing("Old School")
        pick("in/Part/Old School.exe")
        await asked("“Old School.exe” needs its other files", lone, ways, tap: 0)
        expect(app.picking, "Files again")
        app.picking = false
        app.add(base.appendingPathComponent("in/Part"))
        await asked("“Old School.exe” needs its other files", "It looks for SDL2.dll beside it, and that is not in this folder. Choose the game's whole folder (open it, then tap Open) or its .zip.", ways, tap: 0)
        app.picking = false
        app.add(base.appendingPathComponent("in/Old School"))
        await done()
        expect(app.windowsGames[game("Old School")]?.exe == "Game/Old School.exe", "\(app.windowsGames), \(app.error ?? "")")
        // The next + knows nothing of it
        write("in/Twins/Old School.exe", exe()); write("in/Twins/Young School.exe", exe())
        pick("in/Twins")
        await asked("Which one do you want to add?", "", ["Old School.exe", "Young School.exe"])
        // Steam came over MacShack while it looked: nothing can be asked there, so that is said
        pick("in/Twins")
        app.steamOnScreen = true
        await nothing("Twins", "The game was not added: MacShack had a question about it while Steam was open. Add it again.")
        app.steamOnScreen = false
        // Anyway; the name is taken
        let taken = "Replace its files with the new ones? Its saves stay."
        for (tap, all) in [(nil, 1), (1, 2), (0, 2)] {
            pick("in/Part/Old School.exe")
            await asked("“Old School.exe” needs its other files", lone, ways, tap: 1)
            await asked("“Old School” is already in Local Games", taken, ["Replace Files", "Keep Both"], tap: tap)
            await done()
            expect(app.windowsGames.values.count { $0.exe?.hasSuffix("Old School.exe") == true } == all, "\(all): \(app.windowsGames.keys)")
        }
        expect(app.windowsGames[game("Old School")]?.alone == true && app.windowsGames[game("Old School 2")]?.alone == true, "both: \(app.windowsGames)")
        // Not while it runs
        app.playing = URL(fileURLWithPath: game("Old School").path)
        app.answers(to: .taken(base, .init(path: "a.exe", mac: false), .init(game: game("Old School"))))[0].action()
        expect(app.error == "“Old School” is still running in MacShack Play. Stop it first." && !app.busy, app.error ?? "")
        app.playing = nil
        await until("that goes with the game") { app.error == nil }
        // A file of Windows' own; an installer
        write("in/Oldest.exe", exe(["MFC42.DLL"])); write("in/Setup.exe", exe() + Data([0, 0, 0, 0, 0xEF, 0xBE, 0xAD, 0xDE]) + Data("NullsoftInst".utf8))
        pick("in/Oldest.exe")
        await asked("“Oldest.exe” needs MFC42.DLL, a Windows file MacShack doesn't have.", "It may not start.", ["Add Anyway"], tap: 0)
        await done()
        expect(app.windowsGames[game("Oldest")] != nil, app.error ?? "no game")
        pick("in/Setup.exe")
        await asked("“Setup.exe” looks like an installer", "MacShack can't run installers yet. Install it on a PC and add the installed folder.", ["Add Anyway"])
        await nothing("Setup")
        // Several: one button each
        write("in/Pack/Lamp/Lamp.exe", exe()); write("in/Pack/Lamp/a.dll"); write("in/Pack/Owl/Owl.exe", exe()); write("in/Pack/Owl/a.dll")
        pick("in/Pack")
        await asked("Which one do you want to add?", "", ["Lamp.exe", "Owl.exe"], tap: 1)
        await done()
        expect(app.windowsGames[game("Owl")]?.exe == "Game/Owl.exe" && app.windowsGames[game("Lamp")] == nil, "\(app.windowsGames)")
        // The one chosen is looked at like one alone, and "Add Anyway" adds that one, not the first
        for file in ["Bat/Bat.exe", "Cat/Cat.exe"] { write("in/Zoo/\(file)", exe(["SDL2.dll"])); write("in/Zoo/\((file as NSString).deletingLastPathComponent)/a.dll") }
        write("in/Zoo/Dog/Setup Dog.exe", exe() + Data([0, 0, 0, 0, 0xEF, 0xBE, 0xAD, 0xDE]) + Data("NullsoftInst".utf8))
        let zoo = "It looks for SDL2.dll beside it, and that is not in this folder. Choose the game's whole folder (open it, then tap Open) or its .zip."
        pick("in/Zoo")
        await asked("Which one do you want to add?", "", ["Bat.exe", "Cat.exe", "Setup Dog.exe"], tap: 1)
        await asked("“Cat.exe” needs its other files", zoo, ways, tap: 1)
        await done()
        expect(app.windowsGames[game("Cat")]?.exe == "Game/Cat.exe" && app.windowsGames[game("Bat")] == nil, "Cat: \(app.windowsGames), \(app.error ?? "")")
        pick("in/Zoo")
        await asked("Which one do you want to add?", "", ["Bat.exe", "Cat.exe", "Setup Dog.exe"], tap: 2)
        await asked("“Setup Dog.exe” looks like an installer", "MacShack can't run installers yet. Install it on a PC and add the installed folder.", ["Add Anyway"])
        await nothing("Dog")
        let two = app.answers(to: .which(base, ["a/x.exe", "b/x.exe", "b/y.exe"].map { .init(path: $0, mac: false) })).map(\.title)
        expect(two == ["a/x.exe", "b/x.exe", "y.exe"], "two that are called the same: \(two)")
    }

    // MARK: Cancel

    @MainActor static func stopping() async {
        // While it looks, and while a question is on its way
        write("in/Quick.exe", exe())
        for (file, wait) in [("Quick.exe", 0), ("Photos", 0), ("Setup.exe", 0), ("Setup.exe", 5), ("Setup.exe", 40), ("Setup.exe", 90)] {
            pick("in/\(file)")
            try? await Task.sleep(for: .milliseconds(wait))
            app.cancelAdd()
            expect(!app.busy && app.adding == nil, "a look ends at once")
            try? await Task.sleep(for: .milliseconds(250))
            await nothing((file as NSString).deletingPathExtension)
        }
        // In the middle of 2 GB
        bigZip("in/Whale.zip", exe())
        pick("in/Whale.zip")
        await until("progress") { app.preparationStatus.wholeMatch(of: #/Adding Whale… [\d.,]+ [KMG]B of 2 GB/#) != nil }
        expect(app.held == 1 && screenOn == ["Add"], "MacShack stays awake")
        app.cancelAdd()
        expect(app.busy && app.preparationStatus == "Stopping…", "until what was written is gone: \(app.preparationStatus)")
        await nothing("Whale")
    }

    // MARK: MacShack Play

    @MainActor static func playing() async {
        func start(_ name: String) async {
            app.launchWindows(URL(fileURLWithPath: game(name).path, isDirectory: false))      // as a pin on the desktop spells it
            await done()
        }
        func end(_ status: Int32, _ report: String?) async {
            let file = WindowsSetup.group!.appendingPathComponent("play-run-play.txt")
            try? FileManager.default.removeItem(at: file)
            if let report { write("Group/play-run-play.txt", Data(report.utf8)) }
            app.error = nil
            app.out!.ended?(status)
            app.out = nil
            try? await Task.sleep(for: .milliseconds(30))
        }
        app.setUp = false
        await start("Dash")
        expect(app.error == "Windows games are not set up yet. Set them up in Settings > Windows Games, then start “Dash” again." && app.out == nil, app.error ?? "")
        app.setUp = true
        WindowsSetup.outdated = true
        await start("Dash")
        expect(app.error == "Windows games need an update for this version of MacShack. Update them in Settings > Windows Games, then start “Dash” again."
               && app.out == nil, app.error ?? "started")
        WindowsSetup.outdated = false
        for (key, value) in ["winEngine": "d3dm", "winScreen": "1280x720", "winFPS": "30"] { UserDefaults.standard.set(value, forKey: "\(key).Owl") }
        await start("Owl")
        let query = app.out?.query ?? [:]
        expect(app.error == nil && query["exe"] == game("Owl").path + "/Game/Owl.exe" && query["engine"] == "d3dm", "\(query), \(app.error ?? "")")
        expect(query["options"]?.contains("MACSHACK_SCREEN=1280x720 MACSHACK_FPS=30") == true, "\(query)")
        // Out: its files stay as they are. Another game is refused, and this one is still the one that runs
        expect(app.runs(URL(fileURLWithPath: game("Owl").path)) && !app.runs(game("Dash")), "Owl runs")
        app.delete(game("Owl"), saves: true)
        expect(app.windowsGames[game("Owl")] != nil && !app.busy, "not deleted while it runs")
        write("Group/play-run-play.txt", Data("Owl's, so far".utf8))
        await start("Dash")
        expect(app.runs(game("Owl")) && app.error == nil && log("Dash") == "no log", "Play said no: \(String(describing: app.playing)), \(log("Dash"))")
        // Its own tile leads back to it, any other one says how to end it, for as long as it runs. A second tap says it again
        expect(app.mustStop(before: URL(fileURLWithPath: game("Owl").path)) && app.shown == 1 && app.error == nil, "back to Owl: \(app.shown), \(app.error ?? "")")
        let out = "“Owl” is still running in MacShack Play. To end it, hold its tile in Local Games and tap Stop."
        for other in [game("Dash"), AppModel.documents.appendingPathComponent("Games/Zebra.app"), nil] {
            let said = app.said
            expect(app.mustStop(before: other) && app.shown == 1 && app.error == out && app.said == said + 1, "\(String(describing: other)): \(app.error ?? "nothing said")")
        }
        expect(app.steamMustWait() && app.error == out, "Steam in the dock: \(app.error ?? "nothing said")")
        // Its end: the report is its log. The status says why it did not start, Play's own lines whether there was a picture
        let ended = app.out!.ended
        write("Group/play-run-play.txt", Data("engine: first frame 2.0 s after start; 900 presents".utf8))
        ended?(0)
        app.out = nil
        await until("what was said about Owl goes with it") { app.error == nil }
        expect(!app.mustStop(before: game("Dash")) && !app.steamMustWait() && app.error == nil && app.shown == 1, "nothing is out: \(app.error ?? "")")
        // A Mac game runs there, too
        app.out = ([:], nil)
        let mac = "A game is still running in MacShack Play. Quit it first."
        expect(app.steamMustWait() && app.error == mac, "a Mac game is out: \(app.error ?? "nothing said")")
        try? await Task.sleep(for: .milliseconds(600))
        expect(app.error == mac, "said for as long as it runs: \(app.error ?? "nothing")")
        app.error = nil
        expect(app.mustStop(before: game("Dash")) && app.error == mac, "another game while a Mac game is out: \(app.error ?? "nothing said")")
        app.out = nil
        await until("that goes with the Mac game") { app.error == nil }
        // MacShack would end for Steam: not while it prepares a Mac game or sets up Windows games
        app.preparing = true
        expect(app.steamMustWait() && app.error == "A game is being prepared. Open Steam when it is done.", "a Mac game is being prepared: \(app.error ?? "nothing said")")
        app.preparing = false
        await until("that goes once it is prepared") { app.error == nil }
        app.windowsSetup.running = true
        expect(app.steamMustWait() && app.error == "Windows games are being set up. Open Steam when that is done.", "Windows setup: \(app.error ?? "nothing said")")
        app.windowsSetup.running = false
        await until("that goes with the setup") { app.error == nil }
        expect(!app.steamMustWait() && app.error == nil, "nothing to wait for: \(app.error ?? "")")
        write("Documents/Logs/play-run.txt", Data("MacShack's own lines".utf8))        // the log when Play wrote none
        write("in/Tale.exe", exe(subsystem: 3))
        pick("in/Tale.exe")
        await done()
        let blank = "engine: NO frame in 120 s; 0 presents", tail = "\n--- madeira-log.txt (tail)\n"
        let none = "ended without showing anything. View Log in its menu says more.", files = " It may need its other files: add the game's whole folder."
        let text = " If it is a text game, MacShack has no window for it."
        let black = "stayed black: a game without 3D can't fill the whole screen. Try a larger Resolution in its menu, or set the game to run in a window."
        let noJIT = "did not start, because JIT didn't. Keep the device unlocked and LocalDevVPN connected, then start it again."
        let byHand = "did not start, because JIT didn't. Start it again, then enable JIT for MacShack Play in StikDebug."     // no pairing file
        let tooBig = "can't run on this device. It wants more address space in one piece than iOS gives an app here, as games made with Unreal Engine 5.8 or later do."
        for (name, status, report, words) in [
            ("Owl", 0, "engine: first frame 2.0 s after start; 900 presents" + tail + "no JIT pool copy of the image; NO frame", nil),
            ("Owl", 0, "engine: frames not counted on D3DMetal; 0 presents", nil), ("Owl", 0, blank + "\nengine: 40 images of plain windows", nil),
            ("Owl", 0, blank, none), ("Dash", 0, blank + tail + "engine: first frame; images of plain windows", none + files),     // one .exe
            ("Tale", 0, blank, none + files + text), ("Tale", 0, blank + "\nengine: 40 images of plain windows", nil),      // some with a window are built so, too
            ("Dash", 0, "engine: NO frame in 120 s: its window fills the whole screen without 3D; 0 presents" + tail, black),
            ("Dash", 0, "engine: not loaded (code signature invalid)", none), ("Dash", 0, "MacShack asked the program to stop", nil),      // Stop
            ("Dash", 0, "MacShack asked the program to stop\nengine: registry saved", nil),
            ("Dash", 126, "engine: no JIT pool (debugger not attached)\nJIT: no debugger attached in time: no JIT pool: the game does not start", noJIT),
            ("Dash", 126, "JIT: MacShack's JIT extension failed: no JIT pool: the game does not start", noJIT),
            ("Dash", 126, "JIT: no debugger attached in time: no JIT pool: the game does not start", byHand),
            ("Dash", ENOMEM, "no 48 GB of address space in one piece: the game does not start", tooBig),
            ("Dash", -1, "MacShack Play: Dash.exe", nil), ("Dash", ENOENT, nil, nil),       // closed in the app switcher; not installed
            ("Dash", EBUSY, nil, "did not start: MacShack Play is still open from the last game. Close it in the app switcher and try again."),
        ] as [(String, Int32, String?, String?)] {
            app.pairingReady = words != byHand
            await start(name)
            await end(status, report)
            expect(app.error == words.map { "“\(name)” \($0)" } && app.playing == nil && log(name) == report ?? "MacShack's own lines",
                   "\(name), \(status), \(report ?? "no report"): \(app.error ?? "nothing said"), \(log(name))")
        }
        app.delete(game("Tale"), saves: true)
        await done()
        // No answer: also when MacShack was ended while a game ran, which still does
        await start("Dash")
        await end(ETIMEDOUT, nil)
        expect(app.error == "MacShack Play did not answer. If a game is still running there, quit it first. If not, close MacShack Play in the app "
                          + "switcher and start “Dash” again; if it won't open, install it again.", app.error ?? "nothing said")
        app.error = nil
    }
    static func log(_ name: String) -> String { (try? String(contentsOf: game(name).appendingPathComponent("log.txt"), encoding: .utf8)) ?? "no log" }

    // MARK: another program, Delete

    @MainActor static func gone() async {
        try? FileManager.default.removeItem(at: game("Old School").appendingPathComponent("Game"))
        write("Group/LocalGames/Old School/Game/a.exe", exe()); write("Group/LocalGames/Old School/Game/b.exe", exe())
        app.launchWindows(game("Old School"))
        await asked("Which program is the game?", "", ["a.exe", "b.exe"], tap: 1)
        await until("the other program") { app.windowsGames[game("Old School")]?.exe == "Game/b.exe" }
        expect(app.out == nil, "not started by itself")
        // Its settings are kept under its name (Owl has had all three since it ran): they stay and go with its saves
        func hasSettings(_ name: String) -> Bool { ["winEngine", "winOptions", "winScreen", "winFPS"].contains { UserDefaults.standard.string(forKey: "\($0).\(name)") != nil } }
        for name in ["Dash", "Dash 2"] { UserDefaults.standard.set("30", forKey: "winFPS.\(name)") }
        for (saves, name) in [(false, "Dash"), (true, "Owl")] {
            write("Group/LocalGames/\(name)/pfx/drive_c/save")
            app.delete(game(name), saves: saves)
            expect(!app.games.contains(game(name)) && app.windowsGames[game(name)] == nil, "its tile goes at once")
            try? await Task.sleep(for: .milliseconds(200))
            expect(!app.games.contains(game(name)) && FileManager.default.fileExists(atPath: game(name).path + "/pfx/drive_c/save") == !saves, "\(name): \(saves ? "saves too" : "saves stay")")
            expect(hasSettings(name) != saves, "\(name): \(saves ? "its settings too" : "its settings stay")")
        }
        expect(app.games.filter { $0.pathExtension == "app" }.map(app.displayName) == ["Lantern", "Zebra"] && app.error == nil, "the Mac games: \(app.games)")
        // Its pin on the desktop finds a folder with nothing but saves
        app.launchWindows(game("Dash"))
        await until("a word about the pin") { app.error != nil || app.question != nil }
        expect(app.error == "“Dash” isn't there any more. Add it again, or remove it from the desktop." && app.out == nil, app.error ?? "asked for a program")
        // The saves that stayed: a game of that name is asked whether they are its own
        let save = game("Dash").path + "/pfx/drive_c/save"
        for (tap, name, uses) in [(nil, "Dash", false), (1, "Dash 2", false), (0, "Dash", true)] {
            pick("in/Dash.exe")
            await asked("“Dash” has saves from before", "They were kept when it was deleted. Use them, if this is the same game.", ["Use Them", "Start Fresh"], tap: tap)
            await done()
            expect((app.windowsGames[game(name)] != nil) == (tap != nil) && (app.windowsGames[game("Dash")] != nil) == uses, "\(name): \(app.windowsGames.keys)")
            expect(FileManager.default.fileExists(atPath: save) && !FileManager.default.fileExists(atPath: game("Dash 2").path + "/pfx"), "\(name): they stay where they are")
            expect(hasSettings("Dash") && hasSettings("Dash 2") == (tap == nil), "\(name): a new name starts without the settings an earlier game had under it")
        }
        UserDefaults.standard.removeObject(forKey: "winFPS.Dash")
    }

    // MARK: an external drive

    @MainActor static func driving() async {
        (AppModel.hasDrive, AppModel.hasFolder) = (true, true)
        defer { (AppModel.hasDrive, AppModel.hasFolder) = (false, false) }
        func plays(_ name: String, _ place: String, line: Int = #line) async {
            await done(line: line)
            let record = app.windowsGames[game(name)]
            expect(record.flatMap(LocalGames.place) == place && record?.drive?.kept == true && app.question == nil && app.error == nil, "\(name): \(app.windowsGames), \(app.error ?? "")", line: line)
            expect(app.games.contains(game(name)) && !FileManager.default.fileExists(atPath: game(name).path + "/Game"), "\(name): listed with no pin and no scan, and not copied", line: line)
        }
        // In its folder: a program, a game's folder, one of several, one that a copy would ask about
        write("in/Mine/Comet/bin/Comet.exe", exe(["SDL2.dll"])); write("in/Mine/Comet/data/a")
        write("in/Mine/Deep/Down/Mole/Mole.exe", exe(["SDL2.dll"])); write("in/Mine/Deep/Down/Mole/a.dll")
        for name in ["Ant", "Bee"] { write("in/Mine/Hive/\(name)/\(name).exe", exe()); write("in/Mine/Hive/\(name)/a.dll") }
        write("in/Mine/Tower.app/Contents/Info.plist", try! PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.tower"], format: .xml, options: 0))
        pick("in/Mine/Comet/bin/Comet.exe")
        await plays("Comet", "Comet/bin/Comet.exe")
        pick("in/Mine/Deep/Down/Mole")
        await plays("Mole", "Deep/Down/Mole/Mole.exe")
        pick("in/Mine/Tower.app")
        await plays("Tower.app", "Tower.app")
        write("in/Yours/Comet/bin/Comet.exe", exe()); write("in/Yours/Comet/data/a")     // the same name in the other folder: a game of its own
        pick("in/Yours/Comet/bin/Comet.exe")
        await plays("Comet 2", "Comet/bin/Comet.exe")
        expect(app.windowsGames[game("Comet")]?.drive?.library == "one" && app.windowsGames[game("Comet 2")]?.drive?.library == "two", "each in its own folder")
        pick("in/Mine/Hive")
        await asked("Which one do you want to add?", "", ["Ant.exe", "Bee.exe"], tap: 1)
        await plays("Bee", "Hive/Bee/Bee.exe")
        // Its copy is there already: the name says which is which
        write("in/Mine/Dash/Dash.exe", exe()); write("in/Mine/Dash/a.dll")
        pick("in/Mine/Dash")
        await plays("Dash (Drive)", "Dash/Dash.exe")
        write("in/Mine/Installs/Setup.exe", exe() + Data([0, 0, 0, 0, 0xEF, 0xBE, 0xAD, 0xDE]) + Data("NullsoftInst".utf8))
        pick("in/Mine/Installs")
        await nothing("Installs", "“Setup.exe” looks like an installer. MacShack can't run installers yet.")
        app.error = nil
        // Not in it, or packed: it is copied, once that has been said
        let copy = ["Copy to This Device"]
        write("in/Mine 2/Far.exe", exe())
        pick("in/Mine 2/Far.exe")
        await asked("“Far.exe” will be copied to this device", "It isn't in a folder chosen in Settings > External Drive. To play it from the drive instead, add the folder that holds it there, or move it into one that is there.", copy)
        await nothing("Far")
        pick("in/Mine 2/Far.exe")
        await asked("“Far.exe” will be copied to this device", "It isn't in a folder chosen in Settings > External Drive. To play it from the drive instead, add the folder that holds it there, or move it into one that is there.", copy, tap: 0)
        await done()
        expect(app.windowsGames[game("Far")]?.alone == true && app.windowsGames[game("Far")]?.drive == nil, "copied: \(app.windowsGames)")
        bigZip("in/Mine/Whale.zip", exe())
        pick("in/Mine/Whale.zip")
        await asked("“Whale.zip” will be copied to this device", "A .zip is unpacked on this device. To play from the drive instead, unpack it there with a computer, into a folder chosen in Settings > External Drive, then add the game's folder.", copy)
        await nothing("Whale")
        AppModel.hasFolder = false
        pick("in/Mine/Comet/bin/Comet.exe")
        await asked("“Comet.exe” needs its other files", "It looks for SDL2.dll beside it, and Files only hands over the file you picked. Choose the game's folder (open it, then tap Open) or its .zip.", ["Choose Folder or .zip", "Add Anyway"], tap: 1)
        await asked("“Comet.exe” will be copied to this device", "To play it from the drive instead, first add the folder that holds your games in Settings > External Drive.", copy)
        await done()
        // Files on this device are none of this
        AppModel.hasDrive = false
        write("in/Near.exe", exe())
        pick("in/Near.exe")
        await done()
        expect(app.windowsGames[game("Near")] != nil && app.question == nil, app.error ?? "asked")
    }

    // MARK: the hold menu

    /// The panel is Steam's own script; here it is read and written as the glass panel does it.
    @MainActor static func settings() {
        guard let file = CommandLine.arguments.last(where: { $0.hasSuffix(".js") }), let script = try? String(contentsOfFile: file, encoding: .utf8) else { fail("host/steam-compat-panel.js, whole path, as the last argument", #line) }
        guard let panel = PlayPanel(script: script, facts: ShackSteamWebFacts(CGSize(width: 834, height: 1210), 2, 120)) else { fail("the script does not run", #line) }
        func field(_ label: String, _ options: String = "", engine: String = "") -> PlayPanel.Field? { panel.sections(options, engine: engine).flatMap(\.fields).first { $0.label == label } }
        expect(panel.sections("", engine: "").map(\.title) == ["display", "compatibility", "controls"], "\(panel.sections("", engine: ""))")
        expect(field("FPS limit")?.choices.map(\.label) == ["30", "40", "60", "120", "Uncapped"] && field("FPS limit", "MACSHACK_FPS=30")?.value == "30", "\(String(describing: field("FPS limit")))")
        expect(field("Resolution")!.choices.count > 9 && field("Metal HUD")!.isSwitch && field("Metal HUD", "MTL_HUD_ENABLED=1")?.value == "1", "this screen's sizes, a switch")
        expect(field("MetalFX upscaling") != nil && field("MetalFX upscaling", engine: "d3dm") == nil && field("DLSS through MetalFX (experimental)", engine: "d3dm") != nil, "by engine")
        var options = ""
        for (label, value) in [("Resolution", "1280x720"), ("Metal HUD", "1"), ("MetalFX upscaling", "1.5"), ("FPS limit", "30"), ("Metal HUD", ""), ("MetalFX upscaling", "")] {
            options = panel.changed(options, engine: "", label, to: value)
            expect(field(label, options)?.value == value, "\(label): \(options)")
        }
        expect(options == "MACSHACK_FPS=30 MACSHACK_SCREEN=1280x720", options)
        expect(panel.changed(options, engine: "", "No such", to: "1") == options, "an unknown setting changes nothing")
        let rate = field("FPS limit", options)!
        expect(rate.stepped(-1) == nil && rate.stepped(1) == "40" && field("Metal HUD")!.stepped(1) == "1" && field("Metal HUD")!.stepped(-1) == nil, "steps of a controller")
        // The two settings of the last version count until something is changed here
        UserDefaults.standard.set("30", forKey: "winFPS.Old")
        expect(WindowsSettings.options("Old") == "MACSHACK_FPS=30", WindowsSettings.options("Old"))
        WindowsSettings.set("Old", engine: "", options: "")
        expect(WindowsSettings.options("Old") == "", "back to the defaults")
        WindowsSettings.forget("Old")
        expect(UserDefaults.standard.string(forKey: "winOptions.Old") == nil && WindowsSettings.options("Old") == "", "forgotten")
    }

    /// The Compatibility panel over the desktop, which has a menu bar of its own: no iPadOS clock and battery on top of it.
    @MainActor static func statusBar() async {
        for onDesktop in [true, false] {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            let host = UIHostingController(rootView: CompatibilityPanel(name: "Bar").environment(app).environment(PadNav()).environment(\.unthemed, onDesktop))
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
            expect(host.prefersStatusBarHidden == onDesktop, "status bar hidden: \(host.prefersStatusBarHidden), on the desktop: \(onDesktop)")
            window.isHidden = true
        }
    }

    /// A controller in the Compatibility panel itself: every press works on what is set by then, not on what was set as it opened.
    @MainActor static func controller() async {
        write("Group/Windows/engine-d3dm/MadeiraEngine.dylib")
        let pad = PadNav(), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        window.rootViewController = UIHostingController(rootView: CompatibilityPanel(name: "Pad").environment(app).environment(pad))
        window.isHidden = false
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        pad.dispatch(.right)   // the first only shows the focus
        for (press, engine) in [(PadNav.Press.right, "d3dm"), (.right, "d3dm"), (.left, ""), (.left, ""), (.right, "d3dm")] {
            pad.dispatch(press)
            try? await Task.sleep(for: .milliseconds(50))
            expect(WindowsSettings.engine("Pad") == engine, "\(press): \(WindowsSettings.engine("Pad")), not \(engine)")
        }
        window.isHidden = true
        WindowsSettings.forget("Pad")
        try? FileManager.default.removeItem(at: base.appendingPathComponent("Group/Windows/engine-d3dm"))
    }

    // MARK: files

    static func write(_ path: String, _ data: Data = Data("x".utf8)) {
        let file = base.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! data.write(to: file)
    }
    static func le(_ n: Int, _ size: Int = 4) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }) }
    /// A 64-bit Windows program (subsystem 3: a text one) that asks for these files: headers, then one section with their names.
    static func exe(_ needs: [String] = [], subsystem: Int = 2) -> Data {
        let at = 1 << 20
        var table = Data(), names = Data()
        for file in needs { table += Data(count: 12) + le(at + (needs.count + 1) * 20 + names.count) + Data(count: 4); names += Data(file.utf8) + [0] }
        let body = table + Data(count: 20) + names + Data(count: 512)
        var head = Data("MZ".utf8) + Data(count: 58) + le(64) + Data("PE\0\0".utf8) + le(0x8664, 2) + le(1, 2) + Data(count: 12) + le(240, 2) + le(0x22, 2)
        head += le(0x20B, 2) + Data(count: 58) + le(1024) + Data(count: 4) + le(subsystem, 2) + Data(count: 38) + le(16)
        head += Data(count: 8) + (needs.isEmpty ? Data(count: 8) : le(at) + le(64)) + Data(count: 14 * 8)
        head += Data(".data\0\0\0".utf8) + le(body.count) + le(at) + le(body.count) + le(1024) + Data(count: 12) + le(0x4000_0040)
        return head + Data(count: 1024 - head.count) + body
    }
    /// A .zip, not packed: a program, and 2 GB of zeros, which take no room on the disk.
    static func bigZip(_ path: String, _ program: Data) {
        let zeros = 2_000_000_000, crc = ~program.reduce(UInt32.max) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { now, _ in now >> 1 ^ (now & 1 == 1 ? 0xEDB8_8320 : 0) }
        }
        let files = [("Whale.exe", program.count, Int(crc)), ("whale.pak", zeros, 0xBB36_3D9C)].map { name, size, crc in
            (Data(count: 8) + le(crc) + le(size) + le(size) + le(9, 2) + le(0, 2), Data(name.utf8))
        }
        let heads = files.map { le(0x0403_4B50) + le(20, 2) + $0 + $1 }, front = heads[0] + program + heads[1]
        let list = zip(files, [0, heads[0].count + program.count]).reduce(Data()) { $0 + le(0x0201_4B50) + le(20, 2) + le(20, 2) + $1.0.0 + Data(count: 10) + le($1.1) + $1.0.1 }
        write(path, front)
        let file = try! FileHandle(forWritingTo: base.appendingPathComponent(path))
        try! file.seek(toOffset: UInt64(front.count + zeros))
        try! file.write(contentsOf: list + le(0x0605_4B50) + le(0) + le(2, 2) + le(2, 2) + le(list.count) + le(front.count + zeros) + le(0, 2))
        try! file.close()
    }
}

// MARK: MacShack's stand-ins

@Observable @MainActor final class AppModel {
    var games: [URL] = []
    var staged: [URL] = []
    var jitGames: Set<URL> = []
    var intelGames: Set<URL> = []
    var preparing = false
    var preparationStatus = ""
    var jitStatus = ""
    var error: String? { didSet { said += 1 } }
    private(set) var said = 0
    var ended = false
    var driveScans = Set<String>()
    @ObservationIgnored var pinned = Set<String>()
    func isAway(_ game: URL) -> Bool { false }
    // The external drives: in/ is another volume while hasDrive says so; its folders in/Mine and in/Yours are chosen while
    // hasFolder does, and before them one whose drive is away.
    nonisolated(unsafe) static var hasDrive = false, hasFolder = false
    static let folders = ["gone": "in/Gone", "one": "in/Mine", "two": "in/Yours"]
    var driveRoots: [FileRoots.Drive] {
        !Self.hasFolder ? [] : ["gone", "one", "two"].map { .init(library: $0, name: $0, url: AddGameCheck.base.appendingPathComponent(Self.folders[$0]!, isDirectory: true), away: $0 == "gone") }
    }
    nonisolated static func isExternal(_ url: URL) -> Bool { hasDrive }
    nonisolated static func openDrive(_ library: String) -> URL? { hasFolder && library != "gone" ? AddGameCheck.base.appendingPathComponent(folders[library]!, isDirectory: true) : nil }
    func addFromDrive(_ path: String, in library: String, keep: Bool = false, done: @escaping (URL) -> Void) {
        do {
            done(try LocalGames.add(path, on: .init(folder: Self.openDrive(library)!, library: library, engine: nil, group: WindowsSetup.group!,
                                                    games: Self.documents.appendingPathComponent("Games")) { _ in (false, false) }, keep: keep))
        } catch { self.error = error.localizedDescription }
    }
    var configOffer: (game: URL, rules: [AutoConfig.Rule])?
    var windowsGames: [URL: WindowsGame] = [:]
    var picking = false
    var question: AddQuestion?
    var playing: URL?
    var adding: Adding?
    @ObservationIgnored var tapped: String?
    @ObservationIgnored var steamRunning = false
    @ObservationIgnored var steamOnScreen = false
    @ObservationIgnored var held = 0
    @ObservationIgnored var prepared: [URL] = []
    let windowsSetup = WindowsSetup()
    // MacShack Play
    @ObservationIgnored var setUp = true
    @ObservationIgnored var shown = 0
    @ObservationIgnored var pairingReady = true
    @ObservationIgnored var out: (query: [String: String], ended: ((Int32) -> Void)?)?
    var busy: Bool { preparing }

    static let documents = AddGameCheck.base.appendingPathComponent("Documents", isDirectory: true)
    static let logs = documents.appendingPathComponent("Logs")
    static func apps(_ folder: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: documents.appendingPathComponent(folder), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "app" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func scan() {
        guard !preparing else { return }
        (games, staged) = (Self.apps("Games"), Self.apps("Staging"))
        scanWindows()
    }
    func hold() { held += 1 }
    func release(after seconds: Double = 0) { held -= 1 }
    func prepare(_ url: URL) { prepared.append(url) }
    func launch(_ url: URL) { if !mustStop(before: url), url.pathExtension != "app" { launchWindows(url) } }
    func displayName(_ url: URL) -> String { LocalGames.name(of: url) }
    func logURL(for url: URL) -> URL { url.appendingPathComponent("log.txt") }
    func delete(_ url: URL) {}
    func archive(_ url: URL) {}
    func applyConfig() {}
}
@MainActor final class WindowsSetup {
    nonisolated static let group: URL? = AddGameCheck.base.appendingPathComponent("Group", isDirectory: true)
    static var outdated = false
    var running = false
}
enum LauncherView { static let steamEnded = "Steam closed." }
struct LogView: View {
    let file: URL
    var body: some View { Text((try? String(contentsOf: file, encoding: .utf8)) ?? "(empty or missing)").navigationTitle(file.lastPathComponent) }
}
@MainActor func ShackWindowsGamesSetUp() -> Bool { AddGameCheck.app.setUp }
@MainActor func ShackPlayStart(_ mode: String, _ query: [String: String], _ ended: ((Int32) -> Void)?) {
    if AddGameCheck.app.out == nil { AddGameCheck.app.out = (query, ended) } else { ended?(EAGAIN) }
}
@MainActor func ShackPlayBusy() -> Bool { AddGameCheck.app.out != nil }
@MainActor func ShackPlayShow() { AddGameCheck.app.shown += 1 }
@MainActor func ShackPlayRequestQuit() {     // Play hears it at its next ping
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        AddGameCheck.write("Group/play-run-play.txt", Data("MacShack asked the program to stop".utf8))
        AddGameCheck.app.out?.ended?(0)
        AddGameCheck.app.out = nil
    }
}
@MainActor var screenOn = Set<String>()
@MainActor func ShackKeepScreenOn(_ on: Bool, _ who: String) { if on { screenOn.insert(who) } else { screenOn.remove(who) } }
@_cdecl("ShackHooksSetOpenAnswer") func hooks(_ answer: OpaquePointer?) {}
@_cdecl("ShackPlayCardsWanted") func cards() -> NSURL? { nil }   // ShackSteamWeb.m asks: no game is out in Play
@_cdecl("ShackPlayHostBundleID") func hostID() -> NSString { "" }
func offMain<T>(_ work: @escaping () -> T) async -> T { await Task.detached { work() }.value }       // as in SteamSetup.swift

// MARK: the screens

struct AddGamePreview: App {
    @State private var app = AddGameCheck.app
    @State private var pad = PadNav()
    @State private var look = Appearance()
    @State private var shell = ShellSettings(phone: UIDevice.current.userInterfaceIdiom == .phone)
    @State private var desk = DesktopState()
    private let desktop = UserDefaults.standard.bool(forKey: "desktop"), show = UserDefaults.standard.string(forKey: "show") ?? ""

    var body: some Scene {
        WindowGroup {
            Group {   // as LauncherView
                if desktop {
                    DesktopScreen(state: desk, status: MenuStatus(controller: false, battery: 0.82), notice: Binding { app.error } set: { app.error = $0 },
                                  launch: { _ in }, play: { _ in }) { _ in LocalGamesWindow() }
                        .environment(\.unthemed, true)
                } else {
                    HomeView(close: {})
                }
            }
            .preferredColorScheme(desktop ? nil : .dark)
            .modifier(AddGameFlow())
            .environment(app).environment(pad).environment(look).environment(shell)
            .onAppear {
                try! demo()
                desk.open(.games)
                app.scan()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showOne() }
            }
        }
    }

    // A Mac game with its .icns, a Windows game with the picture LocalGames takes from its .exe.
    private func demo() throws {
        let fm = FileManager.default, games = [AppModel.documents.appendingPathComponent("Games"), WindowsSetup.group!.appendingPathComponent("LocalGames")]
        if show == "empty" { for folder in games { try? fm.removeItem(at: folder) } }
        AddGameCheck.write("Group/Windows/engine/arm64ec-windows/KERNEL32.dll")
        guard show != "empty", !fm.fileExists(atPath: games[1].path) else { return }
        func icon(_ side: CGFloat, margin: CGFloat, _ color: UIColor, _ symbol: String) -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { _ in
                let box = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * margin, dy: side * margin)
                color.setFill()
                UIBezierPath(roundedRect: box, cornerRadius: box.width * 0.22).fill()
                UIImage(systemName: symbol)!.withTintColor(.white).draw(in: box.insetBy(dx: box.width / 4, dy: box.width / 4))
            }
        }
        let mac = games[0].appendingPathComponent("Lantern.app/Contents"), png = icon(512, margin: 0.1, .systemIndigo, "flame.fill")
        try fm.createDirectory(at: mac.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        (["CFBundleExecutable": "Lantern", "CFBundleIconFile": "icon"] as NSDictionary).write(to: mac.appendingPathComponent("Info.plist"), atomically: true)
        func size(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
        try (Data("icns".utf8) + size(png.count + 16) + Data("ic09".utf8) + size(png.count + 8) + png).write(to: mac.appendingPathComponent("Resources/icon.icns"))
        let windows = [("Dash", icon(256, margin: 0, .systemOrange, "hare.fill")), ("Old School", icon(32, margin: 0, .systemTeal, "book.fill")), ("Mr. Shifty", nil)]
        for (name, picture) in windows {
            let game = games[1].appendingPathComponent(name)
            try fm.createDirectory(at: game.appendingPathComponent("Game"), withIntermediateDirectories: true)
            try Data("MZ".utf8).write(to: game.appendingPathComponent("Game/\(name).exe"))
            try picture?.write(to: game.appendingPathComponent("icon.png"))
            try JSONEncoder().encode(WindowsGame(exe: "Game/\(name).exe")).write(to: game.appendingPathComponent("game.json"))
        }
    }

    private func showOne() {
        let exe = URL(fileURLWithPath: "/Dash.exe"), dash = WindowsSetup.group!.appendingPathComponent("LocalGames/Dash")
        func program(_ path: String) -> GameChoice.Program { .init(path: path, mac: path.hasSuffix(".app")) }
        if UserDefaults.standard.bool(forKey: "running") || show == "failed" { app.launchWindows(dash) }
        switch show {
        case "adding":
            (app.adding, app.preparing, app.preparationStatus) = (Adding(), true, "Adding Dash… 120.4 MB of 1.2 GB")
        case "needs": app.question = .needsFiles(exe, program("Dash.exe"), .beside("UnityPlayer.dll"))
        case "windows": app.question = .needsFiles(exe, program("Dash.exe"), .inWindows("mfc42.dll"))
        case "installer": app.question = .installer(URL(fileURLWithPath: "/Dash Setup.exe"), program("Dash Setup.exe"))
        case "taken": app.question = .taken(exe, program("Dash.exe"), .init(game: dash))
        case "saves": app.question = .taken(exe, program("Dash.exe"), .init(game: dash, savesOnly: true))
        case "which": app.question = .which(exe, [program("Dash.app"), program("Dash.exe"), program("Editor/Dash Editor.exe")])
        case "program": app.question = .program(dash, ["Game/Dash.exe", "Game/Editor/Dash Editor.exe"])
        case "options":   // Y on a controller, one down, one right
            pad.active = true
            pad.dispatch(.y)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { pad.dispatch(.down); pad.dispatch(.right) }
        case "failed": DispatchQueue.main.asyncAfter(deadline: .now() + 1) { app.out?.ended?(ETIMEDOUT) }
        default: break
        }
    }
}
