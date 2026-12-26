// Mac check: swiftc -parse-as-library host/FilesModel.swift host/probe/test_files_model.swift -o /tmp/t && /tmp/t
// expect `files model ok`.
import Foundation

@main struct TestFilesModel {
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); exit(1) } }
    static var fm: FileManager { .default }

    static func dir(_ url: URL) { try! fm.createDirectory(at: url, withIntermediateDirectories: true) }
    static func file(_ url: URL, _ text: String = "x") { dir(url.deletingLastPathComponent()); try! Data(text.utf8).write(to: url) }

    static func main() {
        // A container and an App Group, as on the device, reached through a link (as /var is on iOS).
        let base = fm.temporaryDirectory.appendingPathComponent("files-\(getpid())", isDirectory: true)
        try? fm.removeItem(at: base)
        let real = base.appendingPathComponent("real", isDirectory: true)
        let container = real.appendingPathComponent("Container", isDirectory: true)
        let group = real.appendingPathComponent("Group", isDirectory: true)
        dir(container); dir(group)
        try! fm.createSymbolicLink(at: base.appendingPathComponent("var"), withDestinationURL: real)
        let viaLink = base.appendingPathComponent("var/Container", isDirectory: true)
        let roots = FileRoots(container: viaLink, group: group)

        // Listing and kinds.
        let docs = container.appendingPathComponent("Documents", isDirectory: true)
        file(docs.appendingPathComponent("notes.txt"), "hello")
        file(docs.appendingPathComponent(".hidden"))
        file(docs.appendingPathComponent("config.vdf"))
        file(docs.appendingPathComponent("Shot.PNG"))
        file(docs.appendingPathComponent("prefs.plist"))
        file(docs.appendingPathComponent("blob.bin"))
        dir(docs.appendingPathComponent("Games/Hades.app/Contents"))
        dir(docs.appendingPathComponent("beta"))
        dir(docs.appendingPathComponent("Alpha"))
        let items = try! FilesModel.list(docs, roots: roots, showHidden: false)
        check(!items.contains { $0.name == ".hidden" }, "hidden files left out")
        check(try! FilesModel.list(docs, roots: roots, showHidden: true).contains { $0.name == ".hidden" }, "and shown on request")
        func kind(_ name: String, in list: [FileItem] = items) -> FileKind? { list.first { $0.name == name }?.kind }
        check(kind("notes.txt") == .text && kind("config.vdf") == .text, "text by extension")
        check(kind("Shot.PNG") == .picture, "a picture, any case")
        check(kind("prefs.plist") == .plist && kind("blob.bin") == .other && kind("Alpha") == .folder, "plist, other, folder")
        let games = try! FilesModel.list(docs.appendingPathComponent("Games"), roots: roots, showHidden: false)
        check(kind("Hades.app", in: games) == .app, "an .app folder is an app")
        check(items.first { $0.name == "notes.txt" }!.onDisk! > 0 && items.first { $0.name == "Alpha" }!.onDisk == nil,
              "files have a size on disk; folders none until asked")

        // Links: a folder beside, a relative one, outside (z: → /), broken.
        let links = group.appendingPathComponent("Home/links", isDirectory: true)
        dir(links)
        dir(group.appendingPathComponent("Home/Games"))
        try! fm.createSymbolicLink(atPath: links.appendingPathComponent("abs").path, withDestinationPath: group.appendingPathComponent("Home/Games").path)
        try! fm.createSymbolicLink(atPath: links.appendingPathComponent("rel").path, withDestinationPath: "../Games")
        try! fm.createSymbolicLink(atPath: links.appendingPathComponent("z:").path, withDestinationPath: "/")
        try! fm.createSymbolicLink(atPath: links.appendingPathComponent("gone").path, withDestinationPath: "../nothing")
        try! fm.createSymbolicLink(atPath: links.appendingPathComponent("into container").path, withDestinationPath: docs.path)
        let ls = try! FilesModel.list(links, roots: roots, showHidden: false)
        func link(_ n: String) -> FileLink? { ls.first { $0.name == n }?.link }
        // (target path, inside?) of a working link; nil for broken.
        func target(_ n: String) -> (String, Bool)? {
            switch link(n) {
            case .inside(let u): (u.path, true)
            case .outside(let u): (u.path, false)
            default: nil
            }
        }
        let gamesPath = group.appendingPathComponent("Home/Games").resolvingSymlinksInPath().path
        check(target("abs")?.0 == gamesPath && target("abs")?.1 == true, "a link inside: \(String(describing: link("abs")))")
        check(target("rel")?.0 == gamesPath && target("rel")?.1 == true, "a relative link resolves from its folder: \(String(describing: link("rel")))")
        check(target("z:")?.0 == "/" && target("z:")?.1 == false, "a link to / is outside MacShack: \(String(describing: link("z:")))")
        check(link("gone") == .broken("../nothing"), "a link to nothing is broken")
        check(target("into container")?.1 == true, "the container through its real path is inside: \(String(describing: link("into container")))")
        // Show Original: a listed item and a link's target name the same place however each was reached (/var vs /private/var).
        let listedGames = try! FilesModel.list(group.appendingPathComponent("Home"), roots: roots, showHidden: false).first { $0.name == "Games" }!.url
        if case .inside(let t) = link("abs") { check(FilesModel.realPath(listedGames) == FilesModel.realPath(t), "same place, same real path") }
        let viaVar = try! FilesModel.list(viaLink.appendingPathComponent("Documents"), roots: roots, showHidden: false).first { $0.name == "notes.txt" }!.url
        check(FilesModel.realPath(viaVar) == FilesModel.realPath(docs.appendingPathComponent("notes.txt")), "through a linked folder too")
        check(ls.first { $0.name == "abs" }!.kind == .folder && ls.first { $0.name == "gone" }!.kind == .other, "a link takes its target's kind")

        // Sorting: folders first by name, case-insensitive; size biggest first.
        let sorted = FilesModel.sorted(items, by: .name, ascending: true).map(\.name)
        check(Array(sorted.prefix(3)) == ["Alpha", "beta", "Games"], "folders first, case-insensitive: \(sorted)")
        file(docs.appendingPathComponent("big.log"), String(repeating: "y", count: 40_000))
        let bySize = FilesModel.sorted(try! FilesModel.list(docs, roots: roots, showHidden: false), by: .size, ascending: false)
        check(bySize.first { $0.kind != .folder }?.name == "big.log", "by size, biggest first")

        // Path bar: from the nearest root.
        let parts = FilesModel.pathParts(group.appendingPathComponent("Home/Games"), roots: roots)
        check(parts.map(\.title) == ["Shared", "Home", "Games"], "path parts under the group: \(parts.map(\.title))")
        check(FilesModel.pathParts(viaLink.appendingPathComponent("Documents/Games"), roots: roots).map(\.title) == ["MacShack", "Documents", "Games"],
              "path parts under the container")
        check(FilesModel.pathParts(URL(fileURLWithPath: "/usr/lib"), roots: roots).map(\.title) == ["/", "usr", "lib"], "outside: from /")
        check(FilesModel.isInside(docs, roots: roots) && !FilesModel.isInside(URL(fileURLWithPath: "/usr"), roots: roots), "inside or not")

        // Places: only those that exist.
        dir(docs.appendingPathComponent("Logs"))
        let places = FilesModel.places(roots)
        let titles = places.map(\.title)
        check(titles.contains("Home") && titles.contains("Games") && titles.contains("Logs"), "existing favorites: \(titles)")
        check(!titles.contains("Steam") && !titles.contains("Windows"), "missing ones left out: \(titles)")
        check(places.filter { $0.section == .locations }.map(\.title) == ["MacShack", "Shared"], "locations")
        // The external drive's folder, there or not
        var driven = roots
        driven.drives = [.init(library: "one", name: "Games", url: base.appendingPathComponent("Drive/Games")), .init(library: "two", name: "Games 2", url: base.appendingPathComponent("Other/Games"))]
        driven.drives[1].away = true
        check(FilesModel.places(driven).suffix(2).first.map { $0.title == "Games" && $0.symbol == "externaldrive" } == true && FilesModel.places(driven).last.map { $0.title == "Games 2" && $0.symbol == "externaldrive.badge.exclamationmark" && $0.section == .locations } == true, "an unplugged drive stays, and says so")
        try! fm.createDirectory(at: driven.drives[0].url.appendingPathComponent("A/B"), withIntermediateDirectories: true)
        driven.drives[1].away = false
        check(FilesModel.places(driven).last?.symbol == "externaldrive", "a drive")
        check(FilesModel.pathParts(driven.drives[0].url.appendingPathComponent("A/B"), roots: driven).map(\.title) == ["Games", "A", "B"], "the path bar starts at the drive's folder")
        check(!FilesModel.places(FileRoots(container: viaLink, group: nil)).contains { $0.title == "Shared" }, "no group, no Shared")

        let windows = group.appendingPathComponent("SteamLibrary/steamapps/common", isDirectory: true)
        check(!titles.contains("Windows Games"), "no Windows games yet")
        dir(windows)
        check(FilesModel.places(roots).first { $0.title == "Windows Games" }?.url.path == windows.path, "Windows games: MacShack Play's library")

        check(!titles.contains("Local Games"), "no Windows game added yet")
        dir(group.appendingPathComponent("LocalGames/.incoming"))
        check(!FilesModel.places(roots).contains { $0.title == "Local Games" }, "nor with a Mac game, which only passed through")
        dir(group.appendingPathComponent("LocalGames/Tiny Town"))
        let now = FilesModel.places(roots).map(\.title)
        check(now.firstIndex(of: "Local Games") == now.firstIndex(of: "Games")! + 1, "Windows games of Local Games, after the Mac ones: \(now)")

        // Prefixes: drive_c and system.reg together, not below the depth, not inside one already found.
        let steamPfx = group.appendingPathComponent("SteamLibrary/steamapps/compatdata/123/pfx", isDirectory: true)
        dir(steamPfx.appendingPathComponent("drive_c/users/steamuser")); file(steamPfx.appendingPathComponent("system.reg"))
        dir(steamPfx.appendingPathComponent("drive_c/inner/drive_c")); file(steamPfx.appendingPathComponent("drive_c/inner/system.reg"))
        let hades = group.appendingPathComponent("Home/Prefixes/Hades", isDirectory: true)
        dir(hades.appendingPathComponent("drive_c")); file(hades.appendingPathComponent("system.reg"))
        dir(group.appendingPathComponent("Home/NotOne/drive_c"))
        let deep = group.appendingPathComponent("a/b/c/d/e/f/g/Deep", isDirectory: true)
        dir(deep.appendingPathComponent("drive_c")); file(deep.appendingPathComponent("system.reg"))
        let found = FilesModel.prefixes(in: group)
        check(Set(found.map(\.title)) == ["Steam 123", "Hades"], "prefixes found: \(found.map(\.title))")
        check(found.first { $0.title == "Steam 123" }?.url.lastPathComponent == "drive_c" && found.allSatisfy { $0.section == .prefixes },
              "a prefix opens its drive_c")

        // Size on disk, no link following.
        let sized = group.appendingPathComponent("Sized", isDirectory: true)
        file(sized.appendingPathComponent("a"), String(repeating: "a", count: 10_000))
        file(sized.appendingPathComponent("sub/b"), String(repeating: "b", count: 5_000))
        try! fm.createSymbolicLink(atPath: sized.appendingPathComponent("loop").path, withDestinationPath: group.path)
        let size = FilesModel.diskSize(sized)
        check(size.bytes >= 15_000 && size.bytes < 16_000 && size.onDisk >= size.bytes, "folder size: \(size)")

        // Preview: text capped, binary plist as XML, pictures by URL, others none.
        let longText = docs.appendingPathComponent("long.log")
        file(longText, String(repeating: "z", count: 1_000))
        if case .text(let t, let truncated) = FilesModel.preview(longText, cap: 100) { check(t.count == 100 && truncated, "text capped") }
        else { check(false, "a log previews as text") }
        let bin = docs.appendingPathComponent("bin.plist")
        try! PropertyListSerialization.data(fromPropertyList: ["Answer": 42], format: .binary, options: 0).write(to: bin)
        if case .text(let t, _) = FilesModel.preview(bin) { check(t.contains("<key>Answer</key>") && t.contains("<integer>42</integer>"), "binary plist as XML") }
        else { check(false, "a plist previews as text") }
        if case .picture = FilesModel.preview(docs.appendingPathComponent("Shot.PNG")) {} else { check(false, "a picture previews as one") }
        if case .none = FilesModel.preview(docs.appendingPathComponent("blob.bin")) {} else { check(false, "other: no preview") }

        // An app's icon from its Info.plist's CFBundleIconFile (without .icns, as many write it).
        let app = docs.appendingPathComponent("Games/Hades.app/Contents", isDirectory: true)
        try! PropertyListSerialization.data(fromPropertyList: ["CFBundleIconFile": "Hades"], format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 1, count: 24)
        var icns = Data("icns".utf8); var total = UInt32(8 + 8 + png.count).bigEndian; icns.append(Data(bytes: &total, count: 4))
        icns.append(Data("ic09".utf8)); var len = UInt32(8 + png.count).bigEndian; icns.append(Data(bytes: &len, count: 4)); icns.append(png)
        dir(app.appendingPathComponent("Resources")); try! icns.write(to: app.appendingPathComponent("Resources/Hades.icns"))
        check(FilesModel.appIconData(docs.appendingPathComponent("Games/Hades.app")) == icns, "an app's icon from its .icns")
        check(FilesModel.appIconData(docs.appendingPathComponent("Alpha")) == nil, "no icon for a folder")

        // History.
        var h = FileHistory(current: docs)
        h.go(to: docs.appendingPathComponent("Alpha")); h.go(to: docs.appendingPathComponent("beta"))
        check(h.goBack() && h.current.lastPathComponent == "Alpha" && h.goBack() && h.current == docs && !h.goBack(), "back")
        check(h.goForward() && h.current.lastPathComponent == "Alpha", "forward")
        h.go(to: group)
        check(!h.goForward() && h.current == group, "going somewhere new clears forward")
        h.go(to: group)
        check(h.goBack() && h.current.lastPathComponent == "Alpha", "going to where you are adds nothing")

        try? fm.removeItem(at: base)
        print("files model ok")
    }
}
