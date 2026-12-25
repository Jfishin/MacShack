import Foundation

/// Which program in a list of files is the game, and what to call it. The same rule for a folder, where each .exe's header
/// can be read, and for a .zip's list, where only the names are known. Picking the wrong program is worse than asking, so
/// one answer means that names and places leave no doubt.
enum GameChoice {
    struct File { let path: String; let size: Int64; var window = true; var x64 = true }    // from a header when it can be read
    struct Program: Hashable { let path: String; let mac: Bool }                            // from the top, "/" between folders

    /// One: the game. Several: ask, in this order. None: no game. `files` is every file, not only the programs: a .dll says
    /// that its folder is one game's, and an .app counts when its Contents/Info.plist or Contents/MacOS is listed.
    static func programs(_ files: [File], named folder: String) -> [Program] {
        typealias Found = (file: File, above: ArraySlice<String>, stem: String)
        let title = title(folder)
        var apps: [String: Found] = [:], exes: [Found] = [], own = Set<ArraySlice<String>>(), engines = own
        for f in files where f.path.utf8.count <= 1024 {
            let parts = parts(f.path), low = parts.map { $0.lowercased() }
            guard let last = low.last, low.count <= 32, !low.contains(where: { $0 == "__macosx" || $0.hasPrefix("._") }) else { continue }
            if let at = low.firstIndex(where: { $0.hasSuffix(".app") }) {       // everything in an app is the app's
                guard low.count > at + 2, low[at + 1] == "contents", ["info.plist", "macos"].contains(low[at + 2]) else { continue }
                let path = parts[...at].joined(separator: "/")
                apps[path] = (File(path: path, size: 0), low[..<at], String(parts[at].dropLast(4)))
            } else if last.hasSuffix(".exe") {
                exes.append((f, low.dropLast(), String(parts.last!.dropLast(4))))
            } else if last.hasSuffix(".dll") || last.hasSuffix(".pck") || last == "data.win" {
                own.insert(low.dropLast())
                if !last.hasSuffix(".dll") || last == "unityplayer.dll" || last == "nw.dll" { engines.insert(low.dropLast()) }
            }
        }
        // The thousand nearest the top, in that order: no game's program lies behind so many others.
        func items(_ list: [Found], mac: Bool) -> [Item] {
            list.sorted { ($0.above.count, $0.file.path) < ($1.above.count, $1.file.path) }.prefix(1000)
                .map { Item($0.file, $0.above, $0.stem, title, mac: mac, engine: engines.contains($0.above)) }
        }
        let windows = items(exes, mac: false), mac = items(Array(apps.values), mac: true)
        let mains = Set(windows.filter { $0.rank == 0 && !$0.tool && $0.window }.map { $0.folders[...] })
        return (games(mac, title, mains, []) + games(windows, title, mains, own)).map(\.program)
    }

    /// As the kernel sees a path: a "/" counts even with an accent behind it, which hides it from a string's own functions.
    private static func parts(_ path: String) -> [String] { path.utf8.split(separator: 0x2F).map { String(Substring($0)) } }

    private struct Item {
        var program: Program, size: Int64, window: Bool, build: Int
        let folders: [String], name: String, key: [String], tool: Bool, engine: Bool, rank: Int
        mutating func take(_ p: Item) { (program, size, window, build) = (p.program, p.size, p.window, p.build) }

