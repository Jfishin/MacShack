// Mac check: swiftc -parse-as-library host/DesktopPins.swift host/FilesModel.swift host/VDFParser.swift \
//   host/probe/test_desktop_pins.swift -o /tmp/t && /tmp/t
// expect `desktop pins ok`.
import Foundation

@main @MainActor struct TestDesktopPins {
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); exit(1) } }
    static var fm: FileManager { .default }
    static func dir(_ url: URL) { try! fm.createDirectory(at: url, withIntermediateDirectories: true) }
    static func file(_ url: URL, _ text: String = "x") { dir(url.deletingLastPathComponent()); try! Data(text.utf8).write(to: url) }

    static func main() {
        // As on a device: Steam's folder in the App Group, reached through a link in the container's Library.
        let base = fm.temporaryDirectory.appendingPathComponent("pins-\(getpid())", isDirectory: true)
        try? fm.removeItem(at: base)
        let container = base.appendingPathComponent("Container"), group = base.appendingPathComponent("Group")
        let steam = group.appendingPathComponent("Home/Library/Application Support/Steam")
        let apps = steam.appendingPathComponent("steamapps"), common = apps.appendingPathComponent("common")
        dir(container.appendingPathComponent("Library")); dir(common)
        try! fm.createSymbolicLink(at: container.appendingPathComponent("Library/Application Support"),
                                   withDestinationURL: group.appendingPathComponent("Home/Library/Application Support"))
        let roots = FileRoots(container: container, group: group)
        file(apps.appendingPathComponent("appmanifest_367520.acf"),
             "\"AppState\"\n{\n\t\"appid\"\t\t\"367520\"\n\t\"name\"\t\t\"Hollow Knight\"\n\t\"installdir\"\t\t\"Hollow Knight\"\n\t\"UserConfig\"\n\t{\n\t\t\"language\"\t\t\"english\"\n\t}\n}\n")
        file(apps.appendingPathComponent("appmanifest_10.acf"), "\"AppState\"\n{\n\t\"appid\"\t\t\"10\"\n\t\"installdir\"\t\t\"../../elsewhere\"\n}\n")
        file(apps.appendingPathComponent("appmanifest_11.acf"), "not a manifest {{{")
        let folder = common.appendingPathComponent("Hollow Knight"), app = folder.appendingPathComponent("hollow_knight.app")
        file(app.appendingPathComponent("Contents/Info.plist"))
        dir(folder.appendingPathComponent("Extras"))
        dir(common.appendingPathComponent("Copied By Hand"))

        // Which items make which pin.
        check(DeskPin.kind(of: folder, .folder) == .steam && DeskPin.kind(of: app, .app) == .steam, "a Steam game's folder and app")
        check(DeskPin.kind(of: folder.appendingPathComponent("Extras"), .folder) == .folder, "a folder inside a game is a folder")
        check(DeskPin.kind(of: common, .folder) == .folder && DeskPin.kind(of: steam, .folder) == .folder, "Steam's own folders")
        check(DeskPin.kind(of: apps.appendingPathComponent("appmanifest_367520.acf"), .text) == .steam, "a manifest")
        check(DeskPin.kind(of: container.appendingPathComponent("Documents/Games/Lantern.app"), .app) == .local, "Local Games")
        // On the external drive: its record in LocalGames
        let onDrive = group.appendingPathComponent("LocalGames/Lantern.app")
        check(DeskPin.kind(of: onDrive, .app) == nil, "an app without a record")
        file(onDrive.appendingPathComponent("game.json"), "{}")
        check(DeskPin.kind(of: onDrive, .app) == .local, "a Mac game on the external drive")
        // The drive itself: programs only, by the path's words (nothing is there)
        var there = roots
        there.drives = [.init(library: "one", name: "Games", url: URL(fileURLWithPath: "/private/var/Drive/Games", isDirectory: true)),
                        .init(library: "two", name: "Games 2", url: URL(fileURLWithPath: "/private/var/Other/Games", isDirectory: true))]
        func on(_ path: String, _ file: FileKind) -> DeskPin.Kind? { DeskPin.kind(of: URL(fileURLWithPath: path), file, roots: there) }
        check(there.onDrive(URL(fileURLWithPath: "/var/Drive/Games/A/a.exe"))?.path == "A/a.exe" && there.onDrive(there.drives[0].url)?.path == "" &&
              there.onDrive(URL(fileURLWithPath: "/var/Other/Games/A/a.exe"))?.drive.library == "two" &&
              there.onDrive(URL(fileURLWithPath: "/var/Drive/Games 2/a.exe")) == nil, "a path on the drive, spelled either way")
        check(on("/var/Drive/Games/A/a.exe", .other) == .local && on("/private/var/Drive/Games/B/B.app", .app) == .local, "programs on the drive")
        check(on("/var/Drive/Games/A", .folder) == nil && on("/var/Drive/Games/A/a.txt", .text) == nil, "a folder there, a file")
        check(on("/var/Drive/Games/S/steamapps/common/T/t.exe", .other) == .steam && on("/var/Drive/Games/steamapps/common/T", .folder) == .steam &&
              on("/var/Drive/Games/S/steamapps/appmanifest_5.acf", .text) == .steam, "Steam's games there")
        check(on("/var/Drive/Games/S/steamapps/common", .folder) == nil && on("/var/Drive/Games/S/steamapps/common/T/data", .folder) == nil &&
              on("/var/Drive/Games/A/S/steamapps/common/T/t.exe", .other) == nil, "a library's own folders, one too deep for Steam")
        there.drives[0].away = true
        check(on("/var/Drive/Games/A/a.exe", .other) == nil, "not while it is unplugged")
        check(on("/var/Other/Games/A/a.exe", .other) == .local, "the other drive is there")
        check(DeskPin.kind(of: steam.appendingPathComponent("config/config.vdf"), .text) == nil, "a file is not pinned")

        // A Windows game: its folder, or any .exe in it.
        file(apps.appendingPathComponent("appmanifest_2008510.acf"), "\"AppState\"\n{\n\t\"appid\"\t\t\"2008510\"\n\t\"name\"\t\t\"Windows Game\"\n\t\"installdir\"\t\t\"WinGame\"\n}\n")
        let win = common.appendingPathComponent("WinGame"), exe = win.appendingPathComponent("bin/x64/Launcher.EXE")
        file(exe)
        check(DeskPin.kind(of: win, .folder) == .steam && DeskPin.kind(of: exe, .other) == .steam, "a Windows game's folder and .exe")
        let winPin = try? DeskPin.make(win, .folder, roots: roots)
        check(winPin?.app == 2008510 && winPin == (try? DeskPin.make(exe, .other, roots: roots)), "both make the game's pin")
        check(DeskPin.kind(of: container.appendingPathComponent("Documents/setup.exe"), .other) == nil, "an .exe outside Steam is not pinned")

        // A Windows game of Local Games: its folder in the App Group, once it has a record. A dot in its name is no extension.
        let shifty = group.appendingPathComponent("LocalGames/Mr. Shifty")
        file(shifty.appendingPathComponent("Game/Mr. Shifty.exe")); file(shifty.appendingPathComponent("icon.png"), "icon")
        check(DeskPin.kind(of: shifty, .folder) == .folder, "no record: a folder")
        file(shifty.appendingPathComponent("game.json"), "{}")
        let local = try? DeskPin.make(shifty, .folder, roots: roots)
        check(local == DeskPin(kind: .local, title: "Mr. Shifty", root: .group, path: "LocalGames/Mr. Shifty", app: nil), "a game: \(String(describing: local))")
        check(local?.picture(roots) == Data("icon".utf8), "its program's icon")
        check(DeskPin.kind(of: shifty.appendingPathComponent("Game"), .folder) == .folder, "a folder in it is a folder")
        let lantern = container.appendingPathComponent("Documents/Games/Lantern.app")
        check((try? DeskPin.make(lantern, .app, roots: roots))?.title == "Lantern", "a Mac game's title is without .app")

        // Every way to a game is the same pin, through the container's link too.
        let want = DeskPin(kind: .steam, title: "Hollow Knight", root: .group,
                           path: "Home/Library/Application Support/Steam/steamapps/common/Hollow Knight", app: 367520)
        let linked = container.appendingPathComponent("Library/Application Support/Steam/steamapps/common/Hollow Knight")
        for (url, kind) in [(folder, FileKind.folder), (app, .app), (apps.appendingPathComponent("appmanifest_367520.acf"), .text), (linked, .folder)] {
            check((try? DeskPin.make(url, kind, roots: roots)) == want, "pin from \(url.lastPathComponent)")
        }
        do { _ = try DeskPin.make(common.appendingPathComponent("Copied By Hand"), .folder, roots: roots); check(false, "no manifest: no pin") }
        catch { check(error.localizedDescription.contains("Copied By Hand"), "it says which game: \(error.localizedDescription)") }
        check(DeskPin.steamGame(apps.appendingPathComponent("appmanifest_10.acf")) == nil, "a manifest that leads elsewhere is refused")
        check((try? DeskPin.make(URL(fileURLWithPath: "/usr"), .folder, roots: roots)) == nil, "outside MacShack's folders")

        // Kept, found again, taken off; the containers may have moved since.
        let name = "pins-\(getpid())", defaults = UserDefaults(suiteName: name)!
        let pins = DesktopPins(defaults: defaults)
        check(pins.all.isEmpty, "the desktop starts with no pins")
        pins.add(try! DeskPin.make(steam, .folder, roots: roots))
        check(pins.all[0].url(roots)?.path == steam.path, "a folder's pin leads to it")
        pins.add(want); pins.add(want)
        check(pins.all.count == 2, "a pin once")
        check(pins.pin(at: app, .steam, roots: roots) == want && pins.pin(at: linked, .steam, roots: roots) == want, "found by its app and through the link")
        check(pins.pin(at: apps.appendingPathComponent("appmanifest_367520.acf"), .steam, roots: roots) == want, "found by its manifest")
        check(pins.pin(at: folder.appendingPathComponent("Extras"), .folder, roots: roots) == nil, "a folder in it is not it")
        pins.remove(pins.all[0])
        let again = DesktopPins(defaults: defaults)
        check(again.all == [want], "kept, without the one taken off")
        let moved = FileRoots(container: container, group: base.appendingPathComponent("Moved"))
        check(again.all[0].url(moved)?.path.hasPrefix(base.appendingPathComponent("Moved").path) == true, "follows a moved container")
        defaults.removePersistentDomain(forName: name)

        // A Steam game on an external drive: its pin follows the drive's folder, wherever that is now.
        let disk = base.appendingPathComponent("Disk/Games"), shelf = disk.appendingPathComponent("SteamLibrary/steamapps")
        file(shelf.appendingPathComponent("appmanifest_77.acf"), "\"AppState\"\n{\n\t\"appid\"\t\t\"77\"\n\t\"name\"\t\t\"Big Game\"\n\t\"installdir\"\t\t\"BigGame\"\n}\n")
        let big = shelf.appendingPathComponent("common/BigGame")
        file(big.appendingPathComponent("BigGame.app/Contents/Info.plist")); file(big.appendingPathComponent("big.exe"))
        var plugged = roots
        plugged.drives = [.init(library: "ID-1", name: "Games", url: disk)]
        do { _ = try DeskPin.make(big, .folder, roots: plugged); check(false, "a library Steam doesn't have: no pin") }
        catch { check(error.localizedDescription.contains("Use “SteamLibrary” with Steam"), "it says what to turn on: \(error.localizedDescription)") }
        plugged.drives[0].steam = ["SteamLibrary"]
        let far = DeskPin(kind: .steam, title: "Big Game", root: .group, path: "SteamDrive/ID-1/SteamLibrary/steamapps/common/BigGame", app: 77)
        for (url, kind) in [(big, FileKind.folder), (big.appendingPathComponent("BigGame.app"), .app), (big.appendingPathComponent("big.exe"), .other), (shelf.appendingPathComponent("appmanifest_77.acf"), .text)] {
            check((try? DeskPin.make(url, kind, roots: plugged)) == far, "a pin on the drive from \(url.lastPathComponent)")
        }
        check(far.url(plugged)?.path == big.path && far.trouble(plugged) == nil && far.steamPlace(plugged) == "ID-1/SteamLibrary", "it leads to the drive")
        check(want.drive(plugged) == nil && want.steamPlace(plugged) == nil && want.trouble(plugged) == nil, "a game on this device needs no drive")
        pins.add(far)
        check(pins.pin(at: big.appendingPathComponent("big.exe"), .steam, roots: plugged) == far, "found by its .exe there")
        pins.remove(far)
        plugged.drives[0].url = base.appendingPathComponent("Disk 2/Games"); plugged.drives[0].away = true
        check(far.url(plugged)?.path.contains("Disk 2/Games/SteamLibrary") == true && far.trouble(plugged)?.contains("isn't plugged in") == true, "unplugged")

        // Its picture: Steam's art when the app has no icon.
        check(want.picture(roots) == nil, "no picture yet")
        file(steam.appendingPathComponent("appcache/librarycache/367520/abc/header.jpg"), "header")
        file(steam.appendingPathComponent("appcache/librarycache/367520/def/library_capsule.jpg"), "capsule")
        check(want.picture(roots) == Data("capsule".utf8), "the poster before the header")

        // Placement: the grid, from the top right.
        typealias Cell = PinLayout.Cell
        let work = CGRect(x: 6, y: 38, width: 1000, height: 600), grid = PinLayout.grid(work, compact: false)
        check(grid.cols == 9 && grid.rows == 5, "nine by five: \(grid)")
        check(PinLayout.center(Cell(col: 0, row: 0), work: work, compact: false) == CGPoint(x: 954, y: 94), "the first at the top right")
        check(PinLayout.all(work, compact: true).allSatisfy { work.contains(PinLayout.center($0, work: work, compact: true)) }, "inside the work area")
        check(PinLayout.all(work, compact: false).allSatisfy { PinLayout.at(PinLayout.center($0, work: work, compact: false), work: work, compact: false) == $0 }, "a cell's center is in it")
        check(PinLayout.at(CGPoint(x: -50, y: 9000), work: work, compact: false) == Cell(col: 8, row: 4), "outside: the nearest cell")
        let auto = PinLayout.cells((0..<7).map(String.init), saved: [:], work: work, compact: false)
        check(auto["0"] == Cell(col: 0, row: 0) && auto["4"] == Cell(col: 0, row: 4) && auto["5"] == Cell(col: 1, row: 0), "down the columns")
        let small = CGRect(x: 0, y: 0, width: 220, height: 240)   // two by two
        let tight = PinLayout.cells(["a", "b", "c", "d", "e"], saved: ["b": Cell(col: 8, row: 4), "c": Cell(col: 8, row: 0)], work: small, compact: false)
        check(tight["b"] == Cell(col: 1, row: 1) && tight["c"] == Cell(col: 1, row: 0), "no room there: the nearest free cell")
        check(tight.count == 5 && Set(tight.values).count == 4, "more pins than cells: none is lost")

        // Moving them, each arrangement kept on its own.
        let mover = "pins-move-\(getpid())", kept = UserDefaults(suiteName: mover)!
        let desk = DesktopPins(defaults: kept)
        for n in ["a", "b", "c"] { desk.add(DeskPin(kind: .folder, title: n, root: .group, path: n, app: nil)) }
        let ids = desk.all.map(\.id)
        func at(_ d: DesktopPins, free: Bool = false) -> [CGPoint] { d.points(work: work, compact: false, free: free) }
        let start = at(desk)
        check(at(desk, free: true) == start, "free starts as the grid is")
        check(desk.move(ids[0], to: CGPoint(x: 60, y: 600), work: work, compact: false, free: false), "to an empty cell")
        check(at(desk)[0] == PinLayout.center(Cell(col: 8, row: 4), work: work, compact: false), "snapped to it")
        check(at(desk)[1] == start[1] && at(desk)[2] == start[2], "the others stay")
        let before = at(desk)
        check(!desk.move(ids[0], to: start[1], work: work, compact: false, free: false) && at(desk) == before, "not onto another")
        check(desk.move(ids[1], to: CGPoint(x: 411, y: 277), work: work, compact: false, free: true), "free: anywhere")
        let loose = at(desk, free: true)
        check(abs(loose[1].x - 411) < 0.01 && abs(loose[1].y - 277) < 0.01, "exactly there")
        check(at(desk) == before, "the grid's arrangement is untouched")
        desk.move(ids[2], to: CGPoint(x: 5000, y: -10), work: work, compact: false, free: true)
        check(at(desk, free: true)[2] == CGPoint(x: 954, y: 94), "never off the screen")
        let reopened = DesktopPins(defaults: kept)
        check(at(reopened) == before && abs(at(reopened, free: true)[1].x - 411) < 0.01, "both kept")
        check(reopened.points(work: small, compact: false, free: true).allSatisfy(small.contains) && at(reopened) == before, "a smaller screen changes nothing kept")
        reopened.add(DeskPin(kind: .folder, title: "d", root: .group, path: "d", app: nil))
        check(at(reopened)[3] == start[0], "a new pin: the first free cell")
        check(Set(at(reopened, free: true).map { "\($0)" }).count == 4, "free: a new pin covers none")
        reopened.remove(reopened.all[0])
        reopened.add(DeskPin(kind: .folder, title: "a", root: .group, path: "a", app: nil))
        check(at(reopened).last != before[0], "taken off and pinned again: a new place")
        kept.removePersistentDomain(forName: mover)

        // The controller goes to the nearest pin that way.
        let spread = [CGPoint(x: 900, y: 100), CGPoint(x: 900, y: 300), CGPoint(x: 500, y: 110), CGPoint(x: 100, y: 500)]
        func next(_ i: Int, _ dx: Int, _ dy: Int) -> Int? { PinLayout.next(i, spread, dx: dx, dy: dy) }
        check(next(0, 0, 1) == 1 && next(1, 0, -1) == 0 && next(0, -1, 0) == 2 && next(2, 1, 0) == 0 && next(2, -1, 0) == 3, "to the nearest")
        let pile = [CGPoint(x: 50, y: 50), CGPoint(x: 52, y: 50), CGPoint(x: 50, y: 200)]
        check(PinLayout.next(0, pile, dx: 0, dy: 1) == 1 && PinLayout.next(1, pile, dx: 0, dy: 1) == 2
              && PinLayout.next(1, pile, dx: 0, dy: -1) == 0, "pins on each other are each reached")
        check(next(0, 0, -1) == nil && next(3, 0, 1) == nil && next(0, 1, 0) == nil, "none that way")
        try? fm.removeItem(at: base)
        print("desktop pins ok")
    }
}
