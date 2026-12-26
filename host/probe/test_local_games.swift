// Mac check of Local Games on disk (host/LocalGames.swift): what + takes (one .exe, a game's folder, a .zip, a Mac .app) and
// what it says no to, copies that are stopped, don't fit or change meanwhile, the same game again, and what MacShack Play is
// asked; games on the external drive, whose files nothing here changes. Above all the saves: while a game is deleted, replaced, added again or cleaned up after, another program is ended at
// every single change on the disk, and each change is made to fail. The saves are there every time, and half a game is never
// listed.
//   clang -fobjc-arc -c host/ShackArchive.m -o /tmp/a.o && swiftc -parse-as-library -import-objc-header host/ShackArchive.h \
//     host/{StagedFolder,WindowsProgram,GameChoice,LocalGames}.swift host/probe/test_local_games.swift /tmp/a.o -larchive \
//     -o /tmp/t && /tmp/t
// expect `local games ok` (a minute, with three disk images open). In the simulator, without other disks and programs:
//   xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=26.0 -fobjc-arc -c host/ShackArchive.m -o /tmp/a.o
//   xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios26.0-simulator …as above… && xcrun simctl spawn booted /tmp/t
import Foundation
import zlib

@main struct TestLocalGames {
    static let fm = Foundation.FileManager.default, day = 86400.0, old = Date(timeIntervalSince1970: 1_600_000_000)
    static var base = fm.temporaryDirectory, group = base, staging = base, disks: [URL] = []
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); tidyUp(); exit(1) } }

    /// An argument: the folder to work in, instead of the temporary one.
    static func main() throws {
        let words = CommandLine.arguments
        #if os(macOS)
        if words.count == 6 {       // the other program of steps()
            (Steps.at, Steps.ends) = (Int(words[1])!, words[2] == "ends")
            do { try act(words[3], URL(fileURLWithPath: words[4], isDirectory: true), URL(fileURLWithPath: words[5], isDirectory: true)) } catch {
                // A step that fails is a full disk. Only of "Delete, Keep Saves" is it said that nothing was deleted
                exit(error.localizedDescription.contains("was not deleted") == (words[3] == "delete") ? 0 : 3)
            }
            return
        }
        #endif
        if words.count == 2 { base = URL(fileURLWithPath: words[1], isDirectory: true) }
        base.appendPathComponent("local-games-\(UUID().uuidString)", isDirectory: true)
        (group, staging) = (url("Group"), url("Documents/Staging"))
        try looking(); try adding(); try zips(); try macs(); try stops(); try again(); try secondDownloads(); try broughtAlong(); try chosen(); try queries(); try onDrive()
        #if os(macOS)
        try otherDisks(); try steps()
        #endif
        tidyUp()
        print("local games ok")
    }
    static func tidyUp() {
        #if os(macOS)
        for disk in disks { run("/usr/sbin/diskutil", "eject", "force", disk.path) }
        #endif
        for path in (try? fm.subpathsOfDirectory(atPath: base.path)) ?? [] { lchflags(base.path + "/" + path, 0) }
        try? fm.removeItem(at: base)
    }

    // MARK: what was picked

    static func looking() throws {
        let engine = url("Group/Windows/engine")
        for dll in ["arm64ec-windows/KERNEL32.dll", "arm64ec-windows/d3d11.dll", "i386-windows/ddraw.dll"] { write("Group/Windows/engine/" + dll) }
        func look(_ path: String, _ tapped: String? = nil, chosen: GameChoice.Program? = nil, engine: URL? = engine) -> LocalGames.Found {
            LocalGames.look(at: url(path), engine: engine, tapped: tapped, chosen: chosen)
        }
        func says(_ path: String, _ words: String) {
            guard case .nothing(let why) = look(path) else { return check(false, "\(path): \(look(path))") }
            check(why == words, "\(path): \(why)")
        }
        let own = "Open the game's own folder, then tap Open."
        for place in ["File Provider Storage", "com~apple~CloudDocs", "Downloads"] {
            write("places/\(place)/Racer.exe", exe())
            says("places/\(place)", own)
        }
        // iCloud Drive's own two, with a program somewhere in them; right there, it may be the game
        for place in ["Documents", "Desktop"] {
            write("places/\(place)/Letters/1.docx"); write("places/\(place)/Old PC/tools/ping.exe", exe())
            says("places/\(place)", own)
            write("places/Mac/\(place)/Racer.app/Contents/Info.plist"); write("places/PC/\(place)/RACER.EXE", exe()); write("places/PC/\(place)/a.dll")
            check(look("places/Mac/\(place)") == .games([mac("Racer.app")]) && look("places/PC/\(place)") == .games([exe("RACER.EXE")]), "a game lies in \(place)")
        }
        #if !os(macOS)
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        check(LocalGames.look(at: documents, engine: nil, tapped: nil) == .nothing(own), "MacShack's own folder")
        #endif

        // One .exe, by what its file says
        write("one/Racer.exe", exe(imports: ["KERNEL32.dll", "D3D11.dll"]))
        check(look("one/Racer.exe") == .games([exe("Racer.exe")]), "all it needs is in the engine")
        write("one/Unity.exe", exe(imports: ["UnityPlayer.dll"]))
        check(look("one/Unity.exe") == .needsFiles(exe("Unity.exe"), .beside("UnityPlayer.dll")), "Unity's player")
        check(look("one/Unity.exe", engine: nil) == .needsFiles(exe("Unity.exe"), .beside("UnityPlayer.dll")), "also before Windows games are set up")
        write("one/Old.exe", exe(0x14C, imports: ["ddraw.dll", "MFC42.DLL"]))
        check(look("one/Old.exe", engine: nil) == .games([exe("Old.exe")]), "then nothing is said of a file that the engine may have")
        check(look("one/Old.exe") == .needsFiles(exe("Old.exe"), .inWindows("MFC42.DLL")), "the engine's files for its processor, and one of Windows' own")
        write("one/Setup.exe", installer)
        check(look("one/Setup.exe") == .installer(exe("Setup.exe")), "an installer")
        for (name, data, words) in [
            ("Net.exe", exe(dotNet: true), "“Net.exe” needs .NET Framework, which MacShack's Windows engine doesn't have. It can't run here."),
            ("Arm.exe", exe(0xAA64), "“Arm.exe” is not for PCs with an Intel or AMD processor. Get the game's x64 version."),
            ("Win3.exe", windows3, "“Win3.exe” is a 16-bit Windows program, which MacShack's Windows engine can't run."),
            ("Text.exe", Data("Hello".utf8), "“Text.exe” is not a Windows program."),
            ("Half.exe", exe(size: 60_000).prefix(20_000), "“Half.exe” is damaged, or its download stopped. Get it again, then add it."),
            ("Read me.txt", Data("Hello".utf8), "MacShack adds a Windows .exe, a Mac .app, a .zip or a game's folder."),
        ] {
            write("one/" + name, data)
            says("one/" + name, words)
        }

        // A folder
        write("Dash/bin/Dash.exe", exe(imports: ["SDL2.dll"]))
        check(look("Dash") == .needsFiles(exe("bin/Dash.exe"), .beside("SDL2.dll")), "a file that is not beside it")
        write("Dash/bin/sdl2.dll")
        write("Dash/DASH.EXE", windows3)
        check(look("Dash") == .games([exe("bin/Dash.exe")]), "there it is, in small letters. A program for Windows 3 does not count")
        write("Dash/bin/Editor.exe", exe())
        check(look("Dash", "editor.exe") == .games([exe("bin/Editor.exe")]), "the one picked before is the game")
        check(look("Dash", "Other.exe") == .games([exe("bin/Dash.exe")]), "when it is in there")
        for i in 1...2 { write("Two/Game \(i)/Racer.exe", exe()); write("Two/Game \(i)/\(i).dat") }
        check(look("Two", "Racer.exe") == .games([exe("Game 1/Racer.exe"), exe("Game 2/Racer.exe")]), "two of that name: ask")
        // The one chosen of several is looked at as if it were alone
        write("Pack/Lamp/Lamp.exe", exe()); write("Pack/Owl/Owl.exe", exe(imports: ["UnityPlayer.dll"])); write("Pack/Rat/Setup Rat.exe", installer)
        write("Pack/Net/Net.exe", exe(dotNet: true))
        guard case .games(let pack) = look("Pack"), pack.count == 4 else { return check(false, "four in one folder: \(look("Pack"))") }
        for (path, found) in ["Lamp/Lamp.exe": .games([exe("Lamp/Lamp.exe")]), "Owl/Owl.exe": .needsFiles(exe("Owl/Owl.exe"), .beside("UnityPlayer.dll")),
                              "Rat/Setup Rat.exe": .installer(exe("Rat/Setup Rat.exe")),
                              "Net/Net.exe": .nothing("“Net.exe” needs .NET Framework, which MacShack's Windows engine doesn't have. It can't run here.")] as [String: LocalGames.Found] {
            check(pack.contains(exe(path)) && look("Pack", chosen: exe(path)) == found, "\(path): \(look("Pack", chosen: exe(path)))")
        }
        write("Both/Racer.exe", exe()); write("Both/Racer.app/Contents/Info.plist")
        check(look("Both") == .games([mac("Racer.app"), exe("Racer.exe")]) && look("Both/Racer.app") == .games([mac("Racer.app")]), "a Mac app")
        check(look("Both", chosen: mac("Racer.app")) == .games([mac("Racer.app")]), "the Mac app of the two")
        write("Deep/" + String(repeating: "a/", count: 60) + "Racer.exe", exe()); write("Deep/Dash.exe", exe())
        check(look("Deep") == .games([exe("Dash.exe")]), "not searched at any depth")
        for i in 1...30 { write("Shelf/Game \(i)/Racer \(i).exe", exe()) }
        says("Shelf", own)
        write("Photos/1.jpg"); write("Phone.app/Info.plist"); write("Win3/Win3.exe", windows3)
        says("Photos", "There is no Windows program (.exe) or Mac app (.app) in “Photos”.")
        says("Phone.app", "There is no Windows program (.exe) or Mac app (.app) in “Phone.app”.")
        says("Win3", "“Win3.exe” is a 16-bit Windows program, which MacShack's Windows engine can't run.")
        write("Packed/Dash.zip"); write("Packed/read me.txt"); write("Packed 2/Dash.7z")
        says("Packed", "There is no Windows program (.exe) or Mac app (.app) in “Packed”, only “Dash.zip”. Pick that one instead.")
        says("Packed 2", "There is no Windows program (.exe) or Mac app (.app) in “Packed 2”, only “Dash.7z”. Unpack that first, then add its folder.")
        write("Shut/Shut.exe", exe()); write("Shut/data/a")
        chmod(url("Shut/data").path, 0)
        says("Shut", "“data” could not be read or copied: Permission denied.")
        chmod(url("Shut/data").path, 0o755)

        // Unpacked by an app that takes the "\" of an old Windows .zip for part of a name, or of the names in its folders
        for file in ["Late/Racer\\Racer.exe", "Late 2/Racer.exe", "Late 3/Lamp\\Lamp.exe", "Late 3/Owl\\Owl.exe", "Mix/Lamp/Lamp.exe", "Mix/Owl\\Owl.exe"] { write("old/" + file, exe()) }
        for file in ["Late/Racer\\data\\a", "Late 2/data\\a", "Mac/a\\b"] { write("old/" + file) }
        write("old/Mac/Racer.app/Contents/Info.plist")
        for folder in ["Late", "Late 2", "Late 3"] { says("old/" + folder, "“\(folder)” was unpacked with broken names. Add the .zip itself instead.") }
        check(look("old/Mix", chosen: exe("Lamp/Lamp.exe")) == .games([exe("Lamp/Lamp.exe")]) && look("old/Mac") == .games([mac("Racer.app")]), "what has nothing to do with it")
        guard case .games(let mix) = look("old/Mix"), mix.count == 2, case .nothing = look("old/Mix", chosen: exe("Owl\\Owl.exe")) else { return check(false, "one of two: \(look("old/Mix"))") }

        // A DOS game: all that Windows could start is its DOSBox, which is empty without what the game's shortcut tells it
        func dos(_ folder: String, _ dosBox: String, _ files: String...) {
            write("dos/\(folder)/\(dosBox)", exe())
            for file in files { write("dos/\(folder)/\(file)", file.hasSuffix(".EXE") ? windows3 : Data()) }
        }
        dos("Hopper 3D", "DOSBOX/DOSBox.exe", "DOSBOX/SDL.dll", "DOSBOX/dosbox.conf", "HOPPER.EXE", "SETUP.EXE", "dosbox_hopper.conf")
        dos("Sky", "ScummVM/scummvm.exe", "ScummVM/SDL2.dll", "sky.dsk", "sky.ini")
        dos("Captain Kite", "dosbox.exe", "SDL.dll", "base/KITE.EXE", "base/kite.conf")
        dos("Shelf/Hopper", "DOSBOX/DOSBox.exe", "HOPPER.EXE"); dos("Shelf/Owl", "Owl.exe", "a.dll")
        for (path, needs) in ["Hopper 3D": "DOSBox", "Sky": "ScummVM", "Captain Kite": "DOSBox"] {
            says("dos/" + path, "“\(path)” needs \(needs), which MacShack can't set up yet.")
        }
        let hopper = exe("Hopper/DOSBOX/DOSBox.exe")
        check(look("dos/Shelf") == .games([hopper, exe("Owl/Owl.exe")])
            && look("dos/Shelf", chosen: hopper) == .nothing("“Hopper” needs DOSBox, which MacShack can't set up yet."), "one of several: \(look("dos/Shelf"))")
        zip("dos/Sky.zip", ["Sky/ScummVM/scummvm.exe": Data(), "Sky/sky.dsk": Data()])
        says("dos/Sky.zip", "“Sky” needs ScummVM, which MacShack can't set up yet.")
        // Not a game with its own program, nor DOSBox itself, nor one that has its settings with it
        dos("Bonus", "Bonus.exe", "a.dll", "classic/HOPPER.EXE"); dos("Bonus/classic", "DOSBOX/DOSBox.exe", "HOPPER.EXE")
        dos("DOSBox-0.74-3", "DOSBox.exe", "SDL.dll", "Video Codec/a.dll"); dos("In/DOSBox-0.74-3", "DOSBox.exe", "SDL.dll")
        dos("Set Up", "DOSBox.exe", "SDL.dll", "dosbox.conf", "GAME/KITE.EXE")
        for (path, program) in ["Bonus": "Bonus.exe", "DOSBox-0.74-3": "DOSBox.exe", "In": "DOSBox-0.74-3/DOSBox.exe", "Set Up": "DOSBox.exe"] {
            check(look("dos/" + path) == .games([exe(program)]), "\(path): \(look("dos/" + path))")
        }

        // A .zip: only the names are known
        zip("list/Dash 1.2.zip", ["Dash/Dash.exe": exe(dotNet: true), "Dash/a.dll": Data()])
        check(look("list/Dash 1.2.zip") == .games([exe("Dash/Dash.exe")]), "a .zip")
        zip("list/Two.zip", ["Lamp/Lamp.exe": exe(), "Owl/Owl.exe": exe()])
        check(look("list/Two.zip", chosen: exe("Owl/Owl.exe")) == .games([exe("Owl/Owl.exe")]), "the one chosen of a .zip's")
        zip("list/Shelf.zip", Dictionary(uniqueKeysWithValues: (1...30).map { ("Game \($0)/Racer \($0).exe", Data()) }))
        zip("list/Again.zip", ["Dash.zip": Data(), "read me.txt": Data()])
        zip("list/Pictures.zip", ["1.png": Data()])
        write("list/Broken.zip", Data("PK".utf8))
        says("list/Shelf.zip", "“Shelf.zip” holds many games. Unpack it, then add the folder of one.")
        says("list/Again.zip", "There is no Windows program (.exe) or Mac app (.app) in “Again.zip”, only “Dash.zip”. "
             + "Unpack that first, then add its folder.")
        says("list/Pictures.zip", "There is no Windows program (.exe) or Mac app (.app) in “Pictures.zip”.")
        says("list/Broken.zip", "“Broken.zip” is damaged or not a .zip file: download it again, or unpack it on a computer and add the folder.")
    }

    // MARK: adding

    static func adding() throws {
        write("in/Tiny Town v1.2.exe", exe(icon: true))
        var game = try add("in/Tiny Town v1.2.exe")
        check(LocalGames.name(of: game) == "Tiny Town" && files(game) == ["Tiny Town v1.2.exe"], "one .exe: \(files(game))")
        check(LocalGames.windows(at: game)?.exe == "Game/Tiny Town v1.2.exe" && LocalGames.windows(at: game)?.alone == true, "its record")
        check(read(game, "icon.png")?.starts(with: [0x89, 0x50]) == true, "its icon")

        // A folder, with what a Mac or a disk image leaves in it, links, and files that can't be written or come from tomorrow
        let top = "in/Dome Keeper", path = url(top).path
        write(top + "/domekeeper.exe", exe())
        for file in ["domekeeper.pck", ".settings/a", "logs/", "データ/é.txt", ".DS_Store", "データ/._é.txt", "__MACOSX/a", "locked", "readonly"] {
            write(top + "/" + file)
        }
        for (link, to) in ["Applications": "/Applications", "now": "データ/é.txt", "データ/up": "../domekeeper.pck", "out": "../secret",
                           "データ/far": "../../secret", "sly": "now/../../secret", "データ/\u{301}root": "/\u{301}etc"] {
            symlink(to, path + "/" + link)
        }
        write(top + "/tomorrow", date: Date(timeIntervalSinceNow: day))
        chmod(path + "/readonly", 0o444)
        chflags(path + "/locked", UInt32(UF_IMMUTABLE))
        mkfifo(path + "/pipe", 0o600)
        game = try add(top)
        let all = [".settings/a", "domekeeper.exe", "domekeeper.pck", "locked", "logs/", "now", "readonly", "tomorrow", "データ/up", "データ/é.txt"]
        check(files(game) == all, "a folder: \(files(game))")
        check(LocalGames.name(of: game) == "Dome Keeper" && LocalGames.windows(at: game)?.alone == false, "called as the folder")
        for file in ["locked", "readonly"] {
            let written: ()? = try? ("new" as NSString).write(toFile: game.path + "/Game/" + file, atomically: false, encoding: 4)
            check(written != nil, "\(file): the game can write it")
        }
        let name = try fm.contentsOfDirectory(atPath: game.path + "/Game/データ").first { $0.hasSuffix(".txt") }!
        check(Array(name.utf8) == Array("é.txt".precomposedStringWithCanonicalMapping.utf8), "letters in one piece, as Windows writes them")
        let isLeftOut = { (at: URL) in try URL(fileURLWithPath: at.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup }
        check(try isLeftOut(game.appendingPathComponent("Game")) == true && isLeftOut(game) == false, "backups: without the files, with the rest")

        // Folders around the game go, but not what lies beside its folder. Of several games only the chosen one comes
        write("in/Outer/Inner/Racer.exe", exe()); write("in/Outer/Inner/data/a")
        check(files(try add("in/Outer")) == ["Racer.exe", "data/a"], "nothing but folders around it")
        write("in/Engine/bin/Hopper.exe", exe()); write("in/Engine/data/a"); write("in/Engine/read me.txt")
        check(LocalGames.windows(at: try add("in/Engine"))?.exe == "Game/bin/Hopper.exe", "a program further down in its game")
        for name in ["Cave Run", "Hero Quest"] { write("in/Games/\(name)/\(name).exe", exe()); write("in/Games/\(name)/a.dll") }
        write("in/Games/list.txt")
        game = try add("in/Games", exe("Hero Quest/Hero Quest.exe"))
        check(LocalGames.name(of: game) == "Hero Quest" && files(game) == ["Hero Quest.exe", "a.dll"], "one of two games: \(files(game))")
        write("in/Twins/Solo/Solo.exe", exe()); write("in/Twins/Duo/Duo.exe", exe()); write("in/Twins/shared/a")
        check(files(try add("in/Twins", exe("Duo/Duo.exe"))).count == 3, "two that may need what lies beside their folders")

        // "Add Anyway": the very program that look named
        write("in/Mapper/tool/Mapper.exe", exe(imports: ["UnityPlayer.dll"])); write("in/Mapper/a")
        guard case .needsFiles(let mapper, _) = LocalGames.look(at: url("in/Mapper"), engine: url("Group/Windows/engine"), tapped: nil) else { return check(false, "it needs a file") }
        check(LocalGames.windows(at: try add("in/Mapper", mapper))?.exe == "Game/tool/Mapper.exe", "Add Anyway")
        write("in/Photos/1.jpg"); write("in/Net/Net.exe", exe(dotNet: true)); write("in/Net/a")
        for (folder, words) in ["Photos": "There is no Windows program", "Net": "needs .NET Framework"] {
            fails(words, folder) {
                _ = try add(url("in/" + folder), exe(folder + ".exe")) { _, _ in check(false, "\(folder): refused before the copy"); return true }
            }
        }

        // Names: legal, never hidden, never a Mac app's, never a place's
        for (picked, file, name) in [("Mr. Shifty", "/a.exe", "Mr. Shifty"), ("Documents", "/Owl.exe", "Owl"), ("Desktop", "/Lamp.exe", "Lamp"), ("Foo.app v1.2", "/Foo.exe", "Foo"), (".hidden.exe", "", "hidden"),
                                     ("東方紅魔郷", "/th06.exe", "東方紅魔郷"), ("می\u{200C}خواهم", "/a.exe", "می\u{200C}خواهم"), ("100% & #1 + \"Fun\"", "/a.exe", "100% & #1 + Fun")] {
            write("names/" + picked + file, exe())
            let made = LocalGames.name(of: try add("names/" + picked))
            check(made == name, "\(picked) is called \(made)")
        }
        check(LocalGames.name(of: URL(fileURLWithPath: "/Vol. 2.5.app")) == "Vol. 2.5", "a Mac game's")
        check(Set(LocalGames.list(group).keys.map(LocalGames.name)) == ["Tiny Town", "Dome Keeper", "Outer", "Engine", "Hero Quest", "Twins", "Mapper",
            "Mr. Shifty", "Owl", "Lamp", "Foo", "hidden", "東方紅魔郷", "می\u{200C}خواهم", "100% & #1 + Fun"], "all of them are listed: \(LocalGames.list(group).keys)")
    }

    static func zips() throws {
        zip("zips/cave-run-1.3-win.zip", ["cave-run/Cave Run.exe": exe(icon: true), "cave-run/saves/": Data(), "cave-run/data/map.txt": Data()],
            links: ["cave-run/now": "data", "cave-run/up": "../pfx"], date: Date(timeIntervalSinceNow: 1.5 * day))
        var game = try add("zips/cave-run-1.3-win.zip")
        check(LocalGames.name(of: game) == "cave run" && files(game) == ["Cave Run.exe", "data/map.txt", "now", "saves/"], "one top folder: \(files(game))")
        check(LocalGames.windows(at: game)?.exe == "Game/Cave Run.exe" && read(game, "icon.png") != nil, "its record and its icon")
        zip("zips/Loose.zip", ["Loose.exe": exe(), "read me.txt": Data(), "__MACOSX/._Loose.exe": Data(), ".DS_Store": Data()])
        game = try add("zips/Loose.zip")
        check(files(game) == ["Loose.exe", "read me.txt"] && LocalGames.windows(at: game)?.alone == false, "loose files: \(files(game))")
        zip("zips/Old.zip", ["Old\\Old.exe": exe(), "Old\\data\\a": Data()])
        check(files(try add("zips/Old.zip")) == ["Old.exe", "data/a"], "one with Windows' own signs between folders")
        zip("zips/Alone.zip", ["Alone.exe": exe()])
        check(LocalGames.windows(at: try add("zips/Alone.zip"))?.alone == true, "nothing but an .exe")

        // What a program needs shows only when it is out. The engine cuts its path off at 511 bytes
        zip("zips/Net.zip", ["Net.exe": exe(dotNet: true)])
        zip("zips/Setup.zip", ["Setup.exe": installer])
        zip("zips/Again.zip", ["Dash.rar": Data()])
        zip("zips/Long.zip", [(1...5).map { "\($0)" + String(repeating: "長", count: 33) + "/" }.joined() + "Long.exe": exe(), "a": Data()])
        for (file, words) in ["Net": "“Net.exe” needs .NET Framework, which", "Again": "in “Again.zip”, only “Dash.rar”",
                              "Setup": "“Setup.exe” looks like an installer. MacShack can't run installers yet.",
                              "Long": "The folders around “Long.exe” have too long names"] {
            fails(words, file) { _ = try add("zips/\(file).zip", file == "Long" ? nil : exe(file + ".exe")) }
            check(!fm.fileExists(atPath: folder(file).path), "\(file): nothing stays")
        }
    }

    // MARK: Mac games

    static func macs() throws {
        func app(_ path: String) {
            for file in ["Info.plist", "MacOS/run", "Frameworks/F/Versions/A/F"] { write(path + "/Contents/" + file) }
            symlink("A", url(path).path + "/Contents/Frameworks/F/Versions/Current")
        }
        app("mac/Dash.app")
        check(try add("mac/Dash.app").path == staging.path + "/Dash.app", "an app")
        check(files(staging, "Dash.app").contains("Contents/Frameworks/F/Versions/Current"), "with its links: \(files(staging, "Dash.app"))")
        fails("“Dash” is already in MacShack's Staging folder", "again") { _ = try add("mac/Dash.app") }
        // Only text, pictures and links beside it: none of the game's data. Another app never is
        for file in ["Read me.txt", "LICENSE", "cover.png"] { write("mac/Racer/" + file) }
        app("mac/Racer/Racer.app"); app("mac/Racer/Uninstall Racer.app"); symlink("/Applications", url("mac/Racer").path + "/Applications")
        check(try add("mac/Racer").path == staging.path + "/Racer.app", "an app with notes beside it")
        // Data beside it: the whole folder, as if the player had put it there
        app("mac/Hero v2/Hero.app"); app("mac/Hero v2/Editor.app"); write("mac/Hero v2/data/a"); write("mac/Hero v2/Read me.txt")
        let hero = try add("mac/Hero v2", mac("Hero.app")), whole = hero.deletingLastPathComponent()
        // A listing spells the temporary folder, and an app's own on iOS, /private/var for /var
        func real(_ url: URL?) -> String? { url?.resolvingSymlinksInPath().path }
        check(real(StagedFolder.game(in: whole)) == real(hero) && whole.path == staging.path + "/Hero", "an app with its data: \(hero.path)")
        check(files(whole, "").filter { !$0.hasPrefix("Hero.app/") } == ["Read me.txt", "data/a"], "all of it, without the other app: \(files(whole, ""))")
        check(try StagedFolder.unpack(hero, staging: staging, games: url("Documents/Games")).path == staging.path + "/Hero.app", "Prepare takes it")
        // A .zip, and GOG's app with the game's own in it
        zip("mac/Wide-mac.zip", ["Wide/Wide.app/Contents/Info.plist": Data(), "Wide/Wide.app/Contents/MacOS/Wide": Data(), "Wide/version": Data()])
        check(try add("mac/Wide-mac.zip").path == staging.path + "/Wide.app", "a .zip")
        app("mac/Titan GOG.app"); app("mac/Titan GOG.app/Contents/Resources/game/Titan.app")
        let titan = staging.appendingPathComponent("Titan GOG.app/Contents/Resources/game/Titan.app")
        check(try real(add("mac/Titan GOG.app")) == real(titan), "GOG's app")
        // One that is there already
        write("Documents/Games/Taken.app/Contents/Info.plist")
        app("mac/Taken.app"); app("mac/Taken GOG.app"); app("mac/Taken GOG.app/Contents/Resources/game/Taken.app")
        for (picked, clash) in [("Taken.app", .ask), ("Taken.app", .replace), ("Taken GOG.app", .keepBoth)] as [(String, LocalGames.Clash)] {
            fails("“Taken” is already in Local Games. Delete it there to add it again; its saves stay.", picked) {
                _ = try add(url("mac/" + picked), mac(picked), clash) { _, _ in check(false, "\(picked): refused before the copy"); return true }
            }
        }
        check(LocalGames.list(group).keys.allSatisfy { $0.pathExtension != "app" }, "none of them is a Windows game")
    }

    // MARK: stops and leftovers

    static func stops() throws {
        write("in/Stop/Stop.exe", exe()); write("in/Stop/big", Data(count: 3 << 20))
        zip("zips/Stop.zip", ["Stop.exe": exe(), "big": Data(count: 30 << 20)])
        for (path, from) in [("in/Stop", 0), ("zips/Stop.zip", 0), ("zips/Stop.zip", 1)] as [(String, Int64)] { cancel(path, from) }
        (Steps.count, Steps.at) = (0, 4)
        fails("There is not enough free space left.", "the disk is full at the second file") { _ = try add(url("in/Stop"), exe("Stop.exe")) { _, _ in true } }
        check(Steps.count > 4 && !fm.fileExists(atPath: folder("Stop").path), "nothing stays")
        Steps.at = 0
        // A file that its cloud app is still bringing; here, one that somebody else is writing. MacShack asks on meanwhile
        #if os(macOS)
        write("in/cloud")
        let writes = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0), file = url("in/cloud")
        DispatchQueue.global().async { NSFileCoordinator().coordinate(writingItemAt: file, error: nil) { _ in writes.signal(); done.wait() } }
        writes.wait()
        var asked = 0
        do { try LocalGames.fetch(file.path) { asked += 1; return asked < 3 }; check(false, "a wait that is stopped") } catch {
            check(error is CancellationError && asked >= 3, "a wait that is stopped: \(error)")
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { done.signal() }
        try LocalGames.fetch(file.path) { asked += 1; return true }
        check(asked > 3, "one that ends")
        #endif
        try changing()
        // MacShack was ended: copies on their way in, files without a record. A record that can't be read is a newer MacShack's
        for path in [".incoming/1/Game/a", "Half/Game/a", "Half/pfx/drive_c/save", "Half/Kept/save", "Half/icon.png", "Crumbs/Game/a", "Newer/Game/save"] {
            write("Group/LocalGames/" + path)
        }
        write("Group/LocalGames/Newer/game.json", Data("{\"version\":2}".utf8))
        chflags(folder("Crumbs/Game/a").path, UInt32(UF_IMMUTABLE))
        let before = LocalGames.list(group)
        check(before.keys.allSatisfy { !["Half", "Crumbs", "Newer", ".incoming"].contains(LocalGames.name(of: $0)) }, "none of them is a game")
        LocalGames.cleanUp(group)
        check(files(folder("Half"), "") == ["Kept/save", "pfx/drive_c/save"], "saves stay: \(files(folder("Half"), ""))")
        check(!fm.fileExists(atPath: folder("Crumbs").path) && incoming() == [], "the rest goes")
        check(read(folder("Newer"), "Game/save") != nil && LocalGames.list(group) == before, "the games stay")
    }
    /// Cancel once `from` bytes are there: no game, nothing left, the original as it was.
    static func cancel(_ path: String, _ from: Int64) {
        let before = state(url(path))
        var last: (Int64, Int64) = (0, 0)
        do { _ = try add(url(path), exe("Stop.exe")) { last = ($0, $1); return $0 < from }; check(false, "\(path): Cancel ends it") } catch {
            check(error is CancellationError, "\(path): \(error)")
        }
        check(from <= 1 || last.0 < last.1 && Steps.copied != 0, "\(path): in the middle of a file, \(last)")
        check(!fm.fileExists(atPath: folder("Stop").path) && incoming() == [] && state(url(path)) == before, "\(path): nothing stays")
    }

    /// Files, or another app, is still writing what was picked: some of it would come in cut off, or not at all.
    static func changing() throws {
        func changes(_ what: String, in path: String = "in/Late", from: Int64 = 0, _ change: @escaping (String) -> Void) {
            write("in/Late/Late.exe", exe()); write("in/Late/big", Data(count: 3 << 20)); write("in/Late/data/a")
            zip("zips/Late.zip", ["Late.exe": exe(), "big": Data(count: 30 << 20)])
            var isDone = false
            fails("“Late” changed while it was copied. Add it again when all of it is there.", "\(path): \(what)") {
                _ = try add(url(path), exe("Late.exe")) { done, _ in
                    if !isDone, done >= from { isDone = true; change(url(path).path) }
                    return true
                }
            }
            check(isDone && !fm.fileExists(atPath: folder("Late").path), "\(path): \(what), not added")
            try? fm.removeItem(at: url("in/Late"))
        }
        changes("a file is cut off") { truncate($0 + "/big", 10) }
        changes("it grows") { truncate($0 + "/big", 4 << 20) }
        changes("it is written over") { write(at: $0 + "/big", Data(repeating: 1, count: 3 << 20), date: nil) }
        changes("one more comes") { write(at: $0 + "/data/b", Data(), date: old) }
        changes("one goes") { unlink($0 + "/data/a"); unlink($0 + "/big") }
        changes("another .zip takes its place", in: "zips/Late.zip", from: 1) { write(at: $0, Data(count: 1 << 20), date: old) }
        changes("a .zip is cut off, and can't be unpacked any more", in: "zips/Late.zip") { truncate($0, 4 << 20) }
        changes("a .zip gets another date", in: "zips/Late.zip", from: 1) { utimes($0, nil) }
        // What does not come along may change, and so may a folder's own date
        for name in ["Late", "Other"] { write("in/Shelf 2/\(name)/\(name).exe", exe()); write("in/Shelf 2/\(name)/a.dll") }
        let late = try add(url("in/Shelf 2"), exe("Late/Late.exe")) { _, _ in
            write("in/Shelf 2/Other/b"); write("in/Shelf 2/Late/.DS_Store"); write("in/Shelf 2/Late/new/")
            return true
        }
        check(files(late) == ["Late.exe", "a.dll"], "another game's files: \(files(late))")
        try LocalGames.delete(late, saves: true)
        #if os(macOS)
        // Its cloud app knew the size and the date only roughly until it had fetched the file
        write("in/Cloudy/Cloudy.exe", exe())
        for file in ["a", "b"] { write("in/Cloudy/" + file); Cloud.away.insert(url("in/Cloudy/" + file).path) }
        let cloud = Cloud.away.map(Cloud.init)
        cloud.forEach(NSFileCoordinator.addFilePresenter)
        let cloudy = try add(url("in/Cloudy"), exe("Cloudy.exe")) { _, _ in true }
        check(Cloud.away.isEmpty && ["a", "b"].allSatisfy { read(cloudy, "Game/" + $0) == Cloud.whole }, "fetched, and no false alarm: \(files(cloudy)), \(Cloud.away)")
        cloud.forEach(NSFileCoordinator.removeFilePresenter)
        try LocalGames.delete(cloudy, saves: true)
        #endif
    }

    // MARK: the same game again

    /// Version 1 is a folder from a PC, with saves in it, 2 a .zip dated tomorrow with later ones, 3 one that has a folder where
    /// the player has a save.
    static func versions() {
        for (file, text) in ["version.txt": "1", "config.ini": "shipped", "old.pak": "", "Audio/SE/save.wav": "", "www/save/file1.rpgsave": "1, from the PC",
                             "www/save/file2.rpgsave": "2 of version 1", "www/save/file3.rpgsave": "3 of version 1"] { write("v1/Racer/" + file, Data(text.utf8)) }
        write("v1/Racer/Racer.exe", exe())
        let texts = ["version.txt": "2", "Config.ini": "shipped", "save/": "", "new.pak": "", "www/Save/File1.rpgsave": "1, from the PC, later",
                     "www/Save/File2.rpgsave": "2 of version 2"].mapValues { Data($0.utf8) }
        zip("v2/Racer.zip", texts.merging(["Racer.exe": exe()]) { $1 }, date: Date(timeIntervalSinceNow: 1.5 * day))
        zip("v3/Racer.zip", ["Racer.exe": exe(), "slot 1.sav/a": Data()])
    }
    /// What the game wrote here; and the saves that a version brought along, or the one before it: 1 was played on.
    static let saves = ["Game/slot 1.sav": "beside it", "Game/config.ini": "its own, changed", "Game/Save/データ/2.sav": "in a new folder",
                        "Game/www/save/file1.rpgsave": "1, played on here", "Game/copied.sav": "with an old date", "Game/mod.dll": "a mod",
                        "pfx/drive_c/users/steamuser/3.sav": "on C:"]
    static func brought(_ version: String) -> [String: String] {
        ["Game/www/save/file2.rpgsave": "2 of version \(version)", "Game/www/save/file3.rpgsave": "3 of version 1"]
    }
    static func play(_ game: URL) {
        for (path, text) in saves { write(at: game.path + "/" + path, Data(text.utf8), date: path.contains("copied") ? old : nil) }
        for path in ["Game/Racer.exe", "log.txt"] { write(at: game.path + "/" + path, Data("changed".utf8), date: nil) }
    }
    /// What is in a game's files. By lowercase paths: to Windows Save and save are one name, and two of them one too many.
    static func texts(_ game: URL) -> [String: String] {
        Dictionary(files(game, "").map { ($0.lowercased(), String(decoding: read(game, $0) ?? Data(), as: UTF8.self)) }) { "twice: \($0), \($1)" }
    }
    static func hasSaves(_ game: URL) -> Bool {
        let all = texts(game), brought = brought(all["game/version.txt"] ?? "")
        return saves.merging(brought) { $1 }.allSatisfy { all[$0.key.lowercased()] == $0.value }
    }
    /// All that is left of a game after Delete, Keep Saves.
    static func kept(_ version: String) -> [String: String] {
        func into(_ kind: String, _ files: [String: String]) -> [(String, String)] {
            files.map { ($0.replacingOccurrences(of: "Game/", with: "Kept/\(kind)/").lowercased(), $1) }
        }
        return Dictionary(uniqueKeysWithValues: into("written", saves) + into("brought", brought(version)))
    }

    static func again() throws {
        versions()
        let game = try add("v1/Racer")
        play(game)
        write("in/RACER.exe", exe())
        func taken(savesOnly: Bool) throws {
            do { _ = try add("in/RACER.exe"); check(false, "the name is taken") } catch let taken as LocalGames.Taken {
                check(taken.game == game && taken.savesOnly == savesOnly, "by \(taken)")
            }
        }
        try taken(savesOnly: false)

        // Replaced: the new files, and the saves
        check(try add("v2/Racer.zip", .replace) == game && texts(game)["game/version.txt"] == "2", "the new files")
        check(["old.pak", "audio/se/save.wav"].allSatisfy { texts(game)["game/" + $0] == nil }, "without the old ones: \(files(game, ""))")
        check(hasSaves(game) && files(game, "Kept") == [], "the saves: \(files(game, ""))")
        check(read(game, "Game/Racer.exe") == exe(), "a program that both have is the new version's, also when the old one was changed")
        let before = files(game, "")
        fails("“slot 1.sav” could not be read or copied", "a version that can't take the saves") { _ = try add("v3/Racer.zip", .replace) }
        check(LocalGames.list(group)[game] != nil && files(game, "") == before, "then all is as it was")
        (Steps.count, Steps.at) = (0, 6)
        fails("“Racer” was not deleted: keeping its saves needs a little free space. Free some, then try again.", "no room for the third one") {
            try LocalGames.delete(game, saves: false)
        }
        Steps.at = 0
        check(LocalGames.list(group)[game] != nil && files(game, "") == before, "all is as it was, too: \(files(game, "Kept"))")

        // Deleted and added again, twice: files that were put back are still the player's, those dated tomorrow never were
        for version in ["v2/Racer.zip", "v1/Racer"] {
            try LocalGames.delete(game, saves: false)
            check(LocalGames.list(group)[game] == nil && texts(game) == kept("2"), "only saves are left: \(files(game, ""))")
            // Another game may just have the same name: the player is asked, and can have it beside them
            try taken(savesOnly: true)
            let fresh = try add("in/RACER.exe", .keepBoth)
            check(LocalGames.name(of: fresh) == "RACER 2" && files(fresh, "") == ["Game/RACER.exe", "files.json", "game.json"], "without them: \(files(fresh, ""))")
            try LocalGames.delete(fresh, saves: true)
            check(texts(game) == kept("2"), "they are as they were: \(files(game, ""))")
            check(try add(version, .replace) == game && hasSaves(game) && files(game, "Kept") == [], "all back in \(version): \(files(game, ""))")
        }
        for only in ["pfx/drive_c/a", "Kept/written/a", "Kept/brought/a"] {
            write(at: folder("Saved").path + "/" + only, Data(), date: nil)
            write("in/Saved.exe", exe())
            do { _ = try add("in/Saved.exe"); check(false, "\(only) is there") } catch let taken as LocalGames.Taken { check(taken.savesOnly, only) }
            let saved = try add("in/Saved.exe", .replace)
            check(files(saved) == ["Saved.exe"] + (only.hasPrefix("Kept") ? ["a"] : []) && LocalGames.windows(at: saved)?.alone == true, "one .exe, also with its saves")
            try LocalGames.delete(saved, saves: true)
        }
        write(at: folder("Saved").path + "/Game/a", Data(), date: nil)
        check(try files(add("in/Saved.exe")) == ["Saved.exe"], "what an add that was ended has left is no one's save")
        try LocalGames.delete(folder("Saved"), saves: true)

        // Both: a game of its own, without the first one's saves
        let second = try add("v2/Racer.zip", .keepBoth), third = try add("v2/Racer.zip", .keepBoth)
        check([second, third].map(LocalGames.name) == ["Racer 2", "Racer 3"], "Keep Both")
        check(texts(second)["game/version.txt"] == "2" && texts(second)["game/slot 1.sav"] == nil && hasSaves(game), "each has its own files")
        for game in [game, second, third] { try LocalGames.delete(game, saves: true) }
        check([game, second, third].allSatisfy { !fm.fileExists(atPath: $0.path) } && incoming() == [], "deleted with their saves")

        // A backup brings a game back without its files. Its saves are not given up with it
        let back = try add("v1/Racer")
        write(at: back.path + "/Kept/written/slot 1.sav", Data("beside it".utf8), date: nil)
        try fm.removeItem(at: back.appendingPathComponent("Game"))
        LocalGames.cleanUp(group)
        check(LocalGames.list(group)[back] != nil && ask(back) == nil, "listed, but its program is gone")
        check(try add("v2/Racer.zip", .replace) == back && texts(back)["game/slot 1.sav"] == "beside it", "added again, with them")
        try LocalGames.delete(back, saves: true)
    }

    /// The next version often has the first one's name, and the browser gives it a number. So has a sequel: both are asked about,
    /// but not a sequel whose program has a name of its own.
    static func secondDownloads() throws {
        func asks(_ path: String, _ name: String, savesOnly: Bool = false) {
            do { check(false, "\(path) goes in as \(LocalGames.name(of: try add(path)))") } catch {
                check(error as? LocalGames.Taken == LocalGames.Taken(game: folder(name), savesOnly: savesOnly), "\(path): \(error)")
            }
        }
        let numbers = [" 2", " 12", "-2", " (1)", "(1)"]
        for name in ["Hopper", "MyHopper"] {
            for number in [""] + numbers { write("again/\(name)\(number).exe", exe()) }
            var game = try add("again/\(name).exe")
            write(at: game.path + "/Game/a.sav", Data("mine".utf8), date: nil)
            for number in numbers {
                asks("again/\(name)\(number).exe", LocalGames.name(of: game))
                check(try add("again/\(name)\(number).exe", .replace) == game && read(game, "Game/a.sav") == Data("mine".utf8), "\(name)\(number): its saves stay")
            }
            // A deleted one's saves are offered for it too, and for the first one also when a sequel is there
            game = try add("again/\(name) 2.exe", .keepBoth)
            check(LocalGames.name(of: game) == name + " 2" && read(game, "Game/a.sav") == nil, "Keep Both: \(game)")
            let first = folder(name == "Hopper" ? name : "My Hopper")
            try LocalGames.delete(first, saves: false)
            for file in ["", "-2"] { asks("again/\(name)\(file).exe", LocalGames.name(of: first), savesOnly: true) }
            for game in [first, game] { try LocalGames.delete(game, saves: true) }
        }
        // A .zip and a folder keep the names in them
        for number in ["", " 2", "-2"] { zip("again/hopper-windows\(number).zip", ["Hopper.exe": exe(), "a": Data()]); zip("again/windows\(number).zip", ["Newt/Game.exe": exe(), "Newt/a": Data()]) }
        for (file, name) in ["hopper-windows": "hopper", "windows": "Newt"] {
            let game = try add("again/\(file).zip")
            check(LocalGames.name(of: game) == name, "\(file): \(game)")
            for number in [" 2", "-2"] { asks("again/\(file)\(number).zip", name) }
            // Another program in one: a game of its own, unless the .zip says it is the same game
            zip("other/\(file) 2.zip", ["Moth.exe": exe(), "a": Data()])
            if file == "windows" {
                let other = try add("other/\(file) 2.zip")
                check(LocalGames.name(of: other) == "Moth", "\(file) 2: \(other)")
                try LocalGames.delete(other, saves: true)
            } else { asks("other/\(file) 2.zip", name) }
            try LocalGames.delete(game, saves: true)
        }
        for (folder, program) in ["Rat": "Rat.exe", "Rat 2": "Rat 2.exe", "Rat 3": "Rat.exe"] { write("again/\(folder)/\(program)", exe()); write("again/\(folder)/a") }
        let rats = [try add("again/Rat"), try add("again/Rat 2")]
        check(rats.map(LocalGames.name) == ["Rat", "Rat 2"], "a sequel: \(rats)")
        asks("again/Rat 3", "Rat")
        for rat in rats { try LocalGames.delete(rat, saves: true) }
        // A version is no such number: the first game's folder is not taken for the sequel's
        for folder in ["Newt 2", "Newt 1.2", "Newt-1.2"] { write("again/\(folder)/Game.exe", exe()); write("again/\(folder)/a") }
        let newts = [try add("again/Newt 2"), try add("again/Newt 1.2")]
        check(newts.map(LocalGames.name) == ["Newt 2", "Newt"], "a version: \(newts)")
        asks("again/Newt-1.2", "Newt")
        for newt in newts { try LocalGames.delete(newt, saves: true) }
        // With only the sequel there, the first game is no version of it
        for name in ["Vole 2", "Vole", "Vole_v1.1-2"] { write("again/\(name).exe", exe()) }
        let sequel = try add("again/Vole 2.exe"), vole = try add("again/Vole.exe")
        check(LocalGames.name(of: vole) == "Vole" && LocalGames.name(of: sequel) == "Vole 2", "beside its sequel: \(vole)")
        asks("again/Vole_v1.1-2.exe", "Vole")
        for game in [sequel, vole] { try LocalGames.delete(game, saves: true) }
    }

    /// Saves that came with the folder that was picked, as from a PC. They are the player's too, but a new version's own win
    /// over them: until the game writes one here.
    static func broughtAlong() throws {
        versions()
        let game = try add("v1/Racer")
        func slots() -> [String?] { (1...3).map { texts(game)["game/www/save/file\($0).rpgsave"] } }
        func write(_ slot: Int, _ text: String) { self.write(at: game.path + "/Game/www/save/file\(slot).rpgsave", Data(text.utf8), date: nil) }
        for _ in 1...2 {
            try LocalGames.delete(game, saves: false)
            let all = [1: "1, from the PC", 2: "2 of version 1", 3: "3 of version 1"]
            check(texts(game) == Dictionary(uniqueKeysWithValues: all.map { ("kept/brought/www/save/file\($0).rpgsave", $1) }), "never played here: \(texts(game))")
            check(try add("v1/Racer", .replace) == game && slots() == [all[1], all[2], all[3]], "back again: \(slots())")
        }
        _ = try add("v2/Racer.zip", .replace)
        check(slots() == ["1, from the PC, later", "2 of version 2", "3 of version 1"], "the player went on at the PC: \(slots())")
        // Where the new version has a folder of that name there is no place for it, and nothing is lost for that
        zip("v4/Racer.zip", ["Racer.exe": exe(), "www/save/file3.rpgsave/a": Data()])
        fails("“file3.rpgsave” could not be read or copied", "a version that can't take one of them") { _ = try add("v4/Racer.zip", .replace) }
        check(slots()[2] == "3 of version 1", "it is still there: \(slots())")
        write(2, "2, here"); write(3, "3, here")
        _ = try add("v1/Racer", .replace)
        check(slots() == ["1, from the PC", "2, here", "3, here"], "then on this iPad: \(slots())")
        try LocalGames.delete(game, saves: true)

        // By name: what engines write beside their program, and what is only called so
        let saves = ["Save01.lsd", "Save1.rxdata", "Saves/Save02.rvdata2", "save/file0.rmmzsave", "game/saves/persistent", "Wolf/Save/System.sav", "savedata/data0.bmp",
                     "Tale_sf.sav", "Arena/Saved/SaveGames/Slot1.sav", "Arena/Saved/Config/Input.ini", "SAVE.DAT", "savegame.xml", "saved_games 2/a", "Save Games/a",
                     "save-slot-1.dat", "SaveState0.bin", "savefiles", "autosave.dat", "score.dat", "scoreth10.dat", "HighScores.xml", "replay/th6_01.rpy",
                     "profiles/Me/a.ini", "deep/my game.save", "Profile.dat", "agssave.001"]
        let others = ["Save Room_Data/level0", "SaveTemplate.xml", "saveto/a", "Audio/SE/save.wav", "gfx/save.bmp", "Icons/save_data.uasset", "Savefile.lnk", "save.exe",
                      "js/save.js", "game/saves.rpyc", "Managed/EasySave3.dll", "Data/002_Save data/001_SaveData.rb", "score100.wav", "scoreboard.txt", "mpReplay/a", "jre/profile.jfc"]
        for file in saves + others { self.write("named/Named/" + file) }
        for file in others { self.write("others/Named/" + file) }
        for folder in ["named", "others"] { self.write(folder + "/Named/Named.exe", exe()) }
        let named = try add("named/Named")
        try LocalGames.delete(named, saves: false)
        check(files(named, "") == saves.map { "Kept/brought/" + $0 }.sorted(), "saves by name: \(files(named, ""))")
        try LocalGames.delete(named, saves: true)
        try LocalGames.delete(try add("others/Named"), saves: false)
        check(!fm.fileExists(atPath: named.path), "nothing to keep, no folder: \(files(named, ""))")
    }

    /// A program that was picked with "Choose Program…" stays the game's in a new version.
    static func chosen() throws {
        func version(_ n: Int, _ programs: [String: Data]) -> String {
            for (path, data) in programs { write("chosen/\(n)/Duo/" + path, data) }
            write("chosen/\(n)/Duo/a.dll")
            return "chosen/\(n)/Duo"
        }
        let game = try add(version(1, ["Duo.exe": exe(icon: true), "bin/DuoDX11.exe": exe()]))
        func choose() throws { try LocalGames.choose("Game/bin/DuoDX11.exe", at: game) }
        func replaced(_ path: String, _ program: String? = nil, starts: String, icon: Bool = false, _ what: String) throws {
            _ = try add(path, program.map(exe), .replace)
            check(LocalGames.windows(at: game)?.exe == "Game/" + starts && (read(game, "icon.png") != nil) == icon, "\(what): \(LocalGames.windows(at: game)!)")
        }
        try choose()
        let two = version(2, ["Duo.exe": exe(icon: true), "Bin/duodx11.EXE": exe()])
        try replaced(two, starts: "Bin/duodx11.EXE", "it stays, as the new version spells it")
        // Not when it is gone, or can't run any more: then it is the new version's own, whatever that is called
        try replaced(version(3, ["Duo Remix.exe": exe(icon: true)]), starts: "Duo Remix.exe", icon: true, "another name")
        try replaced(two, starts: "Duo.exe", icon: true, "and back")
        try choose()
        try replaced(version(4, ["Duo.exe": exe(icon: true), "bin/DuoDX11.exe": exe(dotNet: true)]), starts: "Duo.exe", icon: true, "it can't run any more")
        // Nor when the player was asked this time, or picked another one in Files
        try choose()
        try replaced(version(5, ["Left.exe": exe(), "Right.exe": exe(), "bin/DuoDX11.exe": exe()]), "Right.exe", starts: "Right.exe", "one of several")
        try choose()
        try replaced(version(6, ["Duo.exe": exe(), "tools/Duo Editor.exe": exe(), "bin/DuoDX11.exe": exe()]), "tools/Duo Editor.exe", starts: "tools/Duo Editor.exe", "one picked in Files")
        // A program that nobody chose stays too when the new version has it beside one that looks more like the game
        try replaced(version(7, ["Left.exe": exe(), "Right.exe": exe()]), "Right.exe", starts: "Right.exe", "as before")
        try replaced(version(8, ["Duo.exe": exe(), "Right.exe": exe()]), starts: "Right.exe", "one of the old version")
        try LocalGames.delete(game, saves: true)
    }

    // MARK: MacShack Play

    static func ask(_ game: URL, engine: String = "", screen: String = "", fps: String = "") -> [String: String]? {
        LocalGames.query(at: game, engine: engine, screen: screen, fps: fps)
    }
    // MARK: the external drive

    static func onDrive() throws {
        let kept = (group, staging)
        defer { (group, staging) = kept }
        (group, staging) = (url("DriveGroup"), url("DriveDocuments/Staging"))
        let games = url("DriveDocuments/Games")
        write("ssd/Shifter/bin/Shifter.exe", exe(icon: true)); write("ssd/Shifter/bin/other.exe", exe()); write("ssd/Shifter/data/a")
        for file in ["Dash/Dash.app/Contents/MacOS/Dash", "Dash/Dash.app/Contents/Resources/Data/level0", "Dash/Dash.app/Contents/Resources/Icon.icns",
                     "Taken.app/Contents/Info.plist", "Pictures/1.jpg", ".hidden/Hidden.exe"] { write("ssd/" + file) }
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.dash", "CFBundleIconFile": "Icon"], format: .xml, options: 0)
        write("ssd/Dash/Dash.app/Contents/Info.plist", info)
        write("ssd/Setup/Setup.exe", installer); write("ssd/Loose.exe", exe())
        for file in ["One/One.exe", "Two/Two.exe"] { write("ssd/Few/Deep/" + file, exe()); write("ssd/Few/Deep/" + file + ".dat") }
        write("ssd/SteamLibrary/steamapps/common/Theirs/Theirs.exe", exe())        // Steam's need Steam
        write("DriveDocuments/Games/Taken.app/Contents/Info.plist")
        var drive = url("ssd")
        let before = state(drive)
        var asked: [String] = []
        func on(_ library: String = "one") -> LocalGames.Drive {
            .init(folder: drive, library: library, engine: nil, group: group, games: games) { app in asked.append(app); return (true, false) }
        }
        func look() throws -> (added: [String], left: [String]) {
            let found = try LocalGames.addAll(on: on())
            check(state(drive) == before, "looking changes nothing on the drive")
            return found
        }

        // Pinned from Files: that one only, and once
        for (path, name, item) in [("Shifter/bin/Shifter.exe", "Shifter", "Shifter"), ("Dash/Dash.app", "Dash.app", "Dash/Dash.app"),
                                   ("Few/Deep/One/One.exe", "One", "Few/Deep/One"), ("Loose.exe", "Loose", "")] {
            let game = try LocalGames.add(path, on: on()), record = LocalGames.windows(at: game)
            check(game.lastPathComponent == name && record?.drive?.item == item && record.flatMap(LocalGames.place) == path, "\(path): \(game.path) \(String(describing: record))")
            check(try LocalGames.add(path, on: on()) == game, "\(path): the same record again")
        }
        check(LocalGames.list(group).count == 4 && state(drive) == before && asked == [drive.path + "/Dash/Dash.app"], "four pinned: \(LocalGames.list(group).keys) \(asked)")
        let second = try LocalGames.add("Shifter/bin/other.exe", on: on())
        check(second.lastPathComponent == "other", "another program of the same game: \(second.lastPathComponent)")
        // With +: listed for good, also one that a pin made before
        check(LocalGames.windows(at: second)?.drive?.kept == nil, "a pin's is not kept")
        check(try LocalGames.add("Shifter/bin/other.exe", on: on(), keep: true) == second && LocalGames.windows(at: second)?.drive?.kept == true, "kept")
        _ = try LocalGames.add("Shifter/bin/other.exe", on: on())
        check(LocalGames.windows(at: second)?.drive?.kept == true, "a pin leaves it kept")
        // Beside a copy of it on this device; a second game of that name on the drive has a number
        write("ssd 3/Copied/Copied.exe", exe()); write("ssd 3/Copied/a.dll"); write("ssd 3/More/Copied/Copied.exe", exe()); write("ssd 3/More/Copied/a.dll")
        write("DriveGroup/LocalGames/Copied/Game/Copied.exe", exe())
        write("DriveGroup/LocalGames/Copied/game.json", try JSONEncoder().encode(WindowsGame(exe: "Game/Copied.exe")))
        let first = drive
        drive = url("ssd 3")
        check(try ["Copied/Copied.exe", "More/Copied/Copied.exe"].map { try LocalGames.add($0, on: on("three")).lastPathComponent } == ["Copied (Drive)", "Copied (Drive) 2"], "beside a copy: \(LocalGames.list(group).keys)")
        drive = first
        fails("looks like an installer", "an installer") { _ = try LocalGames.add("Setup/Setup.exe", on: on()) }
        fails("already in Local Games, copied to this device. Delete it there to play it from the drive", "a Mac game's name is taken") { _ = try LocalGames.add("Taken.app", on: on()) }
        for game in LocalGames.list(group).keys { if game.pathExtension == "app" { try fm.removeItem(at: game) } else { try LocalGames.delete(game, saves: true) } }

        var found = try look()
        check(found.added.sorted() == ["Dash", "One", "Shifter", "Two"], "added, from subfolders too: \(found)")
        check(found.left.count == 2 && ["Setup", "Taken.app"].allSatisfy { name in found.left.contains { $0.hasPrefix("“\(name)”") } }, "left: \(found.left)")
        for name in ["One", "Two"] { try LocalGames.delete(folder(name), saves: true) }
        let shifter = folder("Shifter"), dash = folder("Dash.app")
        check(Set(LocalGames.list(group).keys.map(\.lastPathComponent)) == ["Shifter", "Dash.app"], "listed: \(LocalGames.list(group).keys)")
        check(files(shifter, "") == ["game.json", "icon.png"], "nothing is copied: \(files(shifter, ""))")
        check(files(dash, "") == ["Contents/Info.plist", "Contents/Resources/Data/", "Contents/Resources/Icon.icns", "game.json"], "a Mac game's record: \(files(dash, ""))")
        check(LocalGames.windows(at: dash)?.drive == .init(library: "one", item: "Dash/Dash.app", jit: true, intel: false), "which game it is")
        for path in ["Few/Deep/One/One.exe", "Few/Deep/Two/Two.exe"] { _ = try LocalGames.add(path, on: on()) }
        found = try look()
        check(found.added.isEmpty, "known games are not added again: \(found.added)")
        for name in ["One", "Two"] { check(LocalGames.windows(at: folder(name))?.drive?.item == "Few/Deep/" + name, "one of several in a folder") }
        fails("already in Local Games", "+ on a Mac game of that name") { _ = try add(url("ssd/Dash/Dash.app"), mac("Dash.app")) { _, _ in true } }

        // The first build's record of a Mac game named only the folder around it: still the same game, for a pin and for a scan
        let record = dash.appendingPathComponent("game.json"), now = try Data(contentsOf: record)
        var old = LocalGames.windows(at: dash)!
        old.drive!.item = "Dash"
        try JSONEncoder().encode(old).write(to: record)
        check(LocalGames.program(of: dash, drive: drive) == drive.path + "/Dash/Dash.app", "an older record's app")
        check(try LocalGames.add("Dash/Dash.app", on: on()) == dash && look().added.isEmpty, "an older record is not made again")
        try now.write(to: record)

        // What Play is asked; its C: drive is on the device
        func query() -> [String: String]? { LocalGames.query(at: shifter, drive: drive, engine: "", screen: "", fps: "") }
        func isRight(_ what: String) {
            let q = query(), at = drive.path + "/Shifter"
            check(q?["exe"] == at + "/bin/Shifter.exe" && q?["install"] == at && q?["workdir"] == at + "/bin" && q?["compat"] == shifter.path && q?["drive"] == "one", "\(what): \(q ?? [:])")
            check(LocalGames.program(of: dash, drive: drive) == drive.path + "/Dash/Dash.app", "\(what): \(LocalGames.program(of: dash, drive: drive) ?? "none")")
        }
        isRight("a game on the drive")
        // The drive is back at another path
        try fm.moveItem(at: drive, to: url("ssd 2"))
        check(query() == nil && LocalGames.program(of: dash, drive: drive) == nil, "not there")
        check(LocalGames.query(at: shifter, drive: nil, engine: "", screen: "", fps: "") == nil && LocalGames.programs(of: shifter).isEmpty, "no drive")
        check(LocalGames.list(group).count == 4, "a missing drive's games stay in the list")
        drive = url("ssd 2")
        isRight("a moved drive")
        found = try look()
        check(found.added.isEmpty, "the same games at another path: \(found.added)")
        // Another program
        check(LocalGames.programs(of: shifter, drive: drive) == ["Game/bin/Shifter.exe", "Game/bin/other.exe"], "programs: \(LocalGames.programs(of: shifter, drive: drive))")
        try LocalGames.choose("Game/bin/other.exe", at: shifter, drive: drive)
        check(query()?["exe"] == drive.path + "/Shifter/bin/other.exe" && LocalGames.windows(at: shifter)?.drive?.item == "Shifter", "another program")

        // A folder around the chosen one takes its place: the same games, by their paths there
        let known = LocalGames.list(group), inner = drive
        write("ssd 4/a"); try fm.moveItem(at: drive, to: url("ssd 4/test"))
        check(try LocalGames.move(from: "one", to: "outer", under: "test", group) == known.count { $0.value.drive?.library == "one" }, "all of them")
        drive = url("ssd 4")
        for (game, record) in known where record.drive?.library == "one" {
            let now = LocalGames.windows(at: game)
            check(now.flatMap(LocalGames.place) == LocalGames.place(record).map { "test/" + $0 } && LocalGames.program(of: game, drive: drive) != nil && now?.drive?.kept == record.drive?.kept, "\(game.lastPathComponent) goes on: \(String(describing: now))")
        }
        for (game, record) in known where record.drive?.library == "one" { try JSONEncoder().encode(record).write(to: game.appendingPathComponent("game.json")) }
        try fm.moveItem(at: url("ssd 4/test"), to: inner)
        drive = inner
        // Removed: the drive stays as it is, also where the C: drive has links to it
        func play() {
            write(at: shifter.path + "/pfx/drive_c/users/steamuser/save", Data("save".utf8), date: nil)
            try? fm.createDirectory(at: shifter.appendingPathComponent("pfx/dosdevices"), withIntermediateDirectories: true)
            for (name, to) in ["dosdevices/s:": drive.path, "drive_c/Game": drive.path + "/Shifter"] { symlink(to, shifter.path + "/pfx/" + name) }
        }
        play()
        try LocalGames.delete(shifter, saves: false)
        check(LocalGames.list(group)[shifter] == nil && read(shifter, "pfx/drive_c/users/steamuser/save") != nil && state(drive) == before, "removed, saves kept")
        LocalGames.cleanUp(group)
        check(read(shifter, "pfx/drive_c/users/steamuser/save") != nil && state(drive) == before && LocalGames.list(group).count == 3, "cleaned up")
        check(try look().added == ["Shifter"] && read(shifter, "pfx/drive_c/users/steamuser/save") != nil, "back, with its saves")
        try LocalGames.delete(shifter, saves: true)
        check(!fm.fileExists(atPath: shifter.path) && state(drive) == before, "removed with its saves, and the drive is as it was")
        try fm.removeItem(at: dash)     // as AppModel.delete does
        check(LocalGames.list(group).count == 2 && state(drive) == before, "a Mac game's record")
    }

    static func queries() throws {
        let words = "MADEIRA_GAME_WINDOWS=1 MADEIRA_WAIT_CHILDREN=1 MADEIRA_WAIT_SYSTEM_END=1"
        for (folder, program) in ["Mr. Shifty 2": "Mr. Shifty.exe", "A & B #1 100% + \"C\"": "a & b #1 100% + \"c\".exe", "東方": "東方.exe",
                                  "Pokémon ガ": "ガ é.exe"] {
            write("query/\(folder)/\(program)", exe())
            write("query/\(folder)/a")
            let game = try add("query/" + folder), at = game.path, q = ask(game)
            check(q == ["exe": at + "/Game/" + program, "install": at + "/Game", "compat": at, "engine": "", "options": words, "args": ""],
                  "\(folder): \(q ?? [:])")
            check(fm.fileExists(atPath: q!["exe"]!) && q!["exe"]!.utf8.starts(with: (q!["install"]! + "/").utf8), "\(folder): the file's own path")
        }
        write("query/Sub/bin/x64/Sub.exe", exe()); write("query/Sub/data/a")
        var game = try add("query/Sub"), q = ask(game, engine: "d3dm", screen: "1280x720", fps: "60")
        check(q == ["exe": game.path + "/Game/bin/x64/Sub.exe", "install": game.path + "/Game", "compat": game.path, "workdir": game.path + "/Game/bin/x64",
            "engine": "d3dm", "options": words + " MACSHACK_SCREEN=1280x720 MACSHACK_FPS=60", "args": ""], "a program in a subfolder: \(q ?? [:])")
        check(ask(game, screen: "a b=1", fps: "6 0")?["options"] == words, "an option can't hold a space")

        // Godot 4 would draw with Vulkan: its pack is in the program, or beside it
        func pack(_ version: Int) -> Data { Data("GDPC".utf8) + le(2) + le(version) + Data(count: 90) }
        write("query/Four/Four.exe", exe() + pack(4) + le(pack(4).count, 8) + Data("GDPC".utf8))
        for (name, version) in ["Beside": 4, "Three": 3] {
            write("query/\(name)/\(name).exe", exe()); write("query/\(name)/\(name.lowercased()).PCK", pack(version))
        }
        for (name, args) in ["Four": "--rendering-driver opengl3", "Beside": "--rendering-driver opengl3", "Three": ""] {
            check(ask(try add("query/" + name))?["args"] == args, "\(name): Godot's arguments")
        }

        // Another program of the game
        write("query/Pair/Pair.exe", exe(icon: true)); write("query/Pair/net.exe", exe(dotNet: true)); write("query/Pair/win3.exe", windows3)
        for name in ["Launcher.exe", "tools/UnityCrashHandler64.exe"] { write("query/Pair/" + name, exe()) }
        game = try add("query/Pair")
        let all = LocalGames.programs(of: game), added = LocalGames.windows(at: game)!.added
        check(all == ["Game/Pair.exe", "Game/Launcher.exe", "Game/tools/UnityCrashHandler64.exe"], "all that can run, the likely one first: \(all)")
        check(read(game, "icon.png") != nil, "the first one's icon")
        try LocalGames.choose("Game/Launcher.exe", at: game)
        check(LocalGames.windows(at: game) == WindowsGame(exe: "Game/Launcher.exe", added: added) && read(game, "icon.png") == nil,
              "chosen: only its program and icon change")
        try fm.removeItem(at: game.appendingPathComponent("Game/Launcher.exe"))
        check(ask(game) == nil, "its program is gone")

        // Installed on its C: drive. Play links one folder: the game's own there
        for (install, below) in ["Program Files (x86)/Dash": "bin/", "Games/Dash": "", "Dash": "", "": ""] {
            let install = "pfx/drive_c" + (install.isEmpty ? "" : "/" + install), program = install + "/" + below + "dash.exe"
            write(at: game.path + "/" + program, exe(), date: old)
            try LocalGames.choose(program, at: game)
            q = ask(game)
            check(q?["exe"] == game.path + "/" + program && q?["install"] == game.path + "/" + install && q?["compat"] == game.path, "installed: \(q ?? [:])")
            check(q?["workdir"] == (below.isEmpty ? nil : game.path + "/" + install + "/bin"), "its working folder: \(q ?? [:])")
        }
    }

    // MARK: other disks

    #if os(macOS)
    @discardableResult static func run(_ program: String, _ words: String...) -> Int32 {
        let p = Process()
        (p.executableURL, p.arguments, p.standardOutput, p.standardError) = (URL(fileURLWithPath: program), words, FileHandle.nullDevice, FileHandle.nullDevice)
        try! p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }
    static func disk(_ name: String, _ size: String, _ kind: String) -> URL {
        let image = base.path + "/\(name).sparseimage", hdiutil = "/usr/bin/hdiutil"
        try! fm.createDirectory(at: url(name), withIntermediateDirectories: true)
        disks.append(url(name))
        check(run(hdiutil, "create", "-size", size, "-type", "SPARSE", "-fs", kind, "-volname", name, image) == 0
            && run(hdiutil, "attach", "-nobrowse", "-mountpoint", url(name).path, image) == 0, "a disk image: \(name)")
        return url(name)
    }

    static func otherDisks() throws {
        // The top of a stick is no game, unless one lies right there. It is not called after the stick
        let kept = (group, staging), stick = disk("Stick", "200m", "ExFAT").lastPathComponent + "/Stop"
        write("Stick/DCIM/1.jpg"); write("Stick/Photos/tools/ping.exe", exe()); write("Stick/._Old.exe")
        check(LocalGames.look(at: url("Stick"), engine: nil, tapped: nil) == .nothing("Open the game's own folder, then tap Open."), "the top of a stick")
        write("Stick/Disc.exe", exe()); write("Stick/a.dll")
        let disc = try add("Stick")
        check(LocalGames.name(of: disc) == "Disc" && files(disc).contains("a.dll"), "a stick that is the game: \(disc.lastPathComponent)")
        try LocalGames.delete(disc, saves: true)
        // From a stick nothing can be cloned: there is progress, and Cancel in the middle of a file
        write(stick + "/Stop.exe", exe()); write(stick + "/big", Data(count: 40 << 20))
        cancel(stick, 1 << 20)
        // Cut off in the middle of its copy, which ends there as if that were all
        fails("“Stop” changed while it was copied.", "a file cut off on a stick") {
            _ = try add(url(stick), exe("Stop.exe")) { done, _ in if done > 1 << 20 { truncate(url(stick).path + "/big", 20 << 20) }; return true }
        }
        write(stick + "/big", Data(count: 40 << 20))
        check(files(try add(stick)) == ["Stop.exe", "big"], "a game from a stick")
        // It must fit. This small disk tells Save from save, as an iPad's does: so all of again() once more
        let small = disk("Small", "30m", "Case-sensitive APFS")
        (group, staging) = (small.appendingPathComponent("Group"), small.appendingPathComponent("Staging"))
        for path in [stick, "zips/Stop.zip"] {
            fails("“Stop” needs ", path) { _ = try add(path) }
            fails(" of free space, and there is only ", path) { _ = try add(path) }
            check(LocalGames.list(group).isEmpty, "\(path) does not fit")
        }
        try again()
        // Not a byte left: there nothing can be written or moved, only deleted
        versions()
        let full = try add("v1/Racer"), bare = try add("in/RACER.exe", .keepBoth)
        play(full)
        let before = files(full, "")
        let filler = open(small.path + "/all", O_WRONLY | O_CREAT, 0o644), zeros = [UInt8](repeating: 0, count: 1 << 20)
        repeat {        // what was deleted just now is free only after a sync
            for size in [1 << 20, 4096] { while Darwin.write(filler, zeros, size) > 0 {} }
            fsync(filler)
        } while Darwin.write(filler, zeros, 4096) > 0
        close(filler)
        fails("“Racer” was not deleted: keeping its saves needs a little free space. Free some, then try again.", "a full disk") {
            try LocalGames.delete(full, saves: false)
        }
        check(LocalGames.list(group)[full] != nil && files(full, "") == before && hasSaves(full), "then all is as it was: \(files(full, ""))")
        try LocalGames.delete(bare, saves: false)
        try LocalGames.delete(full, saves: true)
        check([bare, full].allSatisfy { !fm.fileExists(atPath: $0.path) }, "one without saves can go, and one with them: \(files(group, "LocalGames"))")
        // No game has 201,000 files: said before all of them are read
        let many = disk("Many", "2g", "APFS").path + "/Files"
        for i in 0..<1000 { write("Many/Files/0/\(i)") }
        for i in 1...200 { check(clonefile(many + "/0", many + "/\(i)", 0) == 0, "a clone") }
        write("Many/Files/Racer.exe", exe())
        let start = clock()     // of the processor: another program may keep the Mac busy
        check(LocalGames.look(at: url("Many/Files"), engine: nil, tapped: nil) == .nothing("Open the game's own folder, then tap Open."), "a huge folder")
        let seconds = Double(clock() - start) / Double(CLOCKS_PER_SEC)
        check(seconds < 5, "in \(seconds) s")
        (group, staging) = kept
    }

    // MARK: every step

    static func act(_ what: String, _ group: URL, _ picks: URL) throws {
        let game = group.appendingPathComponent("LocalGames/Racer", isDirectory: true)
        switch what {
        case "delete": try LocalGames.delete(game, saves: false)
        case "delete with saves": try LocalGames.delete(game, saves: true)
        case "clean up": LocalGames.cleanUp(group)
        default: _ = try add(picks.appendingPathComponent(what), exe("Racer.exe"), .replace, to: group) { _, _ in true }
        }
    }

    static func steps() throws {
        let kept = group
        func racer(_ group: URL) -> URL { group.appendingPathComponent("LocalGames/Racer", isDirectory: true) }
        func made(_ make: (URL) throws -> Void) throws -> URL {
            group = url("from/\(UUID().uuidString)")
            play(try add("v1/Racer"))
            try make(racer(group))
            return group
        }
        // What the game can be like when the next thing happens to it
        let states = try [
            ("played", made { _ in }),
            ("deleted", made { try LocalGames.delete($0, saves: false) }),
            ("half deleted", made { try LocalGames.delete($0, saves: false); write(at: $0.path + "/Game/config.ini", Data("rubbish".utf8), date: nil) }),
            ("just added again", made {
                try LocalGames.delete($0, saves: false)
                try fm.copyItem(at: $0.appendingPathComponent("Kept"), to: url("from/kept"))
                _ = try add("v1/Racer", .replace)
                try fm.moveItem(at: url("from/kept"), to: $0.appendingPathComponent("Kept"))
            }),
        ]
        for (state, from) in states {
            for what in ["delete", "delete with saves", "v2/Racer.zip", "v1/Racer", "clean up"] {
                func start(_ i: Int) -> URL { check(clonefile(from.path, url("work \(i)").path, 0) == 0, "a clone"); return url("work \(i)") }
                let once = start(-1)
                (Steps.count, Steps.at) = (0, .max)
                try act(what, once, base)
                let steps = Steps.count
                Steps.at = 0
                let wasListed = LocalGames.list(from)[racer(from)] != nil, lock = NSLock()
                var unlisted = 0
                // Failed at that step; ended there; ended there, and the next start cleans up. Then the game is added again
                DispatchQueue.concurrentPerform(iterations: steps * 3) { i in
                    let (at, ends, cleans) = (i / 3 + 1, i % 3 > 0, i % 3 > 1), group = start(i), game = racer(group), p = Process()
                    let here = "\(state), \(what), \(ends ? "ended" : "failed") at step \(at) of \(steps)\(cleans ? ", cleaned up" : "")"
                    (p.executableURL, p.arguments) = (Bundle.main.executableURL!, ["\(at)", ends ? "ends" : "fails", what, group.path, base.path])
                    try! p.run()
                    p.waitUntilExit()
                    check(p.terminationReason == (ends ? .uncaughtSignal : .exit) && p.terminationStatus == (ends ? SIGKILL : 0),
                          "\(here): \(p.terminationStatus)")
                    if cleans { LocalGames.cleanUp(group) }
                    if LocalGames.list(group)[game] != nil {
                        let all = texts(game), version = all["game/version.txt"], files = ["racer.exe", "config.ini", version == "2" ? "new.pak" : "old.pak"]
                        check(version != nil && files.allSatisfy { all["game/" + $0] != nil } && hasSaves(game), "\(here): half a game is listed: \(all.keys)")
                    } else if ends, !cleans { lock.withLock { unlisted += 1 } }
                    let gone = what == "delete with saves" && !fm.fileExists(atPath: game.path)      // in one step, or not at all
                    do { try act("v2/Racer.zip", group, base) } catch { check(false, "\(here), added again: \(error)") }
                    let isNew = texts(game)["game/version.txt"] == "2" && read(game, "Game/Racer.exe") == exe()
                    check((gone || hasSaves(game)) && isNew, "\(here), added again: \(files(game, ""))")
                    LocalGames.cleanUp(group)
                    let left = files(group, "LocalGames").filter { $0.contains("Kept/") || $0.contains(".incoming/") && $0 != ".incoming/" }
                    check((gone || hasSaves(game)) && left == [], "\(here), added again, at the next start: \(left)")
                    try? fm.removeItem(at: group)
                }
                // Between the old record and the new one are a few small steps, however many files the game has
                check(!wasListed || what.hasPrefix("delete") || unlisted <= 10, "\(state), \(what): neither version is listed after \(unlisted) of \(steps) steps")
                try fm.removeItem(at: once)
            }
        }
        group = kept
    }
    #endif

    // MARK: files

    static func url(_ path: String) -> URL { base.appendingPathComponent(path) }
    static func folder(_ name: String) -> URL { group.appendingPathComponent("LocalGames/" + name) }
    static func read(_ dir: URL, _ path: String) -> Data? { try? Data(contentsOf: dir.appendingPathComponent(path)) }
    static func incoming() -> [String] { (try? fm.contentsOfDirectory(atPath: folder(".incoming").path)) ?? [] }
    static func exe(_ path: String) -> GameChoice.Program { .init(path: path, mac: false) }
    static func mac(_ path: String) -> GameChoice.Program { .init(path: path, mac: true) }

    /// date nil: now. A "/" at the end: a folder. Not with FileManager, which takes é apart.
    static func write(_ path: String, _ data: Data = Data("x".utf8), date: Date? = old) { write(at: base.path + "/" + path, data, date: date) }
    static func write(at path: String, _ data: Data, date: Date?) {
        var at = ""
        let parts = path.precomposedStringWithCanonicalMapping.components(separatedBy: "/").dropFirst()
        for part in parts.dropLast() { at += "/" + part; Darwin.mkdir(at, 0o755) }
        if path.hasSuffix("/") { return }
        at += "/" + parts.last!
        let fd = open(at, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        check(fd >= 0 && data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == data.count, "write \(at): \(String(cString: strerror(errno)))")
        close(fd)
        if let date { utimes(at, [timeval](repeating: timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0), count: 2)) }
    }
    /// Every file and link below a folder, and the folders with nothing in them (a "/" at the end), sorted.
    static func files(_ game: URL, _ path: String = "Game") -> [String] {
        let top = path.isEmpty ? game.path : game.path + "/" + path
        return ((try? fm.subpathsOfDirectory(atPath: top)) ?? []).compactMap { one in
            var s = stat()
            guard lstat(top + "/" + one, &s) == 0, s.st_mode & S_IFMT == S_IFDIR else { return one }
            return (try? fm.contentsOfDirectory(atPath: top + "/" + one))?.isEmpty == true ? one + "/" : nil
        }.map(\.precomposedStringWithCanonicalMapping).sorted()
    }
    /// What must not change in the original: every file's date, mode, flags and bytes, and where links lead.
    static func state(_ url: URL) -> [String: String] {
        let all = [""] + ((try? fm.subpathsOfDirectory(atPath: url.path)) ?? []).map { "/" + $0 }
        return all.reduce(into: [:]) { list, one in
            let path = url.path + one
            var s = stat()
            lstat(path, &s)
            let data = s.st_mode & S_IFMT == S_IFREG ? (try? Data(contentsOf: URL(fileURLWithPath: path)))?.hashValue : nil
            let link = try? fm.destinationOfSymbolicLink(atPath: path)
            list[one] = "\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) \(s.st_mode) \(s.st_flags) \(data ?? 0) \(link ?? "")"
        }
    }
    static func fails(_ words: String, _ what: String, _ work: () throws -> Void) {
        do { try work(); check(false, "\(what): no word") } catch {
            check(error.localizedDescription.contains(words), "\(what): \(error.localizedDescription)")
        }
        check(incoming() == [], "\(what): nothing is left")
    }

    static func add(_ picked: URL, _ program: GameChoice.Program, _ clash: LocalGames.Clash = .ask, to group: URL? = nil,
                    _ goesOn: @escaping (Int64, Int64) -> Bool) throws -> URL {
        try LocalGames.add(picked, program: program, clash: clash, group: group ?? self.group, staging: staging) { step, done, total in
            check(step.hasPrefix("Adding ") && done <= total, "\(step) \(done) of \(total)")
            return goesOn(done, total)
        }
    }
    /// As the screens do it: look, then add. The original stays as it was, and what is listed is right.
    static func add(_ path: String, _ program: GameChoice.Program? = nil, _ clash: LocalGames.Clash = .ask) throws -> URL {
        let picked = url(path), before = state(picked), start = Date(), found = LocalGames.look(at: picked, engine: nil, tapped: nil)
        var chosen = program, last: (Int64, Int64) = (0, 1)
        if chosen == nil, case .games(let all) = found, all.count == 1 { chosen = all[0] }
        guard let chosen else { check(false, "\(path): \(found)"); throw CancellationError() }
        let game = try add(picked, chosen, clash) {
            check($0 >= last.0, "\(path): \($0) after \(last)")
            last = ($0, $1)
            return true
        }
        check(state(picked) == before, "\(path): the original is as it was")
        check(last.0 == last.1 && incoming() == [], "\(path): \(last), left: \(incoming())")
        guard game.pathExtension != "app" else { return game }
        guard let record = LocalGames.list(group)[game], let exe = record.exe else { check(false, "\(path): its record"); throw CancellationError() }
        check(fm.fileExists(atPath: game.path + "/" + exe) && record.added >= start && record.installer == nil, "\(path): \(record)")
        for file in files(game) where !saves.keys.contains(where: { $0.lowercased() == "game/" + file.lowercased() }) {
            var s = stat()
            lstat(game.path + "/Game/" + file, &s)
            check(Double(s.st_mtimespec.tv_sec) <= record.added.timeIntervalSince1970, "\(path): \(file) is newer than the game")
        }
        return game
    }
    static func add(_ path: String, _ clash: LocalGames.Clash) throws -> URL { try add(path, nil, clash) }

    // MARK: programs and archives

    static func le(_ n: Int, _ size: Int = 4) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }) }
    static let windows3 = Data("MZ".utf8) + Data(count: 58) + le(64) + Data("NE".utf8) + Data(count: 62)
    static let installer = exe() + Data([0, 0, 0, 0, 0xEF, 0xBE, 0xAD, 0xDE]) + Data("NullsoftInst".utf8)

    /// A Windows program: headers, then one section with its DLLs' names and its icon.
    static func exe(_ machine: Int = 0x8664, imports: [String] = [], icon: Bool = false, dotNet: Bool = false, size: Int = 0) -> Data {
        let wide = machine != 0x14C, at = 1 << 20, folder = 1 << 31
        var body = Data(), names = Data(), tables = [Int](repeating: 0, count: 16)
        for dll in imports {
            body += Data(count: 12) + le(at + (imports.count + 1) * 20 + names.count) + Data(count: 4)
            names += Data(dll.utf8) + [0]
        }
        body += Data(count: 20) + names
        if !imports.isEmpty { tables[1] = at }
        if dotNet { tables[14] = at }
        if icon {       // a picture (3) and the list that names it (14): tables of types, ids and languages, where each is, both
            tables[2] = at + body.count
            func table(_ all: [(Int, Int)]) -> Data { all.reduce(Data(count: 12) + le(0, 2) + le(all.count, 2)) { $0 + le($1.0) + le($1.1) } }
            body += table([(3, 32 | folder), (14, 56 | folder)]) + table([(1, 80 | folder)]) + table([(1, 104 | folder)])
            body += table([(1033, 128)]) + table([(1033, 144)])
            let list = le(0, 2) + le(1, 2) + le(1, 2) + Data([0, 0, 0, 0, 1, 0, 32, 0]) + le(png.count) + le(1, 2)
            body += le(tables[2] + 160) + le(png.count) + le(0, 8) + le(tables[2] + 160 + png.count) + le(list.count) + le(0, 8) + png + list
        }
        body += Data(count: max(size, 512) - min(body.count, 512))
        var head = Data("MZ".utf8) + Data(count: 58) + le(64) + Data("PE\0\0".utf8) + le(machine, 2) + le(1, 2) + Data(count: 12) + le(wide ? 240 : 224, 2)
        head += le(0x22, 2) + le(wide ? 0x20B : 0x10B, 2) + Data(count: 58) + le(1024) + Data(count: 4) + le(2, 2) + Data(count: wide ? 38 : 22) + le(16)
        head += tables.reduce(Data()) { $0 + le($1) + le($1 == 0 ? 0 : 64) }
        head += Data(".data\0\0\0".utf8) + le(body.count) + le(at) + le(body.count) + le(1024) + Data(count: 12) + le(0x4000_0040)
        return head + Data(count: 1024 - head.count) + body
    }
    /// 16 red pixels a side.
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR4nGP4z8BAEiJN9aiGUQ1DSgMAZPD/AfMnaPQAAAAASUVORK5CYII=")!

    /// A .zip by hand, nothing in it packed. Its dates have no time zone, which is how a game can come from tomorrow.
    static func zip(_ path: String, _ files: [String: Data], links: [String: String] = [:], date: Date = old) {
        var all = Data(), list = Data()
        let t = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        let when = le(t.hour! << 11 | t.minute! << 5, 2) + le((t.year! - 1980) << 9 | t.month! << 5 | t.day!, 2)
        let entries = files.map { ($0, $1, $0.hasSuffix("/") ? 0o40755 : 0o100644) } + links.map { ($0, Data($1.utf8), 0o120777) }
        for (name, data, mode) in entries.sorted(by: { $0.0 < $1.0 }) {
            let crc = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count)) }
            let common = le(0x800, 2) + le(0, 2) + when + le(Int(crc)) + le(data.count) + le(data.count) + le(name.utf8.count, 2) + le(0, 2)
            list += le(0x0201_4B50) + le(3 << 8 | 20, 2) + le(20, 2) + common + Data(count: 6) + le(mode << 16) + le(all.count) + Data(name.utf8)
            all += le(0x0403_4B50) + le(20, 2) + common + Data(name.utf8) + data
        }
        write(path, all + list + le(0x0605_4B50) + le(0) + le(entries.count, 2) + le(entries.count, 2) + le(list.count) + le(all.count) + le(0, 2))
    }
}

