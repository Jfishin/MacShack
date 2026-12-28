import Foundation

// The desktop's Files browser, without SwiftUI: what is in a folder (kinds, links, sizes), sorting, the path bar, the
// sidebar's places and Wine prefixes, a folder's size, a file's preview and back/forward. Read-only: nothing here
// writes, moves or deletes. host/probe/test_files_model.swift checks it on the Mac.

// What Files can see: MacShack's container and its App Group (shared with MacShack Play; nil without one).
struct FileRoots: Equatable {
    var container: URL
    var group: URL?
    var drives: [Drive] = []

    // A folder on an external drive (ShackDrive.h). url: where it is, or was before it was unplugged. steam: the Steam libraries
    // in it that Steam gets: names of folders in it, or "" for the folder itself
    struct Drive: Equatable { var library: String, name: String, url: URL, away = false, steam: Set<String> = [] }

    // The one of those that a path is in, and its path there ("": the folder itself). By the words alone: a drive may be slow, or gone.
    func onDrive(_ url: URL) -> (drive: Drive, path: String)? {
        func plain(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path }
        let path = plain(url.path)
        for drive in drives {
            let start = plain(drive.url.path)
            if path == start { return (drive, "") }
            if path.hasPrefix(start + "/") { return (drive, String(path.dropFirst(start.count + 1))) }
        }
        return nil
    }
}

enum FileKind: Equatable { case folder, app, picture, text, plist, other }

// A link's target: inside MacShack's roots, outside them (still followed if iOS lets MacShack read it), or missing.
enum FileLink: Hashable {
    case inside(URL), outside(URL), broken(String)
}

struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let kind: FileKind   // a link's is its target's
    let link: FileLink?
    let onDisk: Int64?   // files only; a folder's is added up on request (FilesModel.diskSize)
    let modified: Date?
    var id: URL { url }
}

enum FileSort: String, CaseIterable { case name, date, size, kind }

struct FilePlace: Identifiable, Hashable {
    enum Section { case favorites, locations, prefixes }
    let title: String
    let symbol: String
    let url: URL
    let section: Section
    var id: String { "\(title)|\(url.path)" }
}

enum FilePreview {
    case text(String, truncated: Bool)
    case picture(URL)
    case none
}

// Back and forward, as a Mac window keeps them.
struct FileHistory: Equatable {
    private(set) var current: URL
    private(set) var back: [URL] = []
    private(set) var forward: [URL] = []

    init(current: URL) { self.current = current }

    mutating func go(to url: URL) {
        guard url != current else { return }
        back.append(current)
        current = url
        forward = []
    }
    @discardableResult mutating func goBack() -> Bool {
        guard let last = back.popLast() else { return false }
        forward.append(current)
        current = last
        return true
    }
    @discardableResult mutating func goForward() -> Bool {
        guard let next = forward.popLast() else { return false }
        back.append(current)
        current = next
        return true
    }
}

