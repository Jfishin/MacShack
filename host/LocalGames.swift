import Foundation

// Local Games on disk, without the screens. A Windows game added with + is a folder of its own in the App Group, where
// MacShack Play reads it:
//   LocalGames/<Name>/Game/       the files as picked; not in backups
//   LocalGames/<Name>/pfx/        its C: drive (Play makes it at the first start): saves
//   LocalGames/<Name>/Kept/       after Delete, the saves beside its program: written/ and brought/
//   LocalGames/<Name>/files.json  the files that came: any other one in Game is the game's own
//   LocalGames/<Name>/game.json   written last: a folder without one is not a game
//   LocalGames/.incoming/<id>/    a game on its way in, a Mac game too (Staging lists what is in it at once), or on its way out
// One rule for kinds: a URL ending in .app is a Mac game, any other a Windows game's folder. Everything here blocks.
// A game on the external drive (ShackDrive.h) has only its record here, a Mac game's in LocalGames/<Name>.app with its Info.plist
// and icon: Game is on the drive. Nothing here writes there, and Delete has no path to it.
//
// Saves. Beside a program lie two kinds, which never mix. Written: by the game here; it wins over a file of that name in a new
// version. Brought along: it came with the game (from a PC, say), says by its name that it is a save, and was not changed
// since; a new version's own wins over it, and else it is again one that came.
// With a record, Game holds both, and Kept is at most a second copy of them. Without one, Kept holds them and Game is rubbish.
// Every step keeps to that, so MacShack can be ended after any of them:
//   delete   the saves are copied to Kept; the record goes; Game goes
//   add      the game is made ready in .incoming, Kept's saves in it; it moves in, the record last; Kept goes
//   replace  as add, but with the old Game's saves; before it moves in, the old one is deleted, its Game moved to .incoming
//   cleanUp  Game goes where there is no record, Kept where there is one
struct WindowsGame: Codable, Equatable {
    var exe: String?          // "Game/x.exe"; "pfx/drive_c/…" once MacShack can run installers
    var added = Date()        // no file that came with the game is newer
    var alone = false         // one .exe, nothing beside it
    var installer: Bool?      // for then, never set yet: its next start installs
    var drive: Drive?         // on the external drive; exe is as if Game were here

    struct Drive: Codable, Equatable {
        var library: String   // ShackDrive's id: which folder on which drive
        var item: String      // the game's folder or .app there; "": the chosen folder itself, for a program lying in it
        var jit = false, intel = false      // a Mac game's, for its badge
        var kept: Bool?       // added with +: Local Games lists it, pinned or not. An optional, as older records lack it
    }
}

enum LocalGames {
    // needsFiles, installer: which program says so
    enum Found: Equatable {
        case games([GameChoice.Program]), needsFiles(GameChoice.Program, WindowsProgram.Missing), installer(GameChoice.Program), nothing(String)
    }
    enum Clash { case ask, replace, keepBoth }
    struct Taken: Error, Equatable { let game: URL; var savesOnly = false }     // savesOnly: a deleted game's saves are all that is there
    struct Failure: LocalizedError { let errorDescription: String?; init(_ words: String) { errorDescription = words } }

    // What a tile shows, and the key of its settings. Only .app comes off: "Mr. Shifty" is a folder's whole name.
    static func name(of game: URL) -> String {
        game.pathExtension == "app" ? game.deletingPathExtension().lastPathComponent : game.lastPathComponent
    }

    static func windows(at game: URL) -> WindowsGame? {
        (try? Data(contentsOf: game.appendingPathComponent("game.json"))).flatMap { try? JSONDecoder().decode(WindowsGame.self, from: $0) }
    }
    static func list(_ group: URL) -> [URL: WindowsGame] {
        names(in: root(group)).reduce(into: [:]) { all, name in
            let game = root(group).appendingPathComponent(name, isDirectory: true)
            all[game] = windows(at: game)
        }
    }

    // MARK: what was picked

