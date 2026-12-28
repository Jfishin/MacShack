import CoreGraphics
import Foundation
import Observation

// What Files pins to the desktop: Steam games (they start with silent Steam: ShackSteamSilent.h), Local Games and
// folders. Without SwiftUI: which of the three a file is, Steam's name and number for a game's folder, the pins kept in
// UserDefaults, and their pictures. host/probe/test_desktop_pins.swift checks it on the Mac.

struct DeskPin: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case steam, local, folder }
    enum Root: String, Codable { case container, group }
    var kind: Kind
    var title: String
    var root: Root      // where path starts: iOS can move both containers between launches, so no full path is kept
    var path: String    // a Steam game on an external drive: SteamDrive/<the drive folder's id>/<its path there>, a name and no place
    var app: UInt32?    // Steam's number for the game
    var id: String { app.map { "steam/\($0)" } ?? "\(root.rawValue)/\(path)" }

    static func onDrive(_ library: String) -> String { "SteamDrive/\(library)/" }
    func drive(_ roots: FileRoots) -> (drive: FileRoots.Drive, path: String)? {
        guard kind == .steam, let drive = roots.drives.first(where: { path.hasPrefix(Self.onDrive($0.library)) }) else { return nil }
        return (drive, String(path.dropFirst(Self.onDrive(drive.library).count)))
    }
    // Its Steam library there, as Drive.steam has it.
    private static func steamFolder(_ path: String) -> String? {
        let parts = path.split(separator: "/")
        return parts.firstIndex { $0.lowercased() == "steamapps" }.flatMap { $0 < 2 ? $0 == 0 ? "" : String(parts[0]) : nil }
    }
    // That library as AppModel.steamPlaces has it, and why Steam can't start the game now; nil: it can, or the game is on this device.
    func steamPlace(_ roots: FileRoots) -> String? { drive(roots).flatMap { its in Self.steamFolder(its.path).map { its.drive.library + "/" + $0 } } }
    func trouble(_ roots: FileRoots) -> String? {
        guard let (drive, path) = drive(roots) else { return nil }
        if drive.away {
            return "The external drive with the folder “\(drive.name)” isn't plugged in. Plug it back in to play “\(title)”. If it is plugged in, unplug it first: iPadOS closes a drive when a big game leaves too little memory."
        }
        guard let folder = Self.steamFolder(path), !drive.steam.contains(folder) else { return nil }
        return "Steam doesn't have this library on the drive yet. In Settings > External Drive, turn on Use “\(folder.isEmpty ? drive.name : folder)” with Steam, then try “\(title)” again."
    }

    func url(_ roots: FileRoots) -> URL? {
        if let (drive, path) = drive(roots) { return drive.url.appendingPathComponent(path) }
        return (root == .group ? roots.group : roots.container)?.appendingPathComponent(path)
    }

    enum Failure: LocalizedError {
        case unknownGame(String), outside(String), notYet(String)
        var errorDescription: String? {
            switch self {
            case .unknownGame(let name): "Steam has no record of “\(name)” (no appmanifest file beside its library folder). Install it in Steam first."
            case .notYet(let why): why
            case .outside(let name): "“\(name)” is outside the folders MacShack keeps, so it can't be pinned."
            }
        }
    }

    // What pinning this item would make, almost from its path alone (Files asks for every menu it shows); nil: not
    // something to pin. A Steam game is its folder in steamapps/common, any Mac app or Windows .exe inside it, or its
    // appmanifest_<number>.acf: the same pin each way, for the game. Steam decides what it starts. A Windows game of Local
    // Games is its folder once its record is there (LocalGames.swift).
    // On an external drive (roots) a Windows .exe or a Mac app is one of Local Games, which keeps its record on this device; in a
    // Steam library there a game is Steam's, as here. No other folder: an older MacShack could not read such a pin.
    static func kind(of url: URL, _ file: FileKind, roots: FileRoots? = nil) -> Kind? {
        if let roots, let (drive, at) = roots.onDrive(url) {
            if drive.away { return nil }
            if at.lowercased().split(separator: "/").contains("steamapps") { return steamFolder(at) != nil && isSteams(url, file) ? .steam : nil }
            return isProgram(url, file) ? .local : nil
        }
        if isSteams(url, file) { return .steam }
        let above = url.deletingLastPathComponent()
        let isGame = above.lastPathComponent == "LocalGames" && FileManager.default.fileExists(atPath: url.appendingPathComponent("game.json").path)
        if file == .app { return isGame || above.pathComponents.suffix(2) == ["Documents", "Games"] ? .local : nil }   // isGame: on the external drive
        guard file == .folder else { return nil }
        return isGame ? .local : .folder
    }

    private static func isProgram(_ url: URL, _ file: FileKind) -> Bool { file == .app || file != .folder && url.pathExtension.lowercased() == "exe" }
    private static func isSteams(_ url: URL, _ file: FileKind) -> Bool {
        if let (_, inside) = library(url), isProgram(url, file) || inside.count == 1 && file == .folder { return true }
        return manifestNumber(url) != nil
    }

    // Reads Steam's manifests: off the main thread.
    static func make(_ url: URL, _ file: FileKind, roots: FileRoots) throws -> DeskPin {
        let name = url.lastPathComponent
        func pin(_ kind: Kind, _ title: String, _ place: URL, app: UInt32? = nil) throws -> DeskPin {
            guard let (root, path) = relative(place, roots) else { throw Failure.outside(name) }
            return DeskPin(kind: kind, title: title, root: root, path: path, app: app)
        }
        switch kind(of: url, file, roots: roots) {
        case .steam:
            guard let game = steamGame(url) else { throw Failure.unknownGame(name) }
            let made = try pin(.steam, game.name, game.folder, app: game.app)
            if let why = made.trouble(roots) { throw Failure.notYet(why) }
            return made
        case .local: return try pin(.local, file == .app ? url.deletingPathExtension().lastPathComponent : name, url)
        case .folder: return try pin(.folder, name, url)
        case nil: throw Failure.outside(name)
        }
    }

    static func relative(_ url: URL, _ roots: FileRoots) -> (Root, String)? {
        if let (drive, at) = roots.onDrive(url) { return (.group, onDrive(drive.library) + at) }     // by the words alone, as there
        let path = FilesModel.realPath(url)
        for (root, place) in [(Root.group, roots.group), (.container, roots.container)] {
            guard let place else { continue }
            let start = FilesModel.realPath(place)
            if path == start { return (root, "") }
            if path.hasPrefix(start + "/") { return (root, String(path.dropFirst(start.count + 1))) }
        }
        return nil
    }

    // A path in a Steam library: its steamapps folder, and what follows steamapps/common/.
    private static func library(_ url: URL) -> (steamapps: URL, inside: [String])? {
        let parts = url.pathComponents
        guard let i = parts.indices.last(where: { $0 > 0 && parts[$0].lowercased() == "common" && parts[$0 - 1].lowercased() == "steamapps" }),
              i + 1 < parts.count else { return nil }
        return (URL(fileURLWithPath: NSString.path(withComponents: Array(parts[..<i]))), Array(parts[(i + 1)...]))
    }
    private static func manifestNumber(_ url: URL) -> UInt32? {
        let name = url.lastPathComponent
        guard name.hasPrefix("appmanifest_"), name.hasSuffix(".acf") else { return nil }
        return UInt32(name.dropFirst(12).dropLast(4))
    }

    // Steam's own record of an installed game (steamapps/appmanifest_<number>.acf): number, name, folder in common.
    static func steamGame(_ url: URL) -> (app: UInt32, name: String, folder: URL)? {
        func read(_ manifest: URL) -> (app: UInt32, name: String, folder: URL)? {
            guard let data = try? Data(contentsOf: manifest),
                  let state = VDFParser.parseTextVDF(from: data)["AppState"] as? [String: Any],
                  let app = (state["appid"] as? String).flatMap({ UInt32($0) }), app != 0,
                  let folder = state["installdir"] as? String, !folder.isEmpty, !folder.contains("/"), folder != ".." else { return nil }
            let name = (state["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folder
            return (app, name, manifest.deletingLastPathComponent().appendingPathComponent("common").appendingPathComponent(folder))
        }
        if manifestNumber(url) != nil { return read(url) }
        guard let (steamapps, inside) = library(url) else { return nil }
        let files = (try? FileManager.default.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil)) ?? []
        return files.lazy.filter { manifestNumber($0) != nil }.compactMap(read)
            .first { $0.folder.lastPathComponent.compare(inside[0], options: .caseInsensitive) == .orderedSame }
    }

    // A game's picture: its app's own icon, or what LocalGames took from a Windows program; else the art Steam keeps for
    // it. nil: draw a symbol.
    func picture(_ roots: FileRoots) -> Data? {
        guard kind != .folder, let place = url(roots) else { return nil }
        if kind == .local, let icon = try? Data(contentsOf: place.appendingPathComponent("icon.png")) { return icon }
        let fm = FileManager.default
        let inside = (try? fm.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? []
        let apps = [place] + inside.filter { $0.pathExtension.lowercased() == "app" }.sorted { $0.path < $1.path }
        if let icon = apps.lazy.compactMap({ FilesModel.appIconData($0) }).first { return icon }
        guard let app, let group = roots.group else { return nil }
        let art = group.appendingPathComponent("Home/Library/Application Support/Steam/appcache/librarycache/\(app)")
        let files = (fm.enumerator(at: art, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        for name in ["library_600x900.jpg", "library_capsule.jpg", "header.jpg"] {
            if let file = files.first(where: { $0.lastPathComponent == name }), let data = try? Data(contentsOf: file) { return data }
        }
        return nil
    }
}

@Observable @MainActor
final class DesktopPins {
    @ObservationIgnored private let defaults: UserDefaults
    private(set) var all: [DeskPin] { didSet { defaults.set(try? JSONEncoder().encode(all), forKey: "desktop.pins") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func kept<T: Decodable>(_ key: String) -> T? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        all = kept("desktop.pins") ?? []
        cells = kept("desktop.pins.cells") ?? [:]
        spots = kept("desktop.pins.spots") ?? [:]
    }

    func add(_ pin: DeskPin) { if !all.contains(where: { $0.id == pin.id }) { all.append(pin) } }
    func remove(_ pin: DeskPin) {
        all.removeAll { $0.id == pin.id }
        cells[pin.id] = nil
        spots[pin.id] = nil
    }

    // Where the player moved them: one arrangement for the grid and one for free placement, each kept while the other is on.
    private var cells: [String: PinLayout.Cell] { didSet { defaults.set(try? JSONEncoder().encode(cells), forKey: "desktop.pins.cells") } }
    private var spots: [String: PinLayout.Spot] { didSet { defaults.set(try? JSONEncoder().encode(spots), forKey: "desktop.pins.spots") } }

    func cells(work: CGRect, compact: Bool) -> [String: PinLayout.Cell] {
        PinLayout.cells(all.map(\.id), saved: cells, work: work, compact: compact)
    }
    // Each pin's center, in the order of `all`.
    func points(work: CGRect, compact: Bool, free: Bool) -> [CGPoint] {
        let cells = cells(work: work, compact: compact)
        guard free else { return all.map { PinLayout.center(cells[$0.id]!, work: work, compact: compact) } }
        let spots = PinLayout.free(all.map(\.id), saved: spots, grid: cells, work: work, compact: compact)
        return all.map { spots[$0.id]! }
    }

    // A pin let go at `p`. On the grid it takes that cell if nothing has it. The others stay where they are: those
    // nobody moved so far keep the place they have now. false: it stays too.
    @discardableResult func move(_ id: String, to p: CGPoint, work: CGRect, compact: Bool, free: Bool) -> Bool {
        guard all.contains(where: { $0.id == id }) else { return false }
        if free {
            let now = points(work: work, compact: compact, free: true)
            var kept = spots
            for (pin, point) in zip(all, now) where kept[pin.id] == nil { kept[pin.id] = PinLayout.spot(point, work: work) }
            kept[id] = PinLayout.spot(PinLayout.inside(p, work: work, compact: compact), work: work)
            spots = kept
        } else {
            let now = cells(work: work, compact: compact), cell = PinLayout.at(p, work: work, compact: compact)
            guard !now.contains(where: { $0.key != id && $0.value == cell }) else { return false }
            var kept = cells.merging(now) { mine, _ in mine }
            kept[id] = cell
            cells = kept
        }
        return true
    }

    // The pin for an item in Files (a game's app or folder both answer for the game's pin).
    func pin(at url: URL, _ kind: DeskPin.Kind, roots: FileRoots) -> DeskPin? {
        guard !all.isEmpty, let (root, path) = DeskPin.relative(url, roots) else { return nil }
        return all.first {
            guard $0.root == root, ($0.kind == .folder) == (kind == .folder) else { return false }
            if $0.kind == .steam, url.lastPathComponent == "appmanifest_\($0.app ?? 0).acf" { return true }
            return $0.path == path || $0.kind == .steam && path.hasPrefix($0.path + "/")
        }
    }
}

// Where the pins go. On the grid each has a cell, counted from the work area's top right as on a Mac; free, a spot as a
// share of the work area, so it holds its place on a turned or smaller screen. A pin nobody moved takes the first free
// cell, down the columns.
enum PinLayout {
    struct Cell: Codable, Hashable { var col: Int, row: Int }   // col 0 is the rightmost
    struct Spot: Codable, Equatable { var x: Double, y: Double }   // the center, 0...1

    static func cell(compact: Bool) -> CGSize { compact ? CGSize(width: 82, height: 84) : CGSize(width: 104, height: 112) }
    static func grid(_ work: CGRect, compact: Bool) -> (cols: Int, rows: Int) {
        let c = cell(compact: compact)
        return (max(1, Int(work.width / c.width)), max(1, Int(work.height / c.height)))
    }
    // Every cell, in the order new pins take them.
    static func all(_ work: CGRect, compact: Bool) -> [Cell] {
        let g = grid(work, compact: compact)
        return (0..<g.cols).flatMap { col in (0..<g.rows).map { Cell(col: col, row: $0) } }
    }
    static func center(_ cell: Cell, work: CGRect, compact: Bool) -> CGPoint {
        let c = self.cell(compact: compact)
        return CGPoint(x: work.maxX - (CGFloat(cell.col) + 0.5) * c.width, y: work.minY + (CGFloat(cell.row) + 0.5) * c.height)
    }
    static func at(_ p: CGPoint, work: CGRect, compact: Bool) -> Cell {   // the cell under p, or the nearest
        let c = cell(compact: compact), g = grid(work, compact: compact)
        return Cell(col: min(max(Int((work.maxX - p.x) / c.width), 0), g.cols - 1), row: min(max(Int((p.y - work.minY) / c.height), 0), g.rows - 1))
    }

    // Each pin's cell: the saved ones first (one that this screen has no room for, or that is taken, goes to the nearest
    // free cell; what is saved stays as it is), then the rest in order.
    static func cells(_ ids: [String], saved: [String: Cell], work: CGRect, compact: Bool) -> [String: Cell] {
        let g = grid(work, compact: compact)
        var free = all(work, compact: compact), out: [String: Cell] = [:]
        func take(_ id: String, _ i: Int?) { out[id] = i.map { free.remove(at: $0) } ?? Cell(col: g.cols - 1, row: g.rows - 1) }   // no room left: on the last
        let moved = ids.filter { saved[$0] != nil }
        for id in moved { if let i = free.firstIndex(of: saved[id]!) { take(id, i) } }
        for id in moved where out[id] == nil {
            let want = saved[id]!
            func far(_ c: Cell) -> Int { abs(c.col - want.col) + abs(c.row - want.row) }
            take(id, free.indices.min { far(free[$0]) < far(free[$1]) })
        }
        for id in ids where out[id] == nil { take(id, free.isEmpty ? nil : 0) }
        return out
    }

    // A center that keeps the whole icon in the work area.
    static func inside(_ p: CGPoint, work: CGRect, compact: Bool) -> CGPoint {
        let c = cell(compact: compact)
        return CGPoint(x: min(max(p.x, work.minX + c.width / 2), max(work.maxX - c.width / 2, work.minX + c.width / 2)),
                       y: min(max(p.y, work.minY + c.height / 2), max(work.maxY - c.height / 2, work.minY + c.height / 2)))
    }
    static func spot(_ p: CGPoint, work: CGRect) -> Spot {
        Spot(x: (p.x - work.minX) / max(work.width, 1), y: (p.y - work.minY) / max(work.height, 1))
    }
    // Free: the saved spots; a pin without one stays where the grid has it, or takes the first cell nothing covers.
    static func free(_ ids: [String], saved: [String: Spot], grid cells: [String: Cell], work: CGRect, compact: Bool) -> [String: CGPoint] {
        var out: [String: CGPoint] = [:]
        for id in ids {
            if let s = saved[id] { out[id] = inside(CGPoint(x: work.minX + s.x * work.width, y: work.minY + s.y * work.height), work: work, compact: compact) }
        }
        let c = cell(compact: compact), every = all(work, compact: compact)
        for id in ids where out[id] == nil {
            func clear(_ cell: Cell) -> Bool {
                let p = center(cell, work: work, compact: compact)
                return !out.values.contains { abs($0.x - p.x) < c.width * 0.75 && abs($0.y - p.y) < c.height * 0.75 }
            }
            let own = cells[id] ?? Cell(col: 0, row: 0)
            out[id] = center(clear(own) ? own : every.first(where: clear) ?? own, work: work, compact: compact)
        }
        return out
    }

    // The controller's highlight: the nearest pin that way, straight ahead before sideways; nil: none.
    static func next(_ i: Int, _ points: [CGPoint], dx: Int, dy: Int) -> Int? {
        guard points.indices.contains(i) else { return nil }
        func cost(_ j: Int) -> CGFloat? {
            let x = points[j].x - points[i].x, y = points[j].y - points[i].y
            if j != i && abs(x) <= 8 && abs(y) <= 8 { return (j > i) == (dx + dy > 0) ? 0 : nil }   // one on the other: in their order
            let ahead = x * CGFloat(dx) + y * CGFloat(dy), aside = dx != 0 ? abs(y) : abs(x)
            return j != i && ahead > 8 ? ahead + 2 * aside : nil
        }
        return points.indices.compactMap { j in cost(j).map { (j, $0) } }.min { $0.1 < $1.1 }?.0
    }
}