// LocalGames.swift is built into this check, so its calls find these before the system's: each change on the disk is a step,
// and the one numbered `at` ends the program, or fails. 0: no steps.
enum Steps {
    nonisolated(unsafe) static var count = 0, at = 0, ends = false, copied: Int32 = 0
    static func next() -> Bool {
        if at == 0 { return true }
        count += 1
        if count == at, ends { kill(getpid(), SIGKILL) }
        return count != at
    }
    static func attempt() throws { if !next() { throw CocoaError(.fileWriteOutOfSpace) } }
}
final class FileManager: Foundation.FileManager {
    nonisolated(unsafe) static let ours = FileManager()
    override class var `default`: Foundation.FileManager { ours }
    override func createDirectory(at url: URL, withIntermediateDirectories all: Bool, attributes: [FileAttributeKey: Any]? = nil) throws {
        try Steps.attempt()
        try super.createDirectory(at: url, withIntermediateDirectories: all, attributes: attributes)
    }
    override func moveItem(at from: URL, to: URL) throws { try Steps.attempt(); try super.moveItem(at: from, to: to) }
    /// File by file, as the system does it: half a folder can be left.
    override func removeItem(at url: URL) throws {
        if Steps.at != 0, (try? attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory {
            for one in try contentsOfDirectory(atPath: url.path).sorted() { try removeItem(at: url.appendingPathComponent(one)) }
        }
        try Steps.attempt()
        try super.removeItem(at: url)
    }
}
extension Data {
    func write(to url: URL, options: Data.WritingOptions = []) throws {
        try Steps.attempt()
        if Steps.at != 0, !options.contains(.atomic) {
            try (prefix(count / 2) as NSData).write(to: url)
            try Steps.attempt()
        }
        try (self as NSData).write(to: url, options: options)
    }
}
#if os(macOS)
/// Files that are still in the cloud, as the disk lists them, and the app that brings each one when it is read.
final class Cloud: NSObject, NSFilePresenter, @unchecked Sendable {
    nonisolated(unsafe) static var away = Set<String>()
    static let whole = Data("all of it".utf8)
    let presentedItemURL: URL?, presentedItemOperationQueue = OperationQueue()
    init(_ path: String) { presentedItemURL = URL(fileURLWithPath: path) }
    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        try! (Self.whole as NSData).write(to: presentedItemURL!)
        Self.away.remove(presentedItemURL!.path)
        reader(nil)
    }
}
func fts_read(_ tree: UnsafeMutablePointer<FTS>) -> UnsafeMutablePointer<FTSENT>? {
    let one = Darwin.fts_read(tree)
    if let one, Cloud.away.contains(String(cString: one.pointee.fts_path)) { one.pointee.fts_statp.pointee.st_flags |= UInt32(SF_DATALESS) }
    return one
}
#endif
private func failed() -> Int32 { errno = ENOSPC; return -1 }
@discardableResult func mkdir(_ path: UnsafePointer<CChar>, _ mode: mode_t) -> Int32 { Steps.next() ? Darwin.mkdir(path, mode) : failed() }
@discardableResult func rmdir(_ path: UnsafePointer<CChar>) -> Int32 { Steps.next() ? Darwin.rmdir(path) : failed() }
@discardableResult func unlink(_ path: UnsafePointer<CChar>) -> Int32 { Steps.next() ? Darwin.unlink(path) : failed() }
@discardableResult func copyfile(_ from: UnsafePointer<CChar>, _ to: UnsafePointer<CChar>, _ state: copyfile_state_t?, _ flags: copyfile_flags_t) -> Int32 {
    Steps.copied = Steps.next() ? Darwin.copyfile(from, to, state, flags) : failed()
    return Steps.copied
}
