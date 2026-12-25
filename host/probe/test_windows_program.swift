// Mac check: swiftc -parse-as-library host/WindowsProgram.swift host/GameChoice.swift host/probe/test_windows_program.swift -o /tmp/t && /tmp/t
// expect `windows program ok`. What an .exe says about itself. The programs are built here, a few hundred bytes each: what
// real engines, installers and starters look like where the reader looks, then cut, damaged and hostile ones. Then which
// program in a folder or a .zip is the game (how engines lay out what they export), and names made from file names.
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main struct TestWindowsProgram {
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); exit(1) } }
    static func main() {
        headers(); needs(); engines(); installers(); godot(); icons(); hostile()
        choice(); order(); names()
        print("windows program ok")
    }

    static func headers() {
        for (machine, name) in [(0x8664, "x64"), (0x14C, "x86")] {
            let p = try? WindowsProgram(exe(machine))
            check(p?.machine == machine && p?.subsystem == 2 && p?.isDotNet == false && p?.installer == nil, "\(name) reads")
        }
        check((try? WindowsProgram(exe(window: false)))?.subsystem == 3, "a console program")
        check((try? WindowsProgram(exe(0x14C, dotNet: true)))?.isDotNet == true, ".NET Framework")
        func refusal(_ d: Data) -> WindowsProgram.Refusal? { do { _ = try WindowsProgram(d); return nil } catch { return error as? WindowsProgram.Refusal } }
        let dos = Data("MZ".utf8) + Data(count: 58) + le(64)
        check(refusal(dos + Data("NE".utf8) + Data(count: 62)) == .sixteenBit, "Windows 3.1")
        for d in [Data(), Data("MZ".utf8), Data("A text that somebody named Game.exe".utf8), dos, dos + Data(count: 400)] {
            check(refusal(d) == .notWindows, "\(d.count) bytes that are no Windows program")
        }
        let whole = exe(sections: [("data", Data(count: 60_000))])
        check(refusal(whole.prefix(whole.count / 2)) == .damaged && refusal(whole.prefix(200)) == .damaged, "a download that stopped")
        var empty = exe()
        empty.replaceSubrange(328 + 16..<328 + 24, with: le(0) + le(0x7FFF_FFFF))
        check(refusal(whole.prefix(whole.count - 300)) == nil && refusal(empty) == nil, "a short last page, a section without data: Windows takes them")
        check(read((Data(count: 7) + exe(imports: ["love.dll"])).dropFirst(7)).missing(file: "a.exe") { _ in false } == .beside("love.dll"),
              "a piece of a larger Data")
        func version(_ name: String, _ key: String) -> String? {
            read(exe(resources: [(16, 1, Data(count: 42) + wide("ProductName\0\0\(name)\0FileDescription\0\0"))])).version(key)
        }
        check(version("Tiny Town ", "ProductName") == "Tiny Town" && version("", "ProductName") == nil, "version info")
        check(version("", "FileDescription") == nil && version("", "Nothing") == nil, "none")
        check(version(String(repeating: "a", count: 9000), "ProductName")?.count == 260, "a novel")
    }

    /// The DLLs a program can't start without.
    static func needs() {
        let engine: Set = ["kernel32.dll", "user32.dll"]
        func missing(_ dlls: [String], beside: Set<String> = []) -> WindowsProgram.Missing? {
            read(exe(imports: ["KERNEL32.dll", "api-ms-win-crt-heap-l1-1-0.dll"] + dlls)).missing(file: "Game.exe") { engine.union(beside).contains($0) }
        }
        check(missing(["USER32.dll"]) == nil, "only the engine's")
        check(missing(["UnityPlayer.dll"]) == .beside("UnityPlayer.dll"), "Unity's player, as the file spells it")
        check(missing(["UnityPlayer.dll"], beside: ["unityplayer.dll"]) == nil, "and beside it")
        for dll in ["MFC42.DLL", "mfc140u.dll", "MSVBVM60.DLL", "quartz.dll", "VCRUNTIME140D.dll"] {
            check(missing([dll]) == .inWindows(dll), "\(dll) is Windows' own")
        }
        check(missing(["MFC42.DLL", "SDL2.dll"]) == .beside("SDL2.dll"), "the game's file first: that can be helped")
        check(missing(["MFC42.DLL"], beside: ["mfc42.dll"]) == nil, "a game that brings it")
        // Before Windows games are set up nobody knows the engine's files: only a DLL that is a game's for certain is asked for
        func early(_ program: Data, _ beside: String...) -> WindowsProgram.Missing? { read(program).missing(file: "Game.exe") { beside.contains($0) ? true : nil } }
        for dll in ["UnityPlayer.dll", "nw_elf.dll", "ffmpeg.dll", "love.dll", "steam_api64.dll"] {
            check(early(exe(imports: ["KERNEL32.dll", "SDL2.dll", dll])) == .beside(dll) && early(exe(imports: [dll]), dll.lowercased()) == nil, "\(dll), early")
        }
        check(early(exe(imports: ["KERNEL32.dll", "SDL2.dll", "MFC42.DLL"])) == nil, "the engine may have them")
        check(early(exe(sections: [("pck", Data(count: 8))])) == .beside("Game.pck") && early(exe(sections: [(".rdata", wide("data.win"))])) == .beside("data.win"), "Godot, GameMaker, early")
        check(early(exe(resources: [(10, 201, wide("Arena\\Arena.exe\0"))])) == .beside("Arena.exe") && early(exe(delayed: ["librenpython.dll"])) == .beside("lib"), "folders, early")
        check(early(exe(sections: [(".data", Data(count: 16) + dotNet)])) == .beside("Game.dll"), ".NET 5 and later, early")
        check(early(exe(sections: [(".data", Data(count: 16) + dotNet)]), "game.dll") == .inWindows("hostfxr.dll"), "and .NET itself")
        check(missing(["a\nb.dll"]) == nil && missing([String(repeating: "a", count: 300) + ".dll"]) == .beside(String(repeating: "a", count: 260)),
              "names are shown to the player: no line breaks, no novels")
    }

    /// The mark of .NET 5's starter.
    static let dotNet = Data([0x8B, 0x12, 0x02, 0xB9, 0x6A, 0x61, 0x20, 0x38, 0x72, 0x7B, 0x93, 0x02, 0x14, 0xD7, 0xA0, 0x32,
                              0x13, 0xF5, 0xB9, 0xE6, 0xEF, 0xAE, 0x33, 0x18, 0xEE, 0x3B, 0x2D, 0xCE, 0x24, 0xB3, 0x6A, 0xAE])

    /// Starters that look for their engine's files on their own: alone, with those files, and with everything inside.
    static func engines() {
        func missing(_ program: Data, _ beside: String..., file: String = "Dash.v2.exe") -> WindowsProgram.Missing? {
            read(program).missing(file: file) { beside.contains($0) }
        }
        let inside = Data(count: 100_000)                                                   // a game packed behind its program
        // Godot: its pack in the "pck" section, behind the program or beside it
        let pack = godotPack(4)
        for (section, what) in [(Data(count: 8), "empty"), (Data("something else".utf8), "no Godot pack")] {
            let alone = exe(sections: [("pck", section)])
            check(missing(alone) == .beside("Dash.v2.pck"), "Godot, section \(what)")
            check(missing(alone, "dash.v2.pck") == nil && missing(alone, "dash.v2.exe.pck") == nil, "Godot, pack beside")
            check(missing(alone + behind(pack)) == nil, "Godot, pack behind the program")
            check(missing(alone + behind(Data(count: 60))) == .beside("Dash.v2.pck"), "Godot, no pack behind it but the mark")
        }
        check(missing(exe(sections: [("pck", pack)])) == nil && missing(exe(sections: [("pck", Data(count: 5) + pack)])) == nil, "Godot, pack inside")
        // GameMaker
        let maker = exe(sections: [(".rdata", Data(count: 99) + wide("data.win"))])
        check(missing(maker) == .beside("data.win") && missing(maker, "data.win") == nil, "GameMaker")
        check(missing(maker + inside) == nil, "GameMaker in one file")
        check(missing(exe(sections: [(".rdata", wide("data.win")), (".enigma1", inside)])) == nil, "GameMaker in Enigma Virtual Box")
        check(missing(exe(sections: [(".rsrc", wide("data.win")), (".text", wide("data.win"))])) == nil, "the words in a picture or in code")
        // Unity before 2017.2, RPG Maker XP to VX Ace, Defold, Java's packr and jpackage: their starters' own words
        for (words, needed) in [(Data("_Data'\r\nfolder next to the executable".utf8), "Dash.v2_Data"), (Data("RGSSGameMain".utf8), "Dash.v2.ini"),
                                (Data("build/default/game.projectc".utf8), "game.projectc"),
                                (Data("jrePath".utf8), "Dash.v2.json"), (wide("bin\\jli.dll"), "app")] {
            let starter = exe(0x14C, sections: [(".rdata", Data(count: 31) + words + Data(count: 9))])
            check(missing(starter) == .beside(needed) && missing(starter, needed.lowercased()) == nil, "a starter that needs \(needed)")
        }
        // Unreal: the starter names the real program, some folders down
        let unreal = exe(resources: [(10, 201, wide("Arena\\Binaries\\Win64\\Arena-Win64-Shipping.exe\0"))])
        check(missing(unreal) == .beside("Arena-Win64-Shipping.exe") && missing(unreal, "arena") == nil, "Unreal")
        check(missing(exe(resources: [(10, 201, wide("Some text\0"))])) == nil, "the same place, not Unreal")
        // Electron, NW.js (RPG Maker MV and MZ) and LÖVE name a DLL of theirs; LÖVE's game is a .zip behind the program
        for dll in ["ffmpeg.dll", "nw_elf.dll", "love.dll"] {
            check(missing(exe(imports: [dll], tail: inside)) == .beside(dll) && missing(exe(imports: [dll]), dll) == nil, dll)
        }
        let renpy = exe(delayed: ["librenpython.dll"])
        check(missing(renpy) == .beside("lib") && missing(renpy, "lib") == nil, "Ren'Py")
        // .NET 5 and later: a starter for <name>.dll, which needs .NET's own files too; or all of it in one file
        let net = exe(sections: [(".data", Data(count: 16) + dotNet)])
        check(missing(net) == .beside("Dash.v2.dll") && missing(net, "dash.v2.dll") == .inWindows("hostfxr.dll"), ".NET 5 and later")
        check(missing(net, "dash.v2.dll", "hostfxr.dll") == nil, "and with its own .NET")
        check(missing(exe(sections: [(".data", Data(count: 8) + le(90_000) + le(0) + dotNet)])) == nil, ".NET in one file")
        // PyInstaller: its Python is in the archive behind the program, or in _internal (older: beside it)
        let one = exe(tail: pyInstaller(["base_library.zip", "python311.dll"])), folder = exe(tail: pyInstaller(["game"]))
        check(missing(one) == nil && missing(one + Data(count: 9000)) == nil, "PyInstaller in one file, also signed")
        check(missing(folder + pyInstaller(["python311.dll"])) == nil, "and with another such program inside: the last record counts")
        check(missing(folder) == .beside("python311.dll"), "PyInstaller with a folder")
        check(missing(folder, "_internal") == nil && missing(folder, "python311.dll") == nil, "and with it")
        // launch4j: a .jar in an .exe. It starts the Java in the folder it names, else an installed one
        func java(_ path: String) -> Data { exe(resources: [(10, 1, Data(path.utf8))] + [102, 103, 104].map { (10, $0, Data("error\0".utf8)) }, tail: inside) }
        check(missing(java(".\\runtime\\jre\0")) == .beside("runtime") && missing(java("runtime\\jre\0"), "runtime") == nil, "Java beside it")
        for path in ["\0", "%JAVA_HOME%;%PATH%\0", "C:\\Java\0"] { check(missing(java(path)) == .inWindows("javaw.exe"), "an installed Java: \(path)") }
    }

    static func installers() {
        func inno(_ version: Int, data: Int) -> Data {
            exe(resources: [(10, 11111, Data("rDlPtS".utf8) + Data(count: 6) + le(version) + Data(count: version == 2 ? 32 : 20) + le(data) + Data(count: 12))])
        }
        func nsis(_ flags: Int) -> WindowsProgram { read(exe(0x14C, tail: le(flags) + Data([0xEF, 0xBE, 0xAD, 0xDE]) + Data("NullsoftInst".utf8) + Data(count: 90_000))) }
        for version in [1, 2] {
            check(read(inno(version, data: 4096)).installer == .inno && read(inno(version, data: 4096)).missing(file: "setup.exe") { _ in false } == nil, "Inno Setup")
            check(read(inno(version, data: 0)).missing(file: "setup.exe") { _ in false } == .beside("setup-1.bin"), "Inno Setup, its data beside it")
        }
        check(read(exe(resources: [(10, 11111, Data(count: 64))])).installer == nil, "the same place, no Inno Setup")
        check(nsis(0).installer == .nsis && nsis(8).installer == .nsis && nsis(1).installer == nil, "NSIS, not its uninstaller")
        check(nsis(4).installer == nil && nsis(2).installer == nil && nsis(4).missing(file: "Tiny Town.exe") { _ in false } == nil,
              "a game packed with NSIS (Electron's portable .exe)")
        check(read(exe(sections: [(".wixburn", Data(count: 8))])).installer == .other, "WiX")
        for head in [Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]), Data("\u{FEFF};!@Install@!UTF-8!".utf8), Data("Rar!\u{1A}\u{7}".utf8)] {
            check(read(exe(tail: head + Data(count: 90))).installer == .other, "a self-extracting archive")
            check(read(exe(sections: [(".rdata", head)])).installer == nil, "a game that can read such archives")
        }
        check(read(exe(tail: Data("PK\u{3}\u{4}".utf8) + Data(count: 90))).installer == nil, "a .zip behind a program: LÖVE's games")
    }

    static func godot() {
        func major(_ program: Data, _ pack: Data? = nil) -> Int? { WindowsProgram.godotMajor(program: program, pack: pack) }
        for v in [3, 4] {
            let pack = godotPack(v), empty = exe(sections: [("pck", Data(count: 8))])
            check(major(exe(sections: [("pck", pack)])) == v && major(exe(sections: [("pck", Data(count: 3) + pack)])) == v, "Godot \(v) in its section")
            check(major(empty + behind(pack)) == v && major(exe() + behind(pack)) == v, "Godot \(v) behind the program")
            check(major(empty, pack) == v && major(empty, pack.prefix(20)) == v, "Godot \(v) beside it")
            check(major(exe(sections: [("pck", pack)]), godotPack(7 - v)) == v, "the pack inside comes first, as in Godot")
        }
        let empty = exe(sections: [("pck", Data(count: 8))]), pack4 = godotPack(4)
        check(major(empty) == nil && major(exe()) == nil && major(Data()) == nil && major(empty, Data("GDPC".utf8)) == nil, "no pack")
        check(major(empty, Data("PCK4".utf8) + pack4.dropFirst(4)) == nil && major(exe(sections: [(".rdata", pack4)])) == nil, "not a pack")
        for size in [Data(repeating: 0xFF, count: 8), le(1 << 40, 8), Data(count: 7) + Data([0x80])] {
            check(major(exe() + pack4 + size + Data("GDPC".utf8)) == nil, "a size that can't be")
        }
    }

    static func icons() {
        // 256 pixels as a PNG, 48 as a 32-bit bitmap, 32 with 16 colours: left half clear, right half red, in the last a darker one
        let big = png(256, clear: 128), alpha = bitmap(48, 32), old = bitmap(32, 4)
        func icon(_ pictures: [Data]) -> Data? { read(exe(resources: iconGroup(pictures))).icon() }
        for (pictures, side, red, what) in [([alpha, big, old], 256, 255, "PNG"), ([old, alpha], 48, 255, "32-bit bitmap"), ([old], 32, 128, "16 colours"),
                                            ([old, bitmap(32, 32), old], 32, 255, "the one with more colours")] {
            guard let made = icon(pictures), let (width, pixel) = pixels(made) else { check(false, "an icon from a \(what)"); return }
            check(made.starts(with: [0x89, 0x50, 0x4E, 0x47]) && width == side, "\(what): a PNG of \(side) pixels")
            check(pixel(side / 4, side / 2)[3] == 0 && pixel(side * 3 / 4, side / 2) == [UInt8(red), 0, 0, 255], "\(what): clear left, red and solid right")
        }
        check(icon([png(16, clear: 16)]) == nil && icon([]) == nil && read(exe()).icon() == nil, "nothing to show")
        check(read(exe(resources: iconGroup([old], named: true))).icon().flatMap(pixels)?.0 == 32, "an icon with a name instead of a number")
        check(icon([png(1100, clear: 9), old]).flatMap(pixels)?.0 == 32 && icon([png(1100, clear: 9)]) == nil, "no icon is that large: passed over before it is decoded")
    }

    static let tables = 64 + 24 + 112       // where a 64-bit program's list of tables is
    static func hostile() {
        func all(_ d: Data) {
            guard let p = try? WindowsProgram(d) else { return }
            _ = (p.isDotNet, p.installer, p.missing(file: "a.exe") { _ in false }, p.icon(), p.version("ProductName"), WindowsProgram.godotMajor(program: d, pack: d))
        }
        let rich = exe(imports: ["KERNEL32.dll", "SDL2.dll"], delayed: ["a.dll"],
                       resources: iconGroup([png(32, clear: 8), bitmap(16, 32)]) + [(10, 201, wide("a\\b.exe\0")), (16, 1, wide("ProductName\0Tiny\0"))],
                       sections: [(".rdata", wide("data.win")), ("pck", godotPack(4))], tail: behind(godotPack(4)))
        // Tables that point at themselves, and numbers that would overflow
        for (table, target) in [(1, 0x3000), (2, 0x3000), (1, 64), (2, 64), (13, 0xFFFF_FFFF), (2, 0x7FFF_FFFF), (1, 0xFFFF_FFF0)] {
            var d = rich
            d.replaceSubrange(tables + table * 8..<tables + table * 8 + 4, with: le(target))
            all(d)
        }
        // A resource table that is its own child; one that is far too large to look through or to copy
        all(exe(rawResources: { _ in Data(count: 12) + le(0xFFFF, 2) + le(0xFFFF, 2) + le(14) + le(1 << 31) + le(3) + le(1 << 31) }))
        check(read(exe(resources: [(16, 1, wide("ProductName\0Tiny\0") + Data(count: 17 << 20))])).version("ProductName") == nil, "17 MB of version info")
        let start = Date(), d = busy()
        all(d)
        check(read(d).missing(file: "a.exe") { _ in true } == nil && Date().timeIntervalSince(start) < 5, "a file made to keep the reader busy")
        // 64 icons that are all the same 15 MB: looked at one after the other, not all kept
        let group = le(0, 2) + le(1, 2) + le(64, 2) + [Data](repeating: Data(count: 12) + le(1, 2), count: 64).joined()
        let heavy = exe(resources: [(3, 1, le(40) + le(16) + Data(count: 15 << 20)), (14, 1, group)]), before = peak()
        check(read(heavy).icon() == nil && peak() - before < 200 << 20, "one picture 64 times: \((peak() - before) >> 20) MB")
        var random = SystemNumbers(seed: 42)
        for i in 0..<2000 {
            var d = i % 4 == 0 ? rich.prefix(Int.random(in: 0...rich.count, using: &random)) : rich
            for _ in 0..<(i % 4 == 0 ? 0 : 1 << (i % 9)) where !d.isEmpty {
                // Mostly in the headers and tables: a changed pixel tells nothing
                let at = Int.random(in: 0..<(Bool.random(using: &random) ? min(0x600, d.count) : d.count), using: &random)
                d[at] = [0, 0xFF, 0x80, UInt8.random(in: 0...255, using: &random)].randomElement(using: &random)!
            }
            all(d)
        }
    }

    /// The most memory this check has used so far.
    static func peak() -> Int {
        var use = rusage()
        getrusage(RUSAGE_SELF, &use)
        return use.ru_maxrss
    }

    /// 65,535 icons, each to be found among 131,070 entries; two million DLLs with long names; 88 sections that are all the
    /// same 40 MB.
    static func busy() -> Data {
        let icons = [le(0), le(65_535, 2)].reduce(Data(), +) + [Data](repeating: Data(count: 12) + le(9, 2), count: 65_535).joined()
        func resources(_ base: Int) -> Data {
            let types = [Data(count: 14), le(2, 2), le(3), le(96 + icons.count | 1 << 31), le(14), le(32 | 1 << 31)]
            let group = [Data(count: 14), le(1, 2), le(1), le(56 | 1 << 31), Data(count: 14), le(1, 2), le(0), le(80)]
            return (types + group + [le(base + 96), le(icons.count), Data(count: 8), icons, Data(count: 12), le(0xFFFF_FFFF)]).reduce(Data(), +)
        }
        var dlls = Data(count: 12) + le(43 << 20) + Data(count: 4)
        for _ in 0..<21 { dlls += dlls }
        var d = exe(rawResources: resources, sections: [("big", dlls + Data(repeating: 0x61, count: 900))] + (0..<87).map { ("s\($0)", Data()) })
        d.replaceSubrange(tables + 8..<tables + 12, with: le(3 << 20))
        let first = 64 + 24 + 240
        for i in 3..<90 { d.replaceSubrange(first + i * 40 + 16..<first + i * 40 + 24, with: Data(d[first + 96..<first + 104])) }
        return d
    }

    // MARK: the choice

    /// What is chosen from these files, Mac apps as "Mac:...". "#console" and "#32" are what a program's header says. Asked four
    /// times, with the headers (a folder) and without (a .zip's list), in two orders: always the same answer.
    static func check(_ folder: String, _ files: [String], _ wanted: [String], _ what: String) {
        for headers in [true, false] {
            for list in [files, files.reversed()] {
                let got = chosen(folder, list, headers)
                check(got == wanted, "\(what), \(headers ? "folder" : ".zip"): \(got)")
            }
        }
    }
    static func chosen(_ folder: String, _ files: [String], _ headers: Bool) -> [String] {
        GameChoice.programs(files.map { f in
            let path = f.components(separatedBy: "#")[0]
            return headers ? .init(path: path, size: 0, window: !f.contains("#console"), x64: !f.contains("#32")) : .init(path: path, size: 0)
        }, named: folder).map { ($0.mac ? "Mac:" : "") + $0.path }
    }

    static func choice() {
        // How engines lay out what they export. "x": a folder's name that says nothing, so only the files do
        check("x", ["Cave Run/Cave Run.exe", "Cave Run/UnityPlayer.dll", "Cave Run/UnityCrashHandler64.exe", "Cave Run/Cave Run_Data/app.info"],
              ["Cave Run/Cave Run.exe"], "Unity")
        check("x", ["Game.exe", "notification_helper.exe", "nw.dll", "www/index.html"], ["Game.exe"], "RPG Maker MV")
        check("Windows", ["Arena.exe", "Arena/Binaries/Win64/Arena-Win64-Shipping.exe", "Engine/Extras/Redist/en-us/UEPrereqSetup_x64.exe#32",
                          "Engine/Binaries/Win64/CrashReportClient.exe", "Engine/Binaries/Win64/EpicWebHelper.exe"], ["Arena.exe"], "Unreal")
        check("x", ["Arena.exe", "Proto/Binaries/Win64/Proto-Win64-Shipping.exe"], ["Arena.exe"], "Unreal, the project under another name")
        check("x", ["Tale-1.0-pc/Tale.exe", "Tale-1.0-pc/Tale-32.exe#32", "Tale-1.0-pc/lib/py3-windows-x86_64/python.exe#console",
                    "Tale-1.0-pc/lib/py3-windows-x86_64/pythonw.exe", "Tale-1.0-pc/lib/py3-windows-x86_64/Tale.exe"], ["Tale-1.0-pc/Tale.exe"], "Ren'Py")
        check("x", ["Dig.exe", "Dig.console.exe#console", "Dig.pck"], ["Dig.exe"], "Godot with its console wrapper")
        check("x", ["blocks/love.exe", "blocks/lovec.exe#console", "blocks/blocks.exe", "blocks/love.dll"], ["blocks/blocks.exe"], "LÖVE")
        check("x", ["Tiny Town.exe", "resources/elevate.exe#32"], ["Tiny Town.exe"], "Electron")
        check("x", ["Miner.exe", "jre/bin/javaw.exe", "jre/bin/java.exe#console", "_jvm/bin/jfr.exe#console"], ["Miner.exe"], "Java")
        // Builds of one game: the 64-bit Intel one
        check("x", ["win32/Game.exe#32", "win64/Game.exe"], ["win64/Game.exe"], "two folders")
        check("x", ["Game32.exe#32", "Game64.exe"], ["Game64.exe"], "one folder")
        check("x", ["x86.exe#32", "x64.exe"], ["x64.exe"], "nothing but that in their names")
        check("x", ["Dash-win32-ia32/Dash.exe#32", "Dash-win32-x64/Dash.exe"], ["Dash-win32-x64/Dash.exe"], "Electron's names for them")
        check("x", ["Dash64/win32/Dash.exe#32", "Dash64/x64/Dash.exe"], ["Dash64/x64/Dash.exe"], "the word next to the program")
        check("x", ["Dash-arm64.exe", "Dash-x64.exe"], ["Dash-x64.exe"], "Windows on ARM")
        check("x", ["Dash.exe", "windows/Dash.exe"], ["Dash.exe"], "the same twice: the upper one")
        check("x", ["win/Dash.exe", "windows/Dash.exe"], ["win/Dash.exe"], "always the same one")
        check("x", ["64/Grim.exe", "Grim.exe#32", "Assets.exe#32", "engine.dll"], ["64/Grim.exe", "Assets.exe"], "the other build further down")
        check("x", ["Doom/Doom.exe", "Doom 64/Doom.exe", "Race2064.exe", "Race20.exe"],
              ["Doom 64/Doom.exe", "Doom/Doom.exe", "Race20.exe", "Race2064.exe"], "a 64 that is part of a name")
        check("x", ["v1.0/Racer.exe", "v1.1/Racer.exe"], ["v1.0/Racer.exe", "v1.1/Racer.exe"], "two versions")
        check("DOOM", ["DOOMx64.exe", "DOOMx64vk.exe"], ["DOOMx64.exe", "DOOMx64vk.exe"], "two ways to draw: the player knows")
        // The folder's name
        check("Racer Demo", ["RacerHD.exe", "Racer.exe", "Racer_old.exe"], ["Racer.exe"], "the game is called so")
        check("Pokémon Quest", ["Mapper.exe", "pokemonquest.exe"], ["pokemonquest.exe"], "written another way")
        check("Racer", ["Settings.exe", "bin/x64/Racer.exe", "bin/Mapper.exe"], ["bin/x64/Racer.exe"], "further down")
        check("Racer", ["v1.0/Racer.exe", "v1.1/Racer.exe", "Mapper.exe"], ["Mapper.exe", "v1.0/Racer.exe", "v1.1/Racer.exe"], "twice: ask")
        check("Dungeon Editor", ["DungeonEditor.exe", "Dungeon.exe"], ["DungeonEditor.exe"], "a game that sounds like a tool")
        check("CrashReport Tycoon", ["CrashReport Tycoon.exe", "UnityCrashHandler64.exe"], ["CrashReport Tycoon.exe"], "a game that sounds like a helper")
        check("Crash Pad v1.2.exe", ["Crash Pad v1.2.exe"], ["Crash Pad v1.2.exe"], "and by itself, its version in its name")
        check("", ["!!!.exe", "Racer.exe"], ["!!!.exe", "Racer.exe"], "names without a letter")
        // Tools
        check("x", ["RogueLauncher.exe", "unins000.exe", "winsetup.exe", "Adventure.exe"], ["Adventure.exe"], "beside the game")
        check("x", ["GAME.EXE", "Observer.exe"], ["GAME.EXE", "Observer.exe"], "\"server\" is not a word in it")
        check("x", ["Racer.exe", "Extras/LevelEditor.exe", "Old/Racer.exe"], ["Racer.exe"], "a tool and a copy below the game")
        check("x", ["steam/Racer.exe", "platform/steam/Racer.exe"], ["steam/Racer.exe"], "a copy in a longer path")
        check("x", ["Racer.exe", "SDL2.dll", "Mods/Mods.exe"], ["Racer.exe"], "in a game's folder all is the game's")
        check("x", ["bin/Racer.exe", "_redist/PhysX.exe", "recomp/tools/clang.exe"], ["bin/Racer.exe"], "folders of extras")
        check("x", ["redist/Penumbra.exe", "redist/SDL.dll"], ["redist/Penumbra.exe"], "a game in such a folder")
        check("x", ["Settings.exe", "a.dll", "bin/x64/Racer.exe"], ["bin/x64/Racer.exe", "Settings.exe"], "a tool above the game: open")
        check("x", ["UnityCrashHandler64.exe", "a.dll", "bin/Racer.exe"], ["bin/Racer.exe"], "a helper above it: not")
        check("x", ["setup_racer_1.0.exe", "Read me.txt"], ["setup_racer_1.0.exe"], "an installer")
        check("x", ["mine.jar", "jre/bin/java.exe#console", "jre/bin/javaw.exe", "jre/bin/kinit.exe#console", "unins000.exe"], [], "no game: a .jar and its Java")
        check("x", ["Dash.x86_64", "Dash.sh", "Dash.exe.config", "exe"], [], "no program")
        // Several games: never just the one nearest the top
        check("Files", ["Solo.exe", "Win Game/game.exe", "Many/a/b.exe"], ["Many/a/b.exe", "Solo.exe", "Win Game/game.exe"], "a whole storage")
        check("Files", ["Cave Run/Cave Run.exe", "Cave Run/Mapper.exe", "Hero Quest/Game.exe", "Hero Quest/nw.dll"],
              ["Cave Run/Cave Run.exe", "Hero Quest/Game.exe"], "one of each")
        check("Files", ["Solo.exe", "dxgi.dll", "Cave Run/Cave Run.exe", "Cave Run/UnityPlayer.dll", "Dig/Dig.exe", "Dig/Dig.pck", "Hero/Game.exe", "Hero/nw.dll"],
              ["Cave Run/Cave Run.exe", "Dig/Dig.exe", "Hero/Game.exe", "Solo.exe"], "a stray .dll among them")
        check("Files", ["Game.exe", "Hero Quest/Game.exe"], ["Game.exe", "Hero Quest/Game.exe"], "two games of one name that says nothing")
        // Mac apps
        check("Dash", ["Dash.exe", "a.dll", "Mac/Dash.app/Contents/Info.plist"], ["Mac:Mac/Dash.app", "Dash.exe"], "both kinds, the Mac one first")
        check("x", ["Dash 1.0/Mac/Dash.app/Contents/MacOS/Dash"], ["Mac:Dash 1.0/Mac/Dash.app"], "an app two folders down")
        check("x", ["Dash.app/Contents/Info.plist", "Dash.app/Contents/Frameworks/Extra.app/Contents/Info.plist", "Dash.app/Contents/Resources/c/Dash.exe",
                    "Crash Reporter.app/Contents/Info.plist", "Uninstall Dash.app/Contents/Info.plist"], ["Mac:Dash.app"], "what is in an app, and its helpers")
        check("x", ["Dash.exe", "bin/addoninstaller.app/Contents/Info.plist"], ["Dash.exe"], "a Mac tool in a Windows game")
        check("x", ["Dash-arm64/Dash.app/Contents/Info.plist", "Dash-x64/Dash.app/Contents/Info.plist"],
              ["Mac:Dash-arm64/Dash.app", "Mac:Dash-x64/Dash.app"], "two builds for the Mac")
        check("x", ["Dash.app/Info.plist", "Dash.app/Base.lproj/Info.plist", "Dash.app/Dash.exe", "Old.app/Contents/Resources/a.png"], [], "an iPhone app, half an app")
        check("x", ["Dash/\u{308}Racer.exe", "Dash/Racer.exe"], ["Dash/Racer.exe", "Dash/\u{308}Racer.exe"], "a / with an accent behind it")
        check("x", ["Dash.exe", "._Dash.exe", "__MACOSX/Dash.exe", "__MACOSX/Dash.app/Contents/Info.plist"], ["Dash.exe"], "Finder's leftovers")
        // Only a header tells these
        for (files, wanted, what) in [
            (["Rogue.exe", "mapconv.exe#console", "bin/pack.exe#console"], ["Rogue.exe"], "console programs beside and below a game"),
            (["Game.exe#console", "Settings.exe"], ["Game.exe", "Settings.exe"], "a game that is a console program"),
            (["Racer.exe#console", "Config.exe#console"], ["Racer.exe"], "nothing but console programs"),
            (["Conv.exe#console", "a.dll", "bin/Racer.exe"], ["bin/Racer.exe", "Conv.exe"], "a console program above the game: open"),
            (["Dash64.exe#32", "Dash32.exe"], ["Dash32.exe"], "a wrong name"),
        ] { check(chosen("x", files, true) == wanted, "\(what): \(chosen("x", files, true))") }
    }

    static func order() {
        let sizes: [(String, Int64)] = [("Config.exe", 900), ("A.exe", 5), ("B.exe", 700), ("C.exe", 60)]
        check(GameChoice.programs(sizes.map { .init(path: $0.0, size: $0.1) }, named: "x").map(\.path) == ["B.exe", "C.exe", "A.exe", "Config.exe"], "large ones first, tools last")
        // A .zip that lists 60,000 programs; paths no phone could store
        let many = (0..<60_000).map { GameChoice.File(path: "a/b\($0 % 700)/c/d\($0 % 90)/e\($0).exe", size: 1) } + [.init(path: "a/z.exe", size: 1)], start = Date()
        check(GameChoice.programs(many, named: "x").contains { $0.path == "a/z.exe" } && Date().timeIntervalSince(start) < 10, "a long list")
        for path in [String(repeating: "a/", count: 40) + "a.exe", String(repeating: "a", count: 5000) + ".exe"] {
            check(GameChoice.programs([.init(path: path, size: 1)], named: "a").isEmpty, "a path of \(path.count) letters")
        }
    }

    static func names() {
        for (file, program, wanted) in [
            ("MyGame_v1.2_Win64.zip", nil, "My Game"), ("game-1.3-win.zip", nil, "game"), ("butterfly_soup_2-1.4-win.zip", nil, "butterfly soup 2"),
            ("Celeste (1).zip", nil, "Celeste"), ("7 Days.exe", nil, "7 Days"), ("UFO 50 v1.0.exe", nil, "UFO 50"), ("2048.exe", nil, "2048"),
            ("Baba Is You.exe", nil, "Baba Is You"), ("東方紅魔郷.exe", nil, "東方紅魔郷"), ("Portal 2", nil, "Portal 2"), ("Mr. Shifty", nil, "Mr. Shifty"), ("F.E.A.R.exe", nil, "F.E.A.R"),
            ("Half-Life.exe", nil, "Half-Life"), ("cave-run-windows-64-bit.zip", nil, "cave run"), ("CaveRun-win32-x64", nil, "Cave Run"),
            ("Cave.Run.v2023.08.31", nil, "Cave Run"), ("Cave Run (Windows 64-bit) [v1.2].zip", nil, "Cave Run"), ("Cave Run (Demo).zip", nil, "Cave Run (Demo)"), ("Dead Space (2023)", nil, "Dead Space (2023)"),
            ("Super Mario 64.exe", nil, "Super Mario 64"), ("Racer2.exe", nil, "Racer 2"), ("Racer v2.zip", nil, "Racer"), ("Racer V2", nil, "Racer V2"),
            ("MyGame-Setup-1.0.0.exe", nil, "My Game"), ("Cave-Run-Deluxe.exe.zip", nil, "Cave Run Deluxe"), ("dash-win32-ia32", nil, "dash"),
            ("HoloCure - Save the Fans", nil, "HoloCure - Save the Fans"), ("BALLxPIT", nil, "BALLxPIT"), ("th06.exe", nil, "th06"),
            ("Formula 1 2015", nil, "Formula 1 2015"), ("First Release", nil, "First Release"),
            ("NieRAutomata", nil, "NieR Automata"), ("setup_racer_1.3.4_(64bit)_(59857).exe", nil, "racer"), ("racer_1_0_3.exe", nil, "racer"), ("racer-0.9-beta-win.zip", nil, "racer"),
            ("Tale-1.0-pc.zip", "Tale-1.0-pc/Tale.exe", "Tale"), ("Dash.app", nil, "Dash"),
            // A name that only says what kind of copy it is gives way to the program's
            ("WindowsNoEditor", "Dusk.exe", "Dusk"), ("Build", "bin/CaveRun.exe", "Cave Run"), ("x64", "Dusk.exe", "Dusk"), ("Windows.zip", "Dusk.exe", "Dusk"),
            ("win-unpacked", "Tiny Town.exe", "Tiny Town"), ("build (3).zip", "Dusk.exe", "Dusk"), ("Archive.zip", "Hero_Quest/www/Game.exe", "Hero Quest"),
            ("Archive.zip", "Hero_Quest/Racer.exe", "Racer"), ("Documents", "Racer.exe", "Racer"), ("Desktop", "bin/Racer.exe", "Racer"), ("My Games", "Racer.exe", "Racer"),
            ("GOG Games", "Hero Quest/bin/Game.exe", "Hero Quest"), ("Program Files (x86)", "Racer/Racer.exe", "Racer"), ("common", "Racer.exe", "Racer"),
            ("Archive.zip", "Binaries/Win64/Game.exe", "Game"), ("Cave Run", "Game.exe", "Cave Run"), ("Build", "Game.exe", "Game"),
            ("windows-2.zip", "Dusk.exe", "Dusk"), ("Game 2.zip", "Hero Quest/Game.exe", "Hero Quest"), ("Racer-2.exe", nil, "Racer-2"),     // a second download's number
            ("Run 3", "game.exe", "Run 3"), ("Run 3", "Hero Quest/game.exe", "Hero Quest"),        // or a title, if nothing says more
            ("Setup 2.zip", "Game.exe", "Game"), ("Installer 3", "Game.exe", "Game"),              // but these are never one
            ("windows 2.zip", "Game.exe", "Game"), ("Archive 2.zip", "Game.exe", "Game"), ("New Folder 2", "Game.exe", "Game"), ("Setup_x64 2.zip", "Setup.exe", "Setup"),
            ("Setup 2.exe", "Setup 2.exe", "Setup 2"), ("\u{265E} 64.zip", "Game.exe", "\u{265E} 64"), ("Final Run.zip", "Dusk.exe", "Final Run"),
            // Several such words, or a version
            ("WindowsBuild.zip", "Dusk.exe", "Dusk"), ("PC Build", "Game.exe", "Game"), ("Final Build 2.zip", "Dusk.exe", "Dusk"), ("v1.0.zip", "Dusk.exe", "Dusk"),
            ("1.0.0.zip", "Game.exe", "Game"), ("x86_64.zip", "Dusk.exe", "Dusk"), ("Archive.zip", "v1.0/Game.exe", "Game"),
            // The number of a second download stands behind the version, or behind a title's own number that the .zip's folder has, too
            ("racer-1.0 2.zip", "Game.exe", "racer"), ("racer-1.0-2.zip", "Game.exe", "racer"), ("racer_v1.2_win64 2.zip", nil, "racer"),
            ("Cave Run (Windows 64-bit) 2.zip", nil, "Cave Run"), ("Hero Quest 2 2.zip", "Hero Quest 2/Game.exe", "Hero Quest 2"),
            ("Hero_Quest_2-2.zip", "Hero Quest 2/Game.exe", "Hero Quest 2"), ("racer-1-2.zip", "Game.exe", "racer"), ("1945-2.zip", "Game.exe", "1945"), ("1945-1-2.zip", "Game.exe", "1945"),
            ("Run-1-2.zip", "Moth.exe", "Moth"), ("404_1_0_2.zip", "start.exe", "404"),
            // Programs that are called the same in every game of an engine
            ("Windows.zip", "Racer/Binaries/Win64/Racer-Win64-Shipping.exe", "Racer"), ("Archive.zip", "Hero Quest/RPG_RT.exe", "Hero Quest"),
            // Joined emoji and letters stay so. Nothing else that is invisible does, nor a joiner that joins nothing
            ("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} Family.zip", nil, "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} Family"), ("می\u{200C}خواهم.exe", nil, "می\u{200C}خواهم"),
            ("a\u{200B}b\u{FEFF}c\u{200F}.exe", nil, "a b c"), ("\u{200D}Dash\u{200C}.exe", nil, "Dash"), ("\u{200C}\u{200D}", "Dusk.exe", "Dusk"), ("\u{200D}", nil, "Game"),
            // What no name may be
            ("", nil, "Game"), (".zip", nil, "Game"), ("..", "...exe", "Game"), ("/", nil, "Game"), ("___", "Dusk.exe", "Dusk"), (".hidden.exe", nil, "hidden"),
            ("a:b\\c\u{7}\n?.exe", nil, "a b c"), ("\u{202E}exe.Dash.exe", nil, "exe Dash"), ("Mac/\u{308}Dash.app", nil, "Dash"),
        ] as [(String, String?, String)] {
            let got = GameChoice.name(file, program: program)
            check(got == wanted && isGood(got), "the name of \(file): \(got)")
        }
        var random = SystemNumbers(seed: 7)
        let pieces = ["/", "\\", ":", ".", "..", " ", "-", "_", "(", ")", "\u{301}", "\u{202E}", "\u{200B}", "\u{200C}", "\u{200D}", "\0", "\n", "\u{2028}", "é", "郷", "👨‍👩‍👧", "A", "a", "7", "v1.2", "win", "x64", "demo", ".exe", ".zip"]
        for _ in 0..<3000 {
            let made = (0..<Int.random(in: 0...12, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            check(isGood(GameChoice.name(made, program: Bool.random(using: &random) ? made : nil)), "a name from \(made.debugDescription)")
        }
        for long in [String(repeating: "Very ", count: 90) + ".exe", "e" + String(repeating: "\u{301}", count: 5000), String(repeating: "郷", count: 300)] {
            check(isGood(GameChoice.name(long)), "a name of \(long.count) letters")
        }
        // Names made to keep the patterns busy: a list can have a thousand of them
        for s in ["1.", "1-", "v1", "(", " win", "win-", "a-", "A", "_", " ", "-", ".", "- "] {
            let start = Date(), long = String(repeating: s, count: 290 / s.count)
            for i in 0..<20 { _ = GameChoice.name(long + "x\(i)") }
            _ = GameChoice.name(String(repeating: s, count: 100_000))
            let files = (0..<10).flatMap { ["\(long)x\($0)/A.exe", "\(long)x\($0)/B.exe", "\(long)\(long)\(long)\($0).exe"] }
            _ = GameChoice.programs(files.map { GameChoice.File(path: $0, size: 1) }, named: "x")
            check(Date().timeIntervalSince(start) < 1, "names of \(s.debugDescription) take \(Date().timeIntervalSince(start)) s")
        }
    }

    /// Good as a folder's name on both systems. An accent at the start would hide the "/" before it from a string's own functions.
    static func isGood(_ name: String) -> Bool {
        let all = Array(name.unicodeScalars), never = Set("/\\:*?\"<>|".unicodeScalars), joiners = "\u{200C}\u{200D}".unicodeScalars
        return !all.isEmpty && name.count <= 100 && name.utf8.count <= 200 && !" .-".unicodeScalars.contains(all[0]) && !all[0].properties.isDiacritic
            && all[0].properties.canonicalCombiningClass == .notReordered && !" .".unicodeScalars.contains(all.last!)
            && !joiners.contains(all[0]) && !joiners.contains(all.last!)
            && all.allSatisfy { !never.contains($0) && (joiners.contains($0) || ![.control, .format, .lineSeparator].contains($0.properties.generalCategory)) }
    }

    // MARK: building programs

    static func read(_ d: Data) -> WindowsProgram {
        do { return try WindowsProgram(d) } catch { print("FAIL: a program built here does not read: \(error)"); exit(1) }
    }
    static func le(_ n: Int, _ size: Int = 4) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }) }
    static func wide(_ s: String) -> Data { s.data(using: .utf16LittleEndian)! }
    typealias Resource = (type: Int, id: Int, data: Data)

    /// A Windows program: headers, one section after the other (the n-th at n MB in memory), then `tail`.
    static func exe(_ machine: Int = 0x8664, window: Bool = true, dotNet: Bool = false, imports: [String] = [], delayed: [String] = [],
                    resources: [Resource] = [], rawResources: ((Int) -> Data)? = nil, sections: [(String, Data)] = [], tail: Data = Data()) -> Data {
        var parts = [(".text", Data("code".utf8))], tables = [Int](repeating: 0, count: 16)
        func add(_ name: String, _ table: Int, _ make: (Int) -> Data) {
            tables[table] = (parts.count + 1) << 20
            parts.append((name, make(tables[table])))
        }
        func dlls(_ names: [String], _ size: Int, _ at: Int, _ base: Int) -> Data {
            var list = Data(), texts = Data()
            for n in names {
                list += Data(count: at) + le(base + (names.count + 1) * size + texts.count) + Data(count: size - at - 4)
                texts += Data(n.utf8) + [0]
            }
            return list + Data(count: size) + texts
        }
        if !imports.isEmpty { add(".idata", 1) { dlls(imports, 20, 12, $0) } }
        if !delayed.isEmpty { add(".didat", 13) { dlls(delayed, 32, 4, $0) } }
        if let rawResources { add(".rsrc", 2, rawResources) } else if !resources.isEmpty { add(".rsrc", 2) { tree(resources, $0) } }
        if dotNet { tables[14] = 1 << 20 }
        parts += sections
        let wide = machine != 0x14C, first = 0x1000
        var head = Data("MZ".utf8) + Data(count: 58) + le(64) + Data("PE\0\0".utf8) + le(machine, 2) + le(parts.count, 2) + Data(count: 12)
        head += le(wide ? 240 : 224, 2) + le(0x22, 2) + le(wide ? 0x20B : 0x10B, 2) + Data(count: 58) + le(first) + Data(count: 4) + le(window ? 2 : 3, 2)
        head += Data(count: wide ? 38 : 22) + le(16) + tables.reduce(into: Data()) { $0 += le($1) + le($1 == 0 ? 0 : 64) }
        var body = Data()
        for (i, (name, data)) in parts.enumerated() {
            let size = (data.count + 511) & ~511
            head += Data(name.utf8) + Data(count: 8 - name.utf8.count) + le(data.count) + le((i + 1) << 20) + le(size) + le(first + body.count)
            head += Data(count: 12) + le(name == ".text" ? 0x6000_0020 : 0x4000_0040)
            body += data + Data(count: size - data.count)
        }
        return head + Data(count: first - head.count) + body + tail
    }

    /// Resources as Windows keeps them: a table of types, one of ids each, one of languages each, then the data.
    static func tree(_ all: [Resource], _ base: Int) -> Data {
        let types = Dictionary(grouping: all, by: \.type).sorted { $0.key < $1.key }
        func table(_ count: Int, named: Int = 0) -> Data { Data(count: 12) + le(named, 2) + le(count - named, 2) }
        var next = 16 + 8 * types.count, leaf = next + types.reduce(0) { $0 + 16 + 8 * $1.value.count }, at = leaf + 40 * all.count
        var root = table(types.count), ids = Data(), leaves = Data(), data = Data()
        for (type, items) in types {
            root += le(type) + le(next | 1 << 31)
            next += 16 + 8 * items.count
            ids += table(items.count, named: items.count { $0.id >= 1 << 31 })
            for item in items {
                ids += le(item.id) + le(leaf | 1 << 31)
                leaves += table(1) + le(1033) + le(leaf + 24) + le(base + at) + le(item.data.count) + Data(count: 8)
                (leaf, at) = (leaf + 40, at + item.data.count)
                data += item.data
            }
        }
        return root + ids + leaves + data
    }

    static func godotPack(_ major: Int) -> Data { Data("GDPC".utf8) + le(major - 2) + le(major) + le(2) + le(1) + Data(count: 80) }
    /// Appended to a program the way Godot does it: the pack, its size, the mark again.
    static func behind(_ pack: Data) -> Data { pack + le(pack.count, 8) + Data("GDPC".utf8) }

    /// PyInstaller's archive: the files, a table of them, and a last record that names the Python it starts.
    static func pyInstaller(_ names: [String]) -> Data {
        func be(_ n: Int) -> Data { Data(le(n).reversed()) }
        let files = Data(count: 500), table = names.reduce(into: Data()) { d, n in
            d += be(18 + n.utf8.count + 1) + Data(count: 12) + [0, 0x62] + Data(n.utf8) + [0]
        }
        let mark = Data("MEI".utf8) + [0x0C, 0x0B, 0x0A, 0x0B, 0x0E]
        return files + table + mark + be(files.count + table.count + 88) + be(files.count) + be(table.count) + be(311) + Data("python311.dll".utf8) + Data(count: 51)
    }

    static func iconGroup(_ pictures: [Data], named: Bool = false) -> [Resource] {
        let group = le(0, 2) + le(1, 2) + le(pictures.count, 2) + pictures.enumerated().reduce(into: Data()) { d, p in
            d += Data([0, 0, 0, 0, 1, 0, 32, 0]) + le(p.element.count) + le(p.offset + 1, 2)
        }
        return pictures.enumerated().map { (3, $0.offset + 1, $0.element) } + [(14, named ? 1 << 31 | 8 : 101, group)]
    }
    static func png(_ side: Int, clear: Int) -> Data {
        let c = canvas(side), out = NSMutableData()
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: clear, y: 0, width: side - clear, height: side))
        let to = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(to, c.makeImage()!, nil)
        check(CGImageDestinationFinalize(to), "a PNG")
        return out as Data
    }
    /// An old icon picture: a bitmap without its file header, colours, then a mask of what is clear.
    static func bitmap(_ side: Int, _ depth: Int) -> Data {
        var d = le(40) + le(side) + le(side * 2) + le(1, 2) + le(depth, 2) + Data(count: 24)
        if depth == 4 { d += Data(count: 4) + [0, 0, 128, 0] + Data(count: 14 * 4) }            // black, dark red, 14 more
        for _ in 0..<side {
            d += depth == 4 ? Data(count: side / 4) + Data(repeating: 0x11, count: side / 4)
                : Data(count: side * 2) + (0..<side / 2).reduce(into: Data()) { row, _ in row += [0, 0, 255, 255] }
        }
        for _ in 0..<side {
            let row = Data((0..<side / 8).map { $0 < side / 16 ? 0xFF : 0 })
            d += row + Data(count: (4 - row.count % 4) % 4)
        }
        return d
    }
    static func canvas(_ side: Int) -> CGContext {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    static func pixels(_ png: Data) -> (Int, (Int, Int) -> [UInt8])? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let side = image.width, c = canvas(side)
        c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: image.height))
        let all = Data(bytes: c.data!, count: side * side * 4)
        return (side, { x, y in Array(all[(y * side + x) * 4..<(y * side + x) * 4 + 4]) })
    }
    /// The same "random" numbers every time, so that a failure can be looked at again.
    struct SystemNumbers: RandomNumberGenerator {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
            return z ^ z >> 31
        }
    }
}