    // Before any copy. engine: the Windows engine's folder; nil: not set up, so only what must be the game's own can be missing.
    // tapped: the .exe picked before MacShack asked for its folder. chosen: one of the several that an earlier look found.
    static func look(at picked: URL, engine: URL?, tapped: String?, chosen: GameChoice.Program? = nil) -> Found {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        // On My iPad, iCloud Drive, Downloads, MacShack's own folder
        let own = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).map { $0.resolvingSymlinksInPath().path }
        if ["File Provider Storage", "com~apple~CloudDocs", "Downloads"].contains(picked.lastPathComponent)
            || own.contains(picked.resolvingSymlinksInPath().path) { return .nothing(notOneGame) }
        // iCloud Drive's own folders and the top of a stick hold a game only when it lies right there
        if ["Documents", "Desktop"].contains(picked.lastPathComponent) || isVolume(picked),
           !names(in: picked).contains(where: { ["exe", "app"].contains(($0 as NSString).pathExtension.lowercased()) }) { return .nothing(notOneGame) }
        do {
            let source = try Source(picked, briefly: true)
            var programs = source.programs
            if let chosen { programs = [chosen] } else if let tapped {
                let isIt = { (path: String) in path.parts.last?.caseInsensitiveCompare(tapped) == .orderedSame }
                let same = programs.filter { isIt($0.path) }, other = source.files.map(\.path).filter(isIt).min { $0.parts.count < $1.parts.count }
                if let other { programs = same.isEmpty ? [.init(path: other, mac: false)] : same }
            }
            guard let first = programs.first else { return .nothing(source.nothing) }
            guard programs.count <= 12 else {
                return .nothing(source.archive == nil ? notOneGame : "“\(source.name)” holds many games. Unpack it, then add the folder of one.")
            }
            // Old Windows .zips have "\" between folders, and some apps take that for part of a name
            let broken = source.archive == nil ? source.items.map(\.path).filter { $0.utf8.contains(0x5C) }.map(\.parts) : []
            if programs.allSatisfy({ one in !one.mac && broken.contains { $0.starts(with: one.path.parts.dropLast()) } }) {
                return .nothing("“\(source.name)” was unpacked with broken names. Add the .zip itself instead.")
            }
            if programs.count == 1, let why = source.needsDOSBox(first.path.parts) { return .nothing(why) }
            if first.mac || source.archive != nil || programs.count > 1 && !source.others.contains(first.path) { return .games(programs) }
            let folder = first.path.parts.dropLast()
            let beside = source.items.map(\.path.parts).filter { $0.dropLast() == folder }.map { $0.last!.lowercased() }
            return switch verdict(source.base + "/" + first.path, beside: beside, engine: engine) {
            case nil: .games([first])
            case .no(let why): .nothing(why)
            case .installer: .installer(first)
            case .needs(let file): .needsFiles(first, file)
            }
        } catch { return .nothing(error.localizedDescription) }
    }
    private static let notOneGame = "Open the game's own folder, then tap Open."
    private static func isVolume(_ folder: URL) -> Bool { (try? folder.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true }

    // What Files handed over. Paths start at base: the picked folder, or the one around a picked .exe, .app or .zip.
    private struct Source {
        let picked: URL, name: String, base: String, archive: ShackArchive?
        var items: [Item] = [], files: [GameChoice.File] = []
        var others = Set<String>()      // .exe files for DOS or Windows 3, or no programs at all

        init(_ picked: URL, briefly: Bool = false) throws {
            (self.picked, name) = (picked, picked.lastPathComponent)
            var info = stat()
            guard stat(picked.path, &info) == 0 else { throw failure(name, errno) }
            let isFolder = info.st_mode & S_IFMT == S_IFDIR, kind = picked.pathExtension.lowercased()
            let isGame = kind == (isFolder ? "app" : "exe")
            base = isFolder && !isGame ? picked.path : picked.deletingLastPathComponent().path
            if kind == "zip", !isFolder {
                var why: NSString?
                archive = ShackArchive.open(picked.path, failure: &why)
                guard let archive else { throw Failure(why as String? ?? "") }
                files = zip(archive.files, archive.sizes).map { .init(path: $0, size: $1.int64Value) }
                items = try list()
                return
            }
            archive = nil
            guard isFolder || isGame else { throw Failure("MacShack adds a Windows .exe, a Mac .app, a .zip or a game's folder.") }
            items = try list(briefly)
            var read = 0
            for one in items where one.kind == S_IFREG {
                var file = GameChoice.File(path: one.path, size: one.info.st_size)
                if read < 1000, !one.isInCloud, one.path.lowercased().hasSuffix(".exe") {
                    read += 1
                    do {
                        let program = try WindowsProgram(start(of: base + "/" + one.path, one.info.st_size))
                        (file.window, file.x64) = (program.subsystem == 2, program.machine == 0x8664)
                    } catch WindowsProgram.Refusal.damaged {} catch { others.insert(one.path) }
                }
                files.append(file)
            }
        }
        // As the disk has it now: one file, or all that is in a folder.
        private func list(_ briefly: Bool = false) throws -> [Item] {
            var info = stat()
            guard stat(picked.path, &info) == 0 else { throw failure(name, errno) }
            let all = info.st_mode & S_IFMT == S_IFDIR ? try walk(picked.path, briefly: briefly) : []
            return base == picked.path ? all : [Item(path: name, info: info)] + all.map { Item(path: name + "/" + $0.path, info: $0.info) }
        }
        // As long as the file, but blank behind its start: that has the header, and is read at once from a stick too.
        private func start(of path: String, _ size: Int64) -> Data {
            var all = Data(count: Int(min(size, 1 << 30)))
            let first = (try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)).read(upToCount: 1 << 16)) ?? Data()
            all.replaceSubrange(0..<min(first.count, all.count), with: first.prefix(all.count))
            return all
        }

        // One: the game. What is no Windows program counts only when there is nothing else, and then look says why not.
        var programs: [GameChoice.Program] {
            let found = GameChoice.programs(files.filter { !others.contains($0.path) }, named: name)
            return found.isEmpty ? GameChoice.programs(files, named: name) : found
        }
        var nothing: String {
            let packed = files.first { ["zip", "7z", "rar"].contains(($0.path as NSString).pathExtension.lowercased()) }?.path.parts.last
            let isZip = archive == nil && packed?.lowercased().hasSuffix(".zip") == true
            return "There is no Windows program (.exe) or Mac app (.app) in “\(name)”"
                + (packed.map { ", only “\($0)”. " + (isZip ? "Pick that one instead." : "Unpack that first, then add its folder.") } ?? ".")
        }
        // How many of the folders above a Windows program are not its game's: one with nothing else in it, or one that only
        // collects games.
        func depth(of program: [String], among all: [[String]]) -> Int {
            var depth = 0
            while depth < program.count - 1 {
                let isBeside = { (path: [String]) in path.starts(with: program[..<depth]) && path[depth] != program[depth] }
                let games = Set(all.filter(isBeside).map { $0[depth] })
                let isPart = files.contains { file in
                    let path = file.path.parts
                    return isBeside(path) && !games.contains(path[depth]) && (games.isEmpty || path.count > depth + 1 || !isNote(file))
                }
                if isPart { break }
                depth += 1
            }
            return depth
        }

        // A DOS game's DOSBox is empty without the settings that the game's shortcut hands it. nil: another program, DOSBox by
        // itself, or one with its settings beside it.
        func needsDOSBox(_ program: [String]) -> String? {
            guard let (it, settings) = ["dosbox.exe": ("DOSBox", "dosbox.conf"), "scummvm.exe": ("ScummVM", "scummvm.ini")][program.last!.lowercased()]
            else { return nil }
            let depth = depth(of: program, among: programs.map(\.path.parts)), game = depth > 0 ? program[depth - 1] : name
            let beside = (program.dropLast() + [settings]).joined(separator: "/")
            if depth == program.count - 1, game.lowercased().contains(it.lowercased())
                || files.contains(where: { $0.path.caseInsensitiveCompare(beside) == .orderedSame }) { return nil }
            return "“\(game)” needs \(it), which MacShack can't set up yet."
        }

        // What is wanted comes whole into `here`; the folder in it that becomes the game. composed: names as Windows writes
        // them, é in one piece.
        func bring(_ isWanted: ([String]) -> Bool, above: ArraySlice<String>, to here: URL, as title: String, composed: Bool,
                   _ progress: @escaping (String, Int64, Int64) -> Bool) throws -> URL {
            let new = above.reduce(here) { $0.appendingPathComponent($1, isDirectory: true) }, disk = here.deletingLastPathComponent()
            var info = stat()
            stat(disk.path, &info)
            func isPart(_ one: Item) -> Bool { archive != nil || isWanted(one.path.parts) }
            var items = items.filter(isPart)
            let all = items.filter { $0.kind == S_IFREG }
            // A clone takes no room. Else it is the bytes, and 4 KB a file; the second kind of free space is 0 on some disks.
            let sizes = archive?.sizes.map(\.int64Value) ?? all.filter { $0.info.st_dev != info.st_dev || $0.isInCloud }.map(\.info.st_size)
            let needed = sizes.reduce(0) { $0 + $1 + 4096 }
            let space = try disk.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            let free = max(Int64(space.volumeAvailableCapacity ?? 0), space.volumeAvailableCapacityForImportantUsage ?? 0)
            if needed > free {
                let (needed, free) = (needed.formatted(.byteCount(style: .file)), free.formatted(.byteCount(style: .file)))
                throw Failure("“\(title)” needs \(needed) of free space, and there is only \(free).")
            }
            let copying = Copying(title, (archive?.sizes.map(\.int64Value) ?? all.map(\.info.st_size)).reduce(0, +), progress)
            // Listed once more: what another app was still writing has come in cut off, or not at all.
            func checkAgain() throws {
                func files(_ items: [Item]) -> Set<String> { Set(items.filter { $0.kind != S_IFDIR }.map { "\($0.path) \($0.info.st_size) \($0.date.timeIntervalSince1970)" }) }
                if files(try list().filter(isPart)) != files(items) { throw Failure("“\(title)” changed while it was copied. Add it again when all of it is there.") }
            }
            if let archive {
                let why = archive.unpack(into: here.path, progress: { copying.done = $0; return copying.goesOn() })
                if why == ShackArchiveStopped { throw CancellationError() }
                try checkAgain()
                if let why { throw Failure(why) }
                for name in names(in: new) where !isWanted(above + [name]) { try remove(new.appendingPathComponent(name)) }
                return new
            }
            try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
            do {
                for (i, one) in items.enumerated() {
                    let from = base + "/" + one.path
                    let to = here.path + "/" + (composed ? one.path.precomposedStringWithCanonicalMapping : one.path)
                    switch one.kind {
                    case S_IFDIR: if mkdir(to, 0o755) != 0 { throw failure(to, errno) }
                    case S_IFREG, S_IFLNK:
                        if one.isInCloud {      // its size and date are certain only when it is here
                            try fetch(from) { copying.goesOn(0, "Downloading “\(one.path.parts.last!)”…") }
                            var info = stat()
                            if lstat(from, &info) == 0 { items[i] = Item(path: one.path, info: info) }
                        }
                        try copy(from, to: to, copying)
                        if one.kind == S_IFREG { copying.done += one.info.st_size }
                    default: break      // a pipe, a device
                    }
                    if !copying.goesOn() { throw CancellationError() }
                }
            } catch let why as Failure { try checkAgain(); throw why }      // a file that is gone meanwhile
            try checkAgain()
            return new
        }
    }

    // To read or to look at, a license or a cover: no game's data.
    private static func isNote(_ file: GameChoice.File) -> Bool {
        let kind = (file.path as NSString).pathExtension.lowercased()
        return kind.isEmpty && file.size < 1 << 16 || ["txt", "md", "rtf", "pdf", "htm", "html", "nfo", "doc", "docx", "url", "webloc",
            "png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "webp", "heic", "ico", "icns", "svg"].contains(kind)
    }

    // What a program's file says against it; nil: nothing. beside: the names next to it, lowercase.
    private enum Verdict { case no(String), installer, needs(WindowsProgram.Missing) }
    private static func verdict(_ path: String, beside: [String] = [], engine: URL? = nil) -> Verdict? {
        let file = path.parts.last!, program: WindowsProgram
        do {
            guard let read = try read(path) else { return nil }
            program = read
        } catch let why as WindowsProgram.Refusal {
            switch why {
            case .notWindows: return .no("“\(file)” is not a Windows program.")
            case .sixteenBit: return .no("“\(file)” is a 16-bit Windows program, which MacShack's Windows engine can't run.")
            case .damaged: return .no("“\(file)” is damaged, or its download stopped. Get it again, then add it.")
            }
        } catch { return .no(error.localizedDescription) }
        guard [0x8664, 0x14C].contains(program.machine) else {
            return .no("“\(file)” is not for PCs with an Intel or AMD processor. Get the game's x64 version.")
        }
        if program.isDotNet { return .no("“\(file)” needs .NET Framework, which MacShack's Windows engine doesn't have. It can't run here.") }
        if program.installer != nil { return .installer }
        let dlls = engine.map { names(in: $0.appendingPathComponent(program.machine == 0x14C ? "i386-windows" : "arm64ec-windows")) } ?? []
        let there = Set(beside + dlls.map { $0.lowercased() } + ["openal32.dll"])
        return program.missing(file: file) { there.contains($0) ? true : dlls.isEmpty ? nil : false }.map { .needs($0) }
    }
    // nil: large and on a stick or a share. Foundation would read all of that into memory; its copy is read instead.
    private static func read(_ path: String) throws -> WindowsProgram? {
        var info = stat(), home = stat()
        stat(path, &info)
        stat(NSHomeDirectory(), &home)
        if info.st_dev != home.st_dev, info.st_size > 200 << 20 { return nil }
        if Item(path: path, info: info).isInCloud { try fetch(path) { true } }
        return try WindowsProgram(Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe))
    }

    // MARK: adding

    // Blocks. The new game's folder, or a Mac game's .app in Staging, ready to prepare. progress: false cancels
    // (CancellationError). Taken: the name is there already, a game or a deleted one's saves, and clash is .ask.
    static func add(_ picked: URL, program: GameChoice.Program, clash: Clash, group: URL, staging: URL,
                    progress: @escaping (_ step: String, _ done: Int64, _ total: Int64) -> Bool) throws -> URL {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let source = try Source(picked), choice = source.programs
        guard source.files.contains(where: {
            program.mac ? $0.path.utf8.starts(with: (program.path + "/").utf8) : $0.path == program.path && $0.path.lowercased().hasSuffix(".exe")
        }) else { throw Failure(source.nothing) }

        // What comes along: not the folders around the game. Of a Mac game with only notes beside it, the .app; another .app never.
        let path = program.path.parts, depth = program.mac ? path.count - 1 : source.depth(of: path, among: choice.map(\.path.parts))
        let above = path[..<depth], top = path[depth], all = source.files.map { ($0, $0.path.parts) }.filter { $1.starts(with: above) }
        let isAlone = program.mac && all.allSatisfy { isApp($1[depth]) || $1.count == depth + 1 && isNote($0) }
        func isWanted(_ path: [String]) -> Bool {
            path.count > depth && path.starts(with: above) && (!program.mac || path[depth] == top || !isAlone && !isApp(path[depth]))
        }
        // One of several games is called after its own folder, none after a stick.
        let isOneOf = choice.contains { !$0.path.parts.starts(with: above) }
        let file = isOneOf ? path[depth - 1] : isVolume(picked) ? "" : source.name
        var title = GameChoice.name(file, program: program.path)
        while isApp(title) { title.removeLast(4) }

        // Where it goes, and all that can be said against it before the copy
        let place: URL, exe = path[depth...].joined(separator: "/").precomposedStringWithCanonicalMapping
        if program.mac {
            place = staging.appendingPathComponent(isAlone ? top : title, isDirectory: true)
            let gog = above + [top, "Contents", "Resources", "game"]        // GOG's app has the game's own in it
            let app = all.first { $1.count > gog.count && $1.starts(with: gog) && isApp($1[gog.count]) }?.1[gog.count] ?? top
            title = String(app.dropLast(4))
            if exists(staging.deletingLastPathComponent().appendingPathComponent("Games/" + app)) || windows(at: root(group).appendingPathComponent(app)) != nil {
                throw Failure("“\(title)” is already in Local Games. Delete it there to add it again; its saves stay.")
            }
            if exists(place) { throw Failure("“\(title)” is already in MacShack's Staging folder. Prepare it or delete it there.") }
        } else {
            let first = GameChoice.name(GameChoice.once(file), program: GameChoice.once(program.path))
            place = try self.place(title, first: first, file == exe ? nil : exe, clash, group)
            title = name(of: place)
            if exe.utf8.count > 460 {       // it cuts C:\Program Files (x86)\Steam\steamapps\common\Game\… off at 511
                throw Failure("The folders around “\(path.last!)” have too long names for MacShack's Windows engine. "
                    + "Shorten them, then add the game again.")
            }
            if source.archive == nil, case .no(let why)? = verdict(source.base + "/" + program.path) { throw Failure(why) }
        }

        let here = try incoming(root(group))
        defer { try? remove(here) }
        let new = try source.bring(isWanted, above: above, to: here, as: title, composed: !program.mac, progress)
        if program.mac {
            let whole = isAlone ? new.appendingPathComponent(top, isDirectory: true) : new
            _ = try settle(whole.path)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: whole, to: place)
            // As AppModel lists it, so that Prepare knows it
            return isAlone ? StagedFolder.gogGame(in: place) ?? place : place.appendingPathComponent(top, isDirectory: true)
        }
        let came = try settle(new.path)
        switch verdict(new.path + "/" + exe) {
        case .no(let why)?: throw Failure(why)
        case .installer? where try source.archive != nil || read(source.base + "/" + program.path) == nil:      // else the player was asked
            throw Failure("“\(path.last!)” looks like an installer. MacShack can't run installers yet. "
                + "Install it on a PC and add the installed folder.")
        default: break
        }

        let saves = try bothKinds(in: place), written = try put(saves.written, into: new), brought = try put(saves.brought, into: new, over: false)
        // The old version's program, which the player may have chosen, stays where the new one has it too. Not when the player
        // was asked this time: then there is more than one choice, or it is not the one that came in.
        let was = choice == [program] ? windows(at: place)?.exe : nil
        let start = came.first { ("Game/" + $0).caseInsensitiveCompare(was ?? "") == .orderedSame && canRun(new.path + "/" + $0) } ?? exe
        // The game is ready before an old version goes, and that one's files wait here to be deleted last: however many there
        // are, the list is without both for a moment only.
        let ready = try incoming(root(group))
        defer { try? remove(ready) }
        try FileManager.default.createDirectory(at: ready, withIntermediateDirectories: true)
        leaveOutOfBackups(new)
        try FileManager.default.moveItem(at: new, to: ready.appendingPathComponent("Game"))
        drawIcon(from: ready.path + "/Game/" + start, at: ready)
        try JSONEncoder().encode(came.filter { !written.contains($0) } + brought).write(to: ready.appendingPathComponent("files.json"), options: .atomic)
        try write(WindowsGame(exe: "Game/" + start, alone: came.count == 1), at: ready)
        try takeOut(place, to: ready.appendingPathComponent("old"))
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for name in ["Game", "files.json", "icon.png", "game.json"] where exists(ready.appendingPathComponent(name)) {
            try FileManager.default.moveItem(at: ready.appendingPathComponent(name), to: place.appendingPathComponent(name))
        }
        try? remove(place.appendingPathComponent("Kept"))
        return place
    }

    // The records of one library are another's now, whose folder holds the first one's at `path`: the older choice was that folder.
    static func move(from inner: String, to library: String, under path: String, _ group: URL) throws -> Int {
        let its = list(group).filter { $0.value.drive?.library == inner }
        for (game, record) in its {
            var new = record
            new.drive!.library = library
            new.drive!.item = record.drive!.item.isEmpty ? path : path + "/" + record.drive!.item
            try write(new, at: game)
        }
        return its.count
    }

    // One program on the external drive, by its path in the chosen folder: its record, made now if there is none. Only read there.
    // games: MacShack's Mac games, whose names are taken. kind: what ShackInstaller says of an .app.
    struct Drive {
        var folder: URL, library: String, engine: URL?, group: URL, games: URL
        var kind: (_ app: String) -> (jit: Bool, intel: Bool)
    }
    static func add(_ path: String, on drive: Drive, keep: Bool = false) throws -> URL {
        let game = try record(path, on: drive)
        if keep, var its = windows(at: game), its.drive?.kept != true {
            its.drive?.kept = true
            try write(its, at: game)
        }
        return game
    }
    private static func record(_ path: String, on drive: Drive) throws -> URL {
        if let known = list(drive.group).first(where: { $0.value.drive?.library == drive.library && place($0.value) == path }) { return known.key }
        if isApp(path) { return try addMac(path, on: drive) }
        // Its game's folder: the first from the top that holds this game and no others
        let parts = path.parts
        var folder: [String] = Array(parts.dropLast())
        for n in 1..<max(parts.count, 1) {
            let above = drive.folder.appendingPathComponent(parts[..<n].joined(separator: "/"), isDirectory: true)
            if case .nothing = look(at: above, engine: nil, tapped: nil) { continue }
            let source = try Source(above, briefly: true)
            folder = Array(parts[..<(n + source.depth(of: Array(parts[n...]), among: source.programs.map(\.path.parts)))])
            break
        }
        let program = GameChoice.Program(path: parts[folder.count...].joined(separator: "/"), mac: false)
        let base = drive.folder.appendingPathComponent(folder.joined(separator: "/"), isDirectory: true)
        // One lying in the chosen folder itself is looked at alone: around it are other games.
        switch folder.isEmpty ? look(at: drive.folder.appendingPathComponent(path), engine: nil, tapped: nil)
                              : look(at: base, engine: drive.engine, tapped: nil, chosen: program) {
        case .nothing(let why): throw Failure(why)
        case .installer: throw Failure(isInstaller(program))
        case .games, .needsFiles: return try addWindows(program.path, of: folder.joined(separator: "/"), on: drive)
        }
    }
    private static func isInstaller(_ program: GameChoice.Program) -> String { "“\(program.path.parts.last!)” looks like an installer. MacShack can't run installers yet." }

    // The games in the chosen folder and its subfolders that have no record yet. Not Steam's: they need Steam. left: what looked
    // like a game and was not added, and why.
    static func addAll(on drive: Drive) throws -> (added: [String], left: [String]) {
        let fm = FileManager.default, known = list(drive.group).values.filter { $0.drive?.library == drive.library }
        let items = Set(known.map(\.drive!.item)), places = Set(known.compactMap(place))
        var added: [String] = [], left: [String] = []
        func visit(_ folder: [String]) throws {
            let at = drive.folder.appendingPathComponent(folder.joined(separator: "/"), isDirectory: true)
            for name in try fm.contentsOfDirectory(atPath: at.path).sorted(using: .localizedStandard) where !name.hasPrefix(".") && name.lowercased() != "steamapps" {
                let one = folder + [name], item = one.joined(separator: "/"), picked = drive.folder.appendingPathComponent(item, isDirectory: true)
                var info = stat()
                guard !items.contains(item), !places.contains(item), stat(picked.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                      !exists(picked.appendingPathComponent("steamapps")) else { continue }
                func add(_ work: () throws -> URL) { do { added.append(self.name(of: try work())) } catch { left.append("“\(name)”: \(error.localizedDescription)") } }
                if isApp(name) { add { try addMac(item, on: drive) }; continue }
                switch look(at: picked, engine: drive.engine, tapped: nil) {
                case .games(let all):
                    let source = try Source(picked, briefly: true), choice = source.programs.map(\.path.parts)
                    var seen = Set<[String]>()
                    for program in all {        // each game's likely one; Choose Program… has its others
                        let path = program.path.parts, its = one + path.prefix(source.depth(of: path, among: choice)), whole = (one + path).joined(separator: "/")
                        guard seen.insert(its).inserted, !items.contains(its.joined(separator: "/")), !places.contains(whole) else { continue }
                        add { program.mac ? try addMac(whole, on: drive) : try addWindows((one + path)[its.count...].joined(separator: "/"), of: its.joined(separator: "/"), on: drive) }
                    }
                case .needsFiles(let program, _): add { try addWindows(program.path, of: item, on: drive) }
                case .installer(let program): left.append("“\(name)”: \(isInstaller(program))")
                case .nothing(notOneGame) where folder.count < 4: try? visit(one)
                case .nothing: break
                }
            }
        }
        try visit([])
        return (added, left)
    }
    private static func addWindows(_ exe: String, of item: String, on drive: Drive) throws -> URL {
        if exe.utf8.count > 460 { throw Failure("Its folders have too long names for MacShack's Windows engine.") }
        // Another program of a game that is there already is called after itself. A name with a game is taken; what a removed one
        // left there, its C: drive, is this one's again. Beside a copy on this device it says which one it is.
        let isSecond = list(drive.group).values.contains { $0.drive?.library == drive.library && $0.drive?.item == item }
        var title = GameChoice.name(isSecond ? "" : item.parts.last ?? "", program: exe)
        if let there = windows(at: folder(title, drive.group)), there.drive == nil { title += " (Drive)" }
        var game = folder(title, drive.group), number = 2
        while exists(game.appendingPathComponent("game.json")) { (game, number) = (folder("\(title) \(number)", drive.group), number + 1) }
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try write(WindowsGame(exe: "Game/" + exe, drive: .init(library: drive.library, item: item)), at: game)
        drawIcon(from: program(of: game, drive: drive.folder), at: game)
        return game
    }
    private static func addMac(_ path: String, on drive: Drive) throws -> URL {
        let fm = FileManager.default, picked = drive.folder.appendingPathComponent(path, isDirectory: true)
        let inner = StagedFolder.gogGame(in: picked).map { gogInside + $0.lastPathComponent } ?? ""
        let app = URL(fileURLWithPath: picked.path + inner, isDirectory: true), title = String(app.lastPathComponent.dropLast(4))
        let game = folder(title + ".app", drive.group)
        // Its name is also the key of its prepared code and settings
        if exists(drive.games.appendingPathComponent(title + ".app")) {
            throw Failure("“\(title)” is already in Local Games, copied to this device. Delete it there to play it from the drive; its saves stay.")
        }
        if exists(game.appendingPathComponent("game.json")) { throw Failure("“\(title)” is already in Local Games.") }
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { throw Failure("Its Info.plist can't be read.") }
        let resources = game.appendingPathComponent("Contents/Resources", isDirectory: true)
        try remove(game.appendingPathComponent("Contents"))
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        try copy(app.path + "/Contents/Info.plist", to: game.path + "/Contents/Info.plist")
        if var icon = info["CFBundleIconFile"] as? String, !icon.isEmpty, !icon.contains("/") {
            if (icon as NSString).pathExtension.isEmpty { icon += ".icns" }
            try? copy(app.path + "/Contents/Resources/" + icon, to: resources.path + "/" + icon)
        }
        // By this folder a Unity game is told, for its default arguments (AutoConfig, ShackGuestArgs)
        if exists(app.appendingPathComponent("Contents/Resources/Data")) { try fm.createDirectory(at: resources.appendingPathComponent("Data"), withIntermediateDirectories: true) }
        let (jit, intel) = drive.kind(app.path)
        try write(WindowsGame(exe: "Game/" + picked.lastPathComponent + inner, drive: .init(library: drive.library, item: path, jit: jit, intel: intel)), at: game)
        return game
    }
    private static func isApp(_ name: String) -> Bool { name.lowercased().hasSuffix(".app") }
    private static func folder(_ name: String, _ group: URL) -> URL {
        root(group).appendingPathComponent(names(in: root(group)).first { $0.compare(name, options: .caseInsensitive) == .orderedSame } ?? name, isDirectory: true)
    }

    // The folder for a name. .replace: also one with only a deleted game's saves in it. Names are the same in any case and
    // Unicode form, as some disks have it. first: the name before a second download got its number. The game there is asked
    // about when it has this program too (exe; nil: a lone .exe, which has the number itself): a new version of it, or a sequel.
    private static func place(_ title: String, first: String, _ exe: String?, _ clash: Clash, _ group: URL) throws -> URL {
        func folder(_ name: String) -> URL { self.folder(name, group) }
        func there(_ game: URL) -> String? { ["game.json", "pfx", "Kept"].first { exists(game.appendingPathComponent($0)) } }
        var game = folder(title), number = 2
        if clash != .keepBoth, there(game) == nil, let its = there(folder(first)),
           its != "game.json" || exe.map({ exists(folder(first).appendingPathComponent("Game/" + $0)) }) ?? true { game = folder(first) }
        while clash != .replace, let its = there(game) {
            if clash == .ask { throw Taken(game: game, savesOnly: its != "game.json") }
            (game, number) = (folder("\(title) \(number)"), number + 1)
        }
        return game
    }

    // MARK: a game that is there

    // Where a game's Game is; drive: the folder on the external drive, for a game that is there.
    private static func files(of game: URL, _ drive: URL?) -> URL? {
        guard let its = windows(at: game)?.drive else { return game.appendingPathComponent("Game", isDirectory: true) }
        let folder = isApp(its.item) ? (its.item as NSString).deletingLastPathComponent : its.item
        return folder.isEmpty ? drive : drive?.appendingPathComponent(folder, isDirectory: true)
    }
    // Of a game on the external drive: its program (.exe or .app, as Files shows it) in the chosen folder.
    static func place(_ game: WindowsGame) -> String? {
        guard let its = game.drive, let exe = game.exe?.dropFirst("Game/".count) else { return nil }
        let folder = isApp(its.item) ? (its.item as NSString).deletingLastPathComponent : its.item
        let path = folder.isEmpty ? String(exe) : folder + "/" + exe
        return path.range(of: gogInside).map { String(path[..<$0.lowerBound]) } ?? path
    }
    private static let gogInside = "/Contents/Resources/game/"        // GOG's app has the game's own in it
    // The whole path of its program (a Mac game's .app), if that is there.
    static func program(of game: URL, drive: URL? = nil) -> String? {
        guard let record = windows(at: game), let exe = record.exe else { return nil }
        let path = record.drive == nil ? game.path + "/" + exe : files(of: game, drive).map { $0.path + exe.dropFirst("Game".count) }
        return path.flatMap { exists(URL(fileURLWithPath: $0)) ? $0 : nil }
    }

    static func programs(of game: URL, drive: URL? = nil) -> [String] {       // for Choose Program…, as WindowsGame.exe spells them
        guard let top = files(of: game, drive), let source = try? Source(top) else { return [] }
        let likely = GameChoice.programs(source.files, named: name(of: game)).filter { !$0.mac }.map(\.path)
        let all = source.files.map(\.path).filter { $0.lowercased().hasSuffix(".exe") && !likely.contains($0) }
        return (likely + all.sorted { ($0.parts.count, $0) < ($1.parts.count, $1) }).filter { canRun(top.path + "/" + $0) }.map { "Game/" + $0 }
    }
    private static func canRun(_ program: String) -> Bool {
        if case .no? = verdict(program) { return false }
        return true
    }
    static func choose(_ exe: String, at game: URL, drive: URL? = nil) throws {
        guard var record = windows(at: game) else { return }
        record.exe = exe
        try write(record, at: game)
        drawIcon(from: program(of: game, drive: drive), at: game)
    }
    private static func write(_ record: WindowsGame, at game: URL) throws {
        try JSONEncoder().encode(record).write(to: game.appendingPathComponent("game.json"), options: .atomic)
    }
    // The tile's picture. Without one it shows the game's name.
    private static func drawIcon(from program: String?, at game: URL) {
        let icon = game.appendingPathComponent("icon.png")
        try? remove(icon)
        if let program { try? read(program)?.icon()?.write(to: icon, options: .atomic) }
    }

    static func delete(_ game: URL, saves: Bool) throws {      // saves: they go too
        if !saves {
            do { return try takeOut(game) } catch CocoaError.fileWriteOutOfSpace {
                throw Failure("“\(name(of: game))” was not deleted: keeping its saves needs a little free space. Free some, then try again.")
            }
        }
        // Out of the list in one step. On a full disk nothing can be moved, only deleted.
        if let out = try? incoming(game.deletingLastPathComponent()), (try? FileManager.default.moveItem(at: game, to: out)) != nil {
            try? remove(out)
        } else {
            try remove(game.appendingPathComponent("game.json"))
            try remove(game)
        }
    }
    // Off the list, its saves in Kept. It fails only before that, and then all is as it was. out: where its files go at once,
    // to be deleted later.
    private static func takeOut(_ game: URL, to out: URL? = nil) throws {
        let saves = try bothKinds(in: game), kept = game.appendingPathComponent("Kept", isDirectory: true)
        if saves.written.folder.lastPathComponent == "Game" {
            try remove(kept)
            do {
                _ = try put(saves.written, into: kept.appendingPathComponent("written", isDirectory: true))
                _ = try put(saves.brought, into: kept.appendingPathComponent("brought", isDirectory: true))
            } catch { try? remove(kept); throw error }
        }
        try remove(game.appendingPathComponent("game.json"))
        if let out { try? FileManager.default.moveItem(at: game.appendingPathComponent("Game"), to: out) }
        clear(game)
    }

    static func cleanUp(_ group: URL) {                        // once per start, never while adding
        for name in names(in: root(group)) {
            let game = root(group).appendingPathComponent(name, isDirectory: true)
            if name == ".incoming" { for one in names(in: game) { try? remove(game.appendingPathComponent(one)) } }
            // A record that is there but can't be read is a newer MacShack's: its game's saves are not rubbish.
            else if !exists(game.appendingPathComponent("game.json")) { clear(game) }
            else if exists(game.appendingPathComponent("Game")) { try? remove(game.appendingPathComponent("Kept")) }
        }
    }
    // Of a folder without a record, all but the saves; the folder too when there are none.
    private static func clear(_ game: URL) {
        for name in names(in: game) where !["pfx", "Kept"].contains(name) { try? remove(game.appendingPathComponent(name)) }
        rmdir(game.path)
    }

    // The saves beside a game's program, and where they are now. In Game, written is what is newer than the day the game was
    // added, or not among the files that came (one put back from Kept/written isn't).
    private typealias Files = (folder: URL, items: [Item])
    private static func bothKinds(in game: URL) throws -> (written: Files, brought: Files) {
        func files(_ path: String) throws -> Files {
            let folder = game.appendingPathComponent(path, isDirectory: true)
            return (folder, exists(folder) ? try walk(folder.path).filter { $0.kind == S_IFREG } : [])
        }
        guard exists(game.appendingPathComponent("game.json")), exists(game.appendingPathComponent("Game")) else {
            return (try files("Kept/written"), try files("Kept/brought"))
        }
        let added = windows(at: game)?.added ?? .distantPast, all = try files("Game")
        let came = Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: game.appendingPathComponent("files.json")))) ?? [])
        let isWritten = { (one: Item) in one.date > added || !came.contains(one.path) }
        return ((all.folder, all.items.filter(isWritten)), (all.folder, all.items.filter { !isWritten($0) && isSave($0.path) }))
    }

    // By its path: in a folder of saves ("www/save", "Saved/SaveGames", Touhou's "replay"), called so ("Save01.lsd",
    // "scoreth10.dat"), or of such a kind. A picture, a sound, a program or a shortcut that is only called so is none
    // ("Audio/SE/save.wav"), nor is a file "profile" but Profile.dat (Cave Story): every Java has one.
    private static func isSave(_ path: String) -> Bool { saves.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil }
    private static let saves = {
        let name = #"((auto|quick|ags)[ _-]?)?save[ds]?([ _-]?(game|data|file|slot|state)s?)*|(hi(gh)?[ _-]?)?scores?(th)?|replays?|profiles?(?=/|\.dat$)"#
        let other = "png|jpe?g|bmp|gif|ico|tga|dds|webp|svg|psd|pdf|wav|ogg|mp3|m4a|flac|wma|midi?|mp4|webm|ogv|avi|"
            + "exe|dll|bat|js|html?|css|py[co]?|rpyc?|rb|lua|gdc?|lnk|url|uasset|uexp|umap"
        return try! NSRegularExpression(pattern: #"(?i)(^|/)(\#(name))[ _-]?\d*(/|(\.[^/]*)?(?<!\.(\#(other)))$)|\.(sav|\w*save)$"#)
    }()

    // What MacShack Play is asked (ShackPlayStart "run"); nil: its program is gone.
    static func query(at game: URL, drive: URL? = nil, engine: String, screen: String, fps: String) -> [String: String]? {
        guard let record = windows(at: game), let exe = record.exe, let program = program(of: game, drive: drive) else { return nil }
        // Play links one folder into the C: drive it starts: the files as picked, or an installed game's own folder.
        let parts = exe.parts, shared = ["program files", "program files (x86)", "games", "gog games"]
        let deep = parts[0] != "pfx" ? 1 : parts.count > 3 && shared.contains(parts[2].lowercased()) ? 4 : 3
        let folder = (program as NSString).deletingLastPathComponent
        let install = record.drive != nil ? files(of: game, drive)!.path : game.path + "/" + parts.prefix(min(deep, parts.count - 1)).joined(separator: "/")
        // Split at spaces by Play. The first three: windows without 3D show too (but none that fills the screen); the game
        // isn't over while a program that it started runs, nor before its C: drive is written.
        let options = ["MADEIRA_GAME_WINDOWS=1", "MADEIRA_WAIT_CHILDREN=1", "MADEIRA_WAIT_SYSTEM_END=1"]
            + [("MACSHACK_SCREEN=", screen), ("MACSHACK_FPS=", fps)].filter { !$1.isEmpty && !$1.contains(" ") }.map { $0 + $1 }
        var query = ["exe": program, "install": install, "compat": game.path, "engine": engine, "options": options.joined(separator: " "),
                     "args": isGodot4(folder, parts.last!) ? "--rendering-driver opengl3" : ""]     // its default, Vulkan, isn't here
        if folder != install { query["workdir"] = folder }
        if let its = record.drive { query["drive"] = its.library }     // Play opens it first
        return query
    }
    private static func isGodot4(_ folder: String, _ file: String) -> Bool {
        let packs = [file.dropLast(4) + ".pck", file + ".pck"].map { $0.lowercased() }
        let pack = names(in: URL(fileURLWithPath: folder)).first { packs.contains($0.lowercased()) }
            .flatMap { try? FileHandle(forReadingFrom: URL(fileURLWithPath: folder + "/" + $0)).read(upToCount: 64) }
        let program = try? Data(contentsOf: URL(fileURLWithPath: folder + "/" + file), options: .mappedIfSafe)
        return program.flatMap { WindowsProgram.godotMajor(program: $0, pack: pack) } == 4
    }

    // MARK: files

    private struct Item {
        let path: String, info: stat
        var kind: mode_t { info.st_mode & S_IFMT }
        var isInCloud: Bool { info.st_flags & UInt32(SF_DATALESS) != 0 }        // reading it would download it
        var date: Date { Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9) }
    }
    private static func root(_ group: URL) -> URL { group.appendingPathComponent("LocalGames", isDirectory: true) }
    private static func exists(_ url: URL) -> Bool { var info = stat(); return lstat(url.path, &info) == 0 }
    private static func names(in folder: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
    private static func failure(_ path: String, _ why: Int32) -> any Error {
        why == ENOSPC ? CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: "There is not enough free space left."])
            : Failure("“\(path.parts.last ?? path)” could not be read or copied: \(String(cString: strerror(why))).")
    }
    // A new place where nothing looks like a game.
    private static func incoming(_ root: URL) throws -> URL {
        let all = root.appendingPathComponent(".incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: all, withIntermediateDirectories: true)
        leaveOutOfBackups(all)
        return all.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
    private static func leaveOutOfBackups(_ folder: URL) {
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }
    // Also what was locked in the original, when a copy ended before settle.
    private static func remove(_ url: URL) throws {
        guard exists(url) else { return }
        do { try FileManager.default.removeItem(at: url) } catch {
            for one in try walk(url.path) { lchflags(url.path + "/" + one.path, 0) }
            try FileManager.default.removeItem(at: url)
        }
    }

    // All that is in a folder, each folder before what is in it, links as links, without what Macs leave everywhere. What
    // can't be read is an error: no game with a hole in it. briefly: for look, which has to be quick wherever it is.
    private static func walk(_ top: String, briefly: Bool = false) throws -> [Item] {
        var tops = [strdup(top), nil], found: [Item] = []
        defer { free(tops[0]) }
        guard let tree = fts_open(&tops, FTS_PHYSICAL | FTS_COMFOLLOW | FTS_NOCHDIR, nil) else { throw failure(top, errno) }
        defer { fts_close(tree) }
        while true {
            errno = 0
            guard let at = fts_read(tree) else {
                if errno != 0 { throw failure(top, errno) }
                return found
            }
            let one = at.pointee, path = String(decoding: String(cString: one.fts_path).utf8.dropFirst(top.utf8.count + 1), as: UTF8.self)
            if [FTS_DNR, FTS_ERR, FTS_NS].contains(Int32(one.fts_info)) { throw failure(path.isEmpty ? top : path, one.fts_errno) }
            if one.fts_level == 0 || one.fts_info == FTS_DP { continue }
            let name = path.parts.last!, item = Item(path: path, info: one.fts_statp.pointee)
            if name.hasPrefix("._") || [".DS_Store", "__MACOSX", ".Trashes", ".Spotlight-V100", ".fseventsd"].contains(name) {
                fts_set(tree, at, FTS_SKIP)
                continue
            }
            found.append(item)
            guard briefly else { continue }
            if found.count > 200_000 { throw Failure(notOneGame) }
            guard item.kind == S_IFDIR else { continue }
            if name.lowercased().hasSuffix(".app") {        // this one file tells GameChoice what it is
                fts_set(tree, at, FTS_SKIP)
                var info = stat()
                if stat(top + "/" + path + "/Contents/Info.plist", &info) == 0 { found.append(Item(path: path + "/Contents/Info.plist", info: info)) }
            } else if one.fts_level >= 32 { fts_set(tree, at, FTS_SKIP) }
        }
    }

    // Files into another folder, each to its place there, and over one of the same name if they win; a program that is there
    // always stays, it is the new version's. For Windows Save and save are one name, on an iPad's disk two. Returns the names
    // there of those that were put.
    private static func put(_ files: Files, into top: URL, over wins: Bool = true) throws -> Set<String> {
        if files.items.isEmpty { return [] }
        try FileManager.default.createDirectory(at: top, withIntermediateDirectories: true)
        let there = Dictionary(try walk(top.path).map { ($0.path.lowercased(), $0) }) { first, _ in first }
        return try files.items.reduce(into: []) { put, one in
            let parts = one.path.parts
            var to = ""
            for (i, part) in parts.enumerated() {
                let next = to.isEmpty ? part : to + "/" + part
                to = there[next.lowercased()]?.path ?? next
                if i < parts.count - 1, mkdir(top.path + "/" + to, 0o755) != 0, errno != EEXIST { throw failure(to, errno) }
            }
            let isProgram = ["exe", "dll"].contains((to as NSString).pathExtension.lowercased())
            if let old = there[to.lowercased()], old.kind != S_IFDIR, isProgram || !wins { return }
            try copy(files.folder.path + "/" + one.path, to: top.path + "/" + to)
            put.insert(to)
        }
    }

    // The copies become the game's own: what was locked can be written and deleted, a date in the future (a .zip has no time
    // zone) is now, a link that leads out of the game goes. Returns the files.
    private static func settle(_ top: String) throws -> [String] {
        let now = Date(), locks = UInt32(UF_IMMUTABLE | UF_APPEND)
        return try walk(top).compactMap { one in
            let path = top + "/" + one.path
            if one.kind == S_IFLNK {
                let to = try FileManager.default.destinationOfSymbolicLink(atPath: path)
                if !staysInside(to, one.path.parts.count - 1), unlink(path) != 0 { throw failure(path, errno) }
                return nil
            }
            if one.info.st_flags & locks != 0 { lchflags(path, one.info.st_flags & ~locks) }
            if one.info.st_mode & 0o200 == 0 { chmod(path, one.info.st_mode | 0o600) }
            if one.date > now { utimes(path, nil) }
            return one.kind == S_IFREG ? one.path : nil
        }
    }
    // As ShackArchive has it: relative, its ".." all in front and no more of them than folders above the link.
    private static func staysInside(_ target: String, _ depth: Int) -> Bool {
        let parts = target.parts, up = parts.prefix { $0 == ".." }.count
        return target.utf8.first != 0x2F && up <= depth && !parts.dropFirst(up).contains("..")
    }

    // One add's way in. An object, because copyfile's callback is C and can hold nothing itself.
    private final class Copying {
        let title: String, total: Int64, progress: (String, Int64, Int64) -> Bool
        var done: Int64 = 0, isStopped = false
        init(_ title: String, _ total: Int64, _ progress: @escaping (String, Int64, Int64) -> Bool) {
            (self.title, self.total, self.progress) = (title, total, progress)
        }
        func goesOn(_ now: Int64 = 0, _ step: String? = nil) -> Bool {
            isStopped = isStopped || !progress(step ?? "Adding \(title)…", min(done + now, total), total)
            return !isStopped
        }
    }

    // A clone, at once and without taking room, where the disk can; else the bytes, with progress and Cancel in the middle.
    private static func copy(_ from: String, to: String, _ copying: Copying? = nil) throws {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        if let copying {
            let each: copyfile_callback_t = { what, stage, state, _, _, copying in
                if stage == COPYFILE_ERR { return COPYFILE_QUIT }       // going on would try the same write for ever
                var bytes: off_t = 0
                if what == COPYFILE_COPY_DATA { copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &bytes) }
                return Unmanaged<Copying>.fromOpaque(copying!).takeUnretainedValue().goesOn(bytes) ? COPYFILE_CONTINUE : COPYFILE_QUIT
            }
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(each, to: UnsafeRawPointer.self))
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(copying).toOpaque())
        }
        guard copyfile(from, to, state, copyfile_flags_t(COPYFILE_CLONE | COPYFILE_NOFOLLOW | COPYFILE_UNLINK)) == 0 else {
            let why = errno
            throw copying?.isStopped == true ? CancellationError() : failure(from, why)
        }
    }

    // A file that its cloud app has not downloaded yet: a coordinated read has it fetched, and only it. goesOn is asked all the
    // while; false cancels.
    static func fetch(_ file: String, _ goesOn: () -> Bool) throws {
        final class Wait: @unchecked Sendable { let coordinator = NSFileCoordinator(), over = DispatchSemaphore(value: 0); var error: NSError? }
        let wait = Wait()
        DispatchQueue.global(qos: .userInitiated).async {
            wait.coordinator.coordinate(readingItemAt: URL(fileURLWithPath: file), options: .withoutChanges, error: &wait.error) { _ in }
            wait.over.signal()
        }
        var isStopped = false
        while wait.over.wait(timeout: .now() + 0.1) == .timedOut {
            if !isStopped, !goesOn() { isStopped = true; wait.coordinator.cancel() }
        }
        if isStopped { throw CancellationError() }
        if let error = wait.error { throw Failure("“\(file.parts.last!)” could not be downloaded: \(error.localizedDescription)") }
    }
}