        init(_ f: File, _ above: ArraySlice<String>, _ stem: String, _ title: String, mac: Bool, engine: Bool) {
            let low = stem.lowercased()
            (program, size, window) = (Program(path: f.path, mac: mac), f.size, f.window)
            (folders, name, self.engine) = (Array(above), GameChoice.letters(stem), engine)
            // win32/Game.exe, win64/Game.exe and Game-x64.exe are builds of one game: the 64-bit one by its header, then by
            // the word next to it.
            let words = above.map(GameChoice.plainBuild), last = GameChoice.plainBuild(low)
            key = mac ? above + [low] : words.map(\.name).filter { !$0.isEmpty } + [last.name]
            build = (f.x64 ? 0 : 3) + (last.build ?? words.compactMap(\.build).last ?? 1)
            func matches(_ words: NSRegularExpression) -> Bool { words.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)) != nil }
            tool = matches(GameChoice.tools)
            // 0 a program, 1 in a folder of extras (yet Penumbra starts from "redist"), 2 never a game
            let java = above.contains { $0.range(of: #"^_*j(re|dk|vm)(?![a-z])"#, options: .regularExpression) != nil }
            let extra = above.contains { ["redist", "commonredist", "tools", "installer", "support"].contains($0.trimmingCharacters(in: ["_"])) }
            rank = (java || matches(GameChoice.helpers)) && name != title && GameChoice.title(stem) != title ? 2 : extra ? 1 : 0
        }
    }

    private static func games(_ all: [Item], _ title: String, _ mains: Set<ArraySlice<String>>, _ own: Set<ArraySlice<String>>) -> [Item] {
        guard let rank = all.map(\.rank).min(), rank < 2 else { return [] }
        // One of each game: its best build, in the place of the one nearest the top.
        var found: [[String]: Item] = [:]
        for p in all where p.rank == rank {
            if let first = found[p.key], first.build <= p.build { continue }
            found[p.key, default: p].take(p)
        }
        let left = found.values.filter { p in
            // Below a game's program lie its tools, its engine, and the real program behind a starter. But a folder that only
            // collects games has no .dll of its own, or a stray one: what lies there beside its engine is a game too.
            let part = p.folders.indices.contains { n in
                let above = p.folders[..<n]
                return mains.contains(above) && (own.contains(above) && !p.engine || p.tool || !p.window || p.folders[n...].contains("binaries"))
            }
            // The same path with folders left out, at its front or before the program
            let copy = !vague.contains(p.key.last!) && p.key.indices.dropLast().contains {
                found[Array(p.key[($0 + 1)...])] != nil || found[p.key[..<$0] + p.key.suffix(1)] != nil
            }
            return !part && !copy
        }
        let picked = Dictionary(grouping: left, by: \.folders).values.flatMap { list -> [Item] in
            // In one folder: the program with the game's or the folder's name, else the only one that is no tool.
            guard list.count > 1 else { return list }
            let windows = list.filter(\.window), plain = (windows.isEmpty ? list : windows).filter { !$0.tool }
            let named = [title, self.title(list[0].folders.last ?? "")].map { n in list.filter { $0.name == n } }
            return (named + [plain]).first { $0.count == 1 } ?? list
        }
        let named = picked.filter { $0.name == title }
        return (named.count == 1 ? named : picked).sorted {
            ($0.tool ? 1 : 0, $0.window ? 0 : 1, $1.size, $0.program.path) < ($1.tool ? 1 : 0, $1.window ? 0 : 1, $0.size, $1.program.path)
        }
    }