enum FilesModel {
    static let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "tif", "tiff", "bmp", "webp", "tga", "ico", "icns"]
    static let texts: Set<String> = ["txt", "log", "vdf", "cfg", "ini", "json", "xml", "reg", "conf", "yaml", "yml", "md", "sh",
                                     "lua", "toml", "csv", "acf", "properties", "inf", "url", "html", "css", "js", "py", "strings"]

    private static var fm: FileManager { .default }
    private static func real(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
    // One spelling for a place however it was reached (a listing keeps /private/var, a resolved link drops /private).
    static func realPath(_ url: URL) -> String { real(url) }

    static func kind(name: String, directory: Bool) -> FileKind {
        let ext = (name as NSString).pathExtension.lowercased()
        if directory { return ext == "app" ? .app : .folder }
        if ext == "plist" { return .plist }
        if pictures.contains(ext) { return .picture }
        return texts.contains(ext) ? .text : .other
    }

    // The root a path is under (the longest match), with its title.
    private static func root(of url: URL, roots: FileRoots) -> (title: String, path: String)? {
        let path = real(url)
        let drive = (roots.onDrive(url) ?? roots.onDrive(URL(fileURLWithPath: path)))?.drive     // no word to the others: one may hang
        let candidates = [("MacShack", roots.container), ("Shared", roots.group), (drive?.name ?? "", drive?.url)].compactMap { t, u in u.map { (t, real($0)) } }
        return candidates.filter { path == $0.1 || path.hasPrefix($0.1 + "/") }.max { $0.1.count < $1.1.count }
    }

    static func isInside(_ url: URL, roots: FileRoots) -> Bool { root(of: url, roots: roots) != nil }

    static func list(_ folder: URL, roots: FileRoots, showHidden: Bool) throws -> [FileItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                                      .fileSizeKey, .contentModificationDateKey]
        let urls = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: showHidden ? [] : [.skipsHiddenFiles])
        return urls.map { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            guard v?.isSymbolicLink == true else {
                let directory = v?.isDirectory == true
                let size = directory ? nil : (v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? v?.fileSize).map(Int64.init)
                return FileItem(url: url, name: name, kind: kind(name: name, directory: directory), link: nil, onDisk: size,
                                modified: v?.contentModificationDate)
            }
            let (link, kind) = follow(url, in: folder, roots: roots)
            return FileItem(url: url, name: name, kind: kind, link: link, onDisk: nil, modified: v?.contentModificationDate)
        }
    }

    // Where a link leads, and the kind of what is there.
    private static func follow(_ url: URL, in folder: URL, roots: FileRoots) -> (FileLink, FileKind) {
        guard let dest = try? fm.destinationOfSymbolicLink(atPath: url.path) else { return (.broken(""), .other) }
        let path = ((dest.hasPrefix("/") ? dest : folder.path + "/" + dest) as NSString).standardizingPath
        var directory: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &directory) else { return (.broken(dest), .other) }
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let k = kind(name: target.lastPathComponent, directory: directory.boolValue)
        return (isInside(target, roots: roots) ? .inside(target) : .outside(target), k)
    }

    // Folders first when by name (as on a Mac); names compare as Finder does ("file 2" before "file 10").
    static func sorted(_ items: [FileItem], by sort: FileSort, ascending: Bool) -> [FileItem] {
        func byName(_ a: FileItem, _ b: FileItem) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        let order: [FileKind] = [.folder, .app, .text, .plist, .picture, .other]
        let up: [FileItem]
        switch sort {
        case .name:
            up = items.sorted { a, b in
                let fa = a.kind == .folder, fb = b.kind == .folder
                return fa != fb ? fa : byName(a, b)
            }
        case .date: up = items.sorted { ($0.modified ?? .distantPast, $0.name) < ($1.modified ?? .distantPast, $1.name) }
        case .size: up = items.sorted { a, b in (a.onDisk ?? -1) != (b.onDisk ?? -1) ? (a.onDisk ?? -1) < (b.onDisk ?? -1) : byName(a, b) }
        case .kind:
            up = items.sorted { a, b in
                let ia = order.firstIndex(of: a.kind)!, ib = order.firstIndex(of: b.kind)!
                return ia != ib ? ia < ib : byName(a, b)
            }
        }
        guard !ascending else { return up }
        if sort == .name {   // folders stay first
            return up.filter { $0.kind == .folder }.reversed() + up.filter { $0.kind != .folder }.reversed()
        }
        return up.reversed()
    }

    // The path bar: from the nearest root ("MacShack ▸ Documents ▸ Logs"), or from / outside them.
    static func pathParts(_ url: URL, roots: FileRoots) -> [(title: String, url: URL)] {
        let path = real(url)
        let (title, start) = root(of: url, roots: roots) ?? ("/", "/")
        var parts = [(title, URL(fileURLWithPath: start))]
        var at = start == "/" ? "" : start
        for name in path.dropFirst(start.count).split(separator: "/") {
            at += "/" + name
            parts.append((String(name), URL(fileURLWithPath: at)))
        }
        return parts
    }

    // The sidebar's Favorites and Locations that exist (prefixes come from `prefixes`, found in the background).
    static func places(_ roots: FileRoots) -> [FilePlace] {
        let c = roots.container, g = roots.group
        let all: [(String, String, URL?, FilePlace.Section)] = [
            ("Home", "house", g?.appendingPathComponent("Home"), .favorites),
            ("Games", "gamecontroller", c.appendingPathComponent("Documents/Games"), .favorites),
            ("Local Games", "arcade.stick", g?.appendingPathComponent("LocalGames"), .favorites),   // the Windows games among them
            ("Logs", "doc.text", c.appendingPathComponent("Documents/Logs"), .favorites),
            ("Steam", "cloud", g?.appendingPathComponent("Home/Library/Application Support/Steam"), .favorites),
            ("Steam Games", "play.square.stack", g?.appendingPathComponent("Home/Library/Application Support/Steam/steamapps/common"), .favorites),
            ("Windows Games", "pc", g?.appendingPathComponent("SteamLibrary/steamapps/common"), .favorites),   // MacShack Play's library
            ("Windows", "square.grid.2x2", g?.appendingPathComponent("Windows"), .favorites),
            ("MacShack", "internaldrive", c, .locations),
            ("Shared", "shippingbox", g, .locations),
        ]
        return all.compactMap { title, symbol, url, section in
            guard let url, fm.fileExists(atPath: url.path) else { return nil }
            // + makes this folder for a Mac game too, which only passes through its .incoming
            if title == "Local Games", (try? fm.contentsOfDirectory(atPath: url.path))?.contains(where: { !$0.hasPrefix(".") }) != true { return nil }
            return FilePlace(title: title, symbol: symbol, url: url, section: section)
        } + roots.drives.map {   // unplugged ones too: they say so
            FilePlace(title: $0.name, symbol: $0.away ? "externaldrive.badge.exclamationmark" : "externaldrive", url: $0.url, section: .locations)
        }
    }

    // Wine prefixes under the App Group: folders with both drive_c and system.reg, down to `depth`, links not followed,
    // nothing inside a prefix searched. Steam's (compatdata/<appid>/pfx) are named "Steam <appid>", others by folder.
    static func prefixes(in group: URL, depth: Int = 6) -> [FilePlace] {
        guard let walk = fm.enumerator(at: group, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return [] }
        var found: [FilePlace] = []
        while let url = walk.nextObject() as? URL {
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard v?.isDirectory == true, v?.isSymbolicLink != true else { if v?.isSymbolicLink == true { walk.skipDescendants() }; continue }
            if url.lastPathComponent == "drive_c" { walk.skipDescendants(); continue }
            if walk.level >= depth { walk.skipDescendants() }
            let drive = url.appendingPathComponent("drive_c")
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: drive.path, isDirectory: &isDir), isDir.boolValue,
                  fm.fileExists(atPath: url.appendingPathComponent("system.reg").path) else { continue }
            walk.skipDescendants()
            var title = url.lastPathComponent
            if title == "pfx" {
                let owner = url.deletingLastPathComponent()
                title = owner.deletingLastPathComponent().lastPathComponent == "compatdata" ? "Steam \(owner.lastPathComponent)" : owner.lastPathComponent
            }
            found.append(FilePlace(title: title, symbol: "wineglass", url: drive, section: .prefixes))
        }
        return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // Space on disk and bytes, links not followed.
    static func diskSize(_ url: URL) -> (onDisk: Int64, bytes: Int64) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        func add(_ u: URL, _ total: inout (onDisk: Int64, bytes: Int64)) {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return }
            let bytes = Int64(v.fileSize ?? 0)
            total.bytes += bytes
            total.onDisk += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? Int(bytes))
        }
        var total: (onDisk: Int64, bytes: Int64) = (0, 0)
        add(url, &total)
        if let walk = fm.enumerator(at: url, includingPropertiesForKeys: keys) {
            while let u = walk.nextObject() as? URL { add(u, &total) }
        }
        return total
    }

    // Text (the first `cap` bytes), a plist as XML (binary ones too), a picture by its URL; nothing for the rest.
    static func preview(_ url: URL, cap: Int = 262_144) -> FilePreview {
        let k = kind(name: url.lastPathComponent, directory: false)
        switch k {
        case .picture: return .picture(url)
        case .plist:
            if let data = try? Data(contentsOf: url), data.count <= 8 * cap,
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
               let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                let text = String(decoding: xml, as: UTF8.self)
                return .text(String(text.prefix(cap)), truncated: text.count > cap)
            }
            return text(url, cap: cap)
        case .text: return text(url, cap: cap)
        default: return .none
        }
    }

    private static func text(_ url: URL, cap: Int) -> FilePreview {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .none }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: cap)) ?? Data()
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? data.count
        return .text(String(decoding: data, as: UTF8.self), truncated: size > cap)
    }

    // A Mac app's icon: Contents/Info.plist's CFBundleIconFile in Contents/Resources (".icns" added when left off),
    // else the first .icns there.
    static func appIconData(_ app: URL) -> Data? {
        let contents = app.appendingPathComponent("Contents"), resources = contents.appendingPathComponent("Resources")
        var file: URL?
        if let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
           let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let name = info["CFBundleIconFile"] as? String, !name.isEmpty {
            file = resources.appendingPathComponent((name as NSString).pathExtension.isEmpty ? name + ".icns" : name)
        }
        if file.map({ !fm.fileExists(atPath: $0.path) }) ?? true {
            file = (try? fm.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil))?.first { $0.pathExtension == "icns" }
        }
        return file.flatMap { try? Data(contentsOf: $0) }
    }
}