    /// What engines, stores and Windows put beside a game.
    private static let helpers = try! NSRegularExpression(pattern: #"uninst|^unins\d|crash ?(handler|report|pad|sender|mailer)|"#
        + #"vc_?redist|prereq|webhelper|subprocess|\.console$|^(dotnetfx|dxsetup|dxwebsetup|oalinst|eosbootstrapper|blizzarderror)|"#
        + #"^(notification_helper|pythonw?|javaw?|lovec|nwjc|elevate|createdump|7z[ar]?)$"#, options: .caseInsensitive)
    /// What a game's maker puts beside it: "BmLauncher", "setup_racer_1.0", "winsetup"; not "Observer" or "Dispatcher".
    private static let tools = try! NSRegularExpression(pattern: #"((?<![A-Za-z])|(?<=[a-z0-9])(?=[A-Z]))(?i:launch(er)?|patch(er)?|"#
        + #"config\w*|settings?|setup|server|editor|tools?|updat\w*|install\w*|helper|custom)(?![a-z])|"#
        + #"(?i:(launch|install|updat)er|editor|setup|settings|config)$"#)

    /// "mygame-win64-shipping", "mygame_x86" and "mygame (64-bit)" without what says which build it is, and what that says:
    /// 0 for 64-bit Intel, which the engine likes best, 2 for another. "doom 64" is a name. A run of dashes is
    /// tried from its first one only (the "?<!"): from each of them, a list of a thousand such names would take minutes.
    private static func plainBuild(_ name: String) -> (name: String, build: Int?) {
        let end = #"(?<![ _.()\[\]-])[ _.()\[\]-]*(shipping|win(dows)?([ _-]?(32|64))?([ _-]?bit)?|x(64|86)([ _-]64)?|amd64|arm64|ia32|"#
            + #"(32|64)[ _-]?bit|(?<![ \d.])(32|64))[ _.()\[\]-]*$"#
        var s = name, build: Int?
        while let r = s.range(of: end, options: .regularExpression) {
            let word = s[r]
            if word.contains(where: \.isNumber) { build = build ?? (word.contains("64") && !word.contains("arm") ? 0 : 2) }
            s.removeSubrange(r)
        }
        return (s, build)
    }
    /// For comparing names: "Cave Run - Demo" and "caverun" are the same.
    private static func letters(_ s: String) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }).replacingOccurrences(of: "demo", with: "")
    }
    private static func title(_ folder: String) -> String {
        let t = letters(tidy(folder))
        return t.isEmpty ? "?" : t          // what no program's name is
    }

    // MARK: names

    /// What a person would write on the box: "MyGame_v1.2_Win64.zip" is "My Game". A name that only says what kind of copy it
    /// is ("WindowsNoEditor", "Build", "x64") gives way to the program's, then to that of a folder around it. Good as a
    /// folder's name too.
    static func name(_ file: String, program: String? = nil) -> String {
        let folders = parts(program ?? "").map(Name.init), own = folders.suffix(1) + folders.dropLast()
        let picked = Name(file), isFirst = once(file) == file, first = isFirst ? picked : Name(once(file))
        // "Hero Quest 2 2.zip" with a "Hero Quest 2" in it is the second download of a sequel, "1945-2" of "1945"
        let sequel = first.text.last?.isNumber == true && own.contains { letters($0.text) == letters(first.text) }
        let given = sequel || !picked.says && first.says ? first : picked
        let isTitle = !isFirst && !first.text.isEmpty && titles.contains(letters(first.text))       // "Run 3", not "windows 2"
        let names = (first.says ? [given] : []) + own.filter(\.says) + (isTitle ? [given] : []) + own + [given]
        return names.first { !$0.text.isEmpty }?.text ?? "Game"
    }
    /// A name tidied up, and whether it says what the game is called, not only what kind of copy it is: "PC Build", "x86_64", "v1.0".
    private struct Name {
        let text: String, says: Bool
        init(_ file: String) {
            text = tidy(file)
            let words = text.split(separator: " ").map { letters(String($0)) }
            says = !vague.contains(letters(text)) && (words.contains { !vague.contains($0) } || words.allSatisfy(titles.contains))
                && (tidy("Game-" + file) != "Game" || text.count > 2 && text.allSatisfy(\.isNumber))        // 1945
        }
    }
    /// The name before a second download got a number: Racer.zip is "Racer 2.zip" on iOS, "Racer-2.zip" on a Mac, else "Racer (1).zip".
    /// "Racer-1-2.zip" is a version.
    static func once(_ file: String) -> String {
        file.replacingOccurrences(of: #"( \d{1,2}|(?<!-\d{1,2})-\d{1,2}| ?\(\d{1,2}\))(?=(\.[A-Za-z]\w*)?$)"#, with: "", options: .regularExpression)
    }
    /// Names that say nothing about the game: not even with a number, or a title then, if nothing says more.
    private static let vague = titles.union([
        "launcher", "nw", "rpgrt", "setup", "install", "installer",
        "windows", "windowsnoeditor", "win", "win32", "win64", "winunpacked", "standalonewindows", "standalonewindows64", "x64", "x86", "pc",
        "mac", "macos", "osx", "build", "builds", "release", "export", "output", "dist", "bin", "binaries",
        "archive", "files", "download", "downloads", "documents", "desktop", "games", "mygames", "goggames", "programfiles", "steamapps", "common",
        "newfolder", "untitledfolder",
    ])
    private static let titles: Set = ["", "game", "main", "start", "play", "run", "app", "player", "client", "final"]

    private static func tidy(_ file: String) -> String {
        var s = parts(file).last ?? ""
        while let end = [".exe", ".zip", ".7z", ".rar", ".app"].first(where: s.lowercased().hasSuffix) { s.removeLast(end.count) }
        s = String(String.UnicodeScalarView(s.unicodeScalars.prefix(300)))
        func cut(_ pattern: String, _ with: String = " ") {
            s = s.replacingOccurrences(of: "(?i)" + pattern, with: with, options: .regularExpression)
        }
        let joined = !s.contains(" ")                                           // "My.Game-1.2-win": signs stand for spaces
        // What no name may have, in Windows either, and what is invisible; but emoji and Persian letters need their joiners.
        cut(#"[\p{Cc}[\p{Cf}&&[^\u200C\u200D]]<>:"/\\|?*_]+"#)
        if joined { cut(#"(?<!\d|\b\p{L})\.|\.(?!\d|\p{L}\b)"#) }               // not 1.2 or F.E.A.R
        let build = #"win(dows)?[ -]?(32|64)?([ -]?bit)?([ -]shipping)?|x(64|86)([ -]64)?|(32|64)[ -]?bit|amd64|ia32"#
            + (joined ? "|pc|gog|mac(os)?|osx|universal|arm64|portable|release|final" : "")
        let version = #"(((v|ver|version|build)[ .-]?)?\d+\.[\d.]*\d[a-z]{0,2}\d*|((?-i:v)|(ver|version|build)[ .-]?)\d+[a-z]?"#
            + (joined ? #"|(?>\d+([ -]\d+)+)"# : "") + #")([ -]?(alpha|beta|rc|hotfix)\d*)?"#
        let note = #"[(\[](?>(\#(build)|\#(version)|\d{1,2}(?!\d)|\d{5,})[ ,-]*)+[)\]]"#             // "(1)", "[Windows v1.2]"
        for _ in 0..<8 {                                                        // with a second download's number: "1.0-2"
            let was = s
            cut(#"(\#(note)|(?<![\s.-])[\s.-]+(\#(build)|\#(version)|setup|install(er)?))([ -]\d{1,2})?\s*$"#, "")
            if s == was { break }
        }
        cut(#"^\s*(setup|install(er)?)[\s-]+(?!\d{1,2}$)"#)                     // not "Setup 2"
        if joined, s == s.lowercased() || s.filter({ $0 == "-" }).count > 1 { cut(#"(?<=\w)-(?=\w)"#) }     // not Half-Life
        // MyGame, NieRAutomata, Racer2; not BALLxPIT
        if joined { cut(#"(?-i)(?<=\p{Ll})(?=\p{Lu}\p{Ll})|(?<=\p{Lu})(?=\p{Lu}\p{Ll}{2})|(?<=\p{Ll}{3})(?=\d+$)"#) }
        cut(#"\s+"#)
        s = String(s.prefix(100))
        while s.utf8.count > 200 { s.removeLast() }
        cut(#"^[\s.\p{M}\u200C\u200D-]+|[\s.\u200C\u200D-]+$"#, "")
        return s
    }
}
