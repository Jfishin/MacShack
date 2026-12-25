import Foundation
import CoreGraphics
import Observation

// The desktop's logic, free of SwiftUI and the rest of MacShack: which windows are open and where, the work area between
// the menu bar and the dock, the Desktop & Dock preferences, what a dock icon does, and Settings' panes.
// host/probe/test_desktop_model.swift checks it on the Mac.

// The dock's icons, in dock order (Classic last, after a divider).
enum DeskApp: String, CaseIterable, Identifiable {
    case steam, heroic, games, files, settings, classic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .steam: "Steam"
        case .heroic: "Heroic"
        case .games: "Local Games"
        case .files: "Files"
        case .settings: "Settings"
        case .classic: "Classic"
        }
    }
    var windowed: Bool { self == .games || self == .files || self == .settings }   // Steam and Heroic take the whole screen
    var manyWindows: Bool { self == .files }   // File > New Window; the others are one window each
}

enum DockEdge: String, CaseIterable { case left, bottom, right }
enum IslandSide { case left, right }   // where an iPhone's Dynamic Island is in landscape

// The desktop's stock pictures: MacShack's own gradients, each with the shack and its name.
enum DeskPicture: String, CaseIterable, Identifiable {
    case midnight, ocean, sunset, forest, graphite, rose
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    // A base gradient (top-left to bottom-right) and three soft glows: top left, bottom right, top right.
    var base: (UInt32, UInt32) {
        switch self {
        case .midnight: (0x0c1626, 0x1a1238)
        case .ocean: (0x06202e, 0x0b3a4a)
        case .sunset: (0x2a0f2e, 0x4a1a1a)
        case .forest: (0x0b1f17, 0x15301c)
        case .graphite: (0x1a1b1f, 0x2c2e33)
        case .rose: (0x2a1020, 0x3a1838)
        }
    }
    var glows: (UInt32, UInt32, UInt32) {
        switch self {
        case .midnight: (0x66c0f4, 0x5b48c9, 0x2ec4a6)
        case .ocean: (0x2ec4d6, 0x1f6fd1, 0x7be0c8)
        case .sunset: (0xff8a3d, 0xd63a6a, 0xffc65c)
        case .forest: (0x5fd38a, 0x1f8f6a, 0xc6e07a)
        case .graphite: (0x9aa3b0, 0x5c6370, 0xd0d4da)
        case .rose: (0xff7eb6, 0x9b4de0, 0xffb38a)
        }
    }
}
enum ShellMode: String { case desktop, classic }
enum StartChoice: String, CaseIterable { case desktop, classic, last }

struct DeskWindow: Identifiable, Equatable {
    let id: Int   // its own: Files can have several windows
    let app: DeskApp
    var frame: CGRect
    var minimized = false
    var zoomed = false   // full screen while it is in front
}

// The open windows, back to front, inside the work area. Compact (iPhone) windows fill it. A zoomed window has the whole
// screen while it is in front, and fills the work area behind another.
// A window is addressed by its id; the DeskApp forms act on that app's frontmost window (Local Games and Settings have
// only one).
struct WindowStack: Equatable {
    static let minSize = CGSize(width: 420, height: 300)
    var windows: [DeskWindow] = []
    private(set) var work: CGRect = .zero
    private(set) var screen: CGRect = .zero
    var remembered: [DeskApp: CGRect] = [:]   // where you last put each app's window: the next one opens there
    var compact = false
    private var lastID = 0

    var frontWindow: DeskWindow? { windows.last { !$0.minimized } }
    var front: DeskApp? { frontWindow?.app }
    // Room for a window at its smallest: not while the screen is still laid out small as MacShack starts.
    var roomy: Bool { work.width >= Self.minSize.width && work.height >= Self.minSize.height }

    var full: Bool { frontWindow?.zoomed ?? false }   // the front window has the whole screen

    mutating func setWork(_ r: CGRect, screen s: CGRect? = nil) {
        work = r
        screen = s ?? r
        for i in windows.indices { windows[i].frame = clamp(windows[i].frame) }
    }

    // The dock: that app's frontmost window comes back (restored, in front), or one opens.
    mutating func open(_ app: DeskApp) {
        guard app.windowed else { return }
        if let i = windows.lastIndex(where: { $0.app == app }) {
            var w = windows.remove(at: i)
            w.minimized = false
            windows.append(w)
            return
        }
        openWindow(app)
    }

    // File > New Window: another window for an app that has several; for the others, as open. Returns its id.
    @discardableResult
    mutating func openNew(_ app: DeskApp) -> Int {
        guard app.manyWindows else { open(app); return windows.last { $0.app == app }?.id ?? 0 }
        return openWindow(app)
    }

    @discardableResult
    private mutating func openWindow(_ app: DeskApp) -> Int {
        if let saved = remembered[app] {   // beside the app's other open windows, not on top of them
            let step = 28 * CGFloat(windows.count { $0.app == app })
            return add(app, saved.offsetBy(dx: step, dy: step))
        }
        let want = app == .settings ? CGSize(width: 760, height: 540) : CGSize(width: 700, height: 480)
        let size = CGSize(width: min(want.width, work.width - 40), height: min(want.height, work.height - 30))
        let step = 28 * CGFloat(windows.count)
        let origin = CGPoint(x: work.midX - size.width / 2 + step, y: work.midY - size.height / 2 + step)
        return add(app, CGRect(origin: origin, size: size))
    }

    private mutating func add(_ app: DeskApp, _ frame: CGRect) -> Int {
        lastID += 1
        windows.append(DeskWindow(id: lastID, app: app, frame: clamp(frame)))
        return lastID
    }

    // You have moved or resized it: its app's next window opens like this.
    mutating func remember(id: Int) { if let i = index(id) { remembered[windows[i].app] = windows[i].frame } }

    private func index(_ id: Int) -> Int? { windows.firstIndex { $0.id == id } }
    private func frontmost(_ app: DeskApp) -> Int? { windows.last { $0.app == app }?.id }

    mutating func raise(id: Int) {
        guard let i = index(id), i != windows.count - 1 else { return }
        windows.append(windows.remove(at: i))
    }
    mutating func close(id: Int) { windows.removeAll { $0.id == id } }
    mutating func minimize(id: Int) { if let i = index(id) { windows[i].minimized = true } }
    mutating func toggleZoom(id: Int) { if let i = index(id) { windows[i].zoomed.toggle() } }

    mutating func raise(_ app: DeskApp) { if let id = frontmost(app) { raise(id: id) } }
    mutating func close(_ app: DeskApp) { if let id = frontmost(app) { close(id: id) } }
    mutating func minimize(_ app: DeskApp) { if let id = frontmost(app) { minimize(id: id) } }
    mutating func toggleZoom(_ app: DeskApp) { if let id = frontmost(app) { toggleZoom(id: id) } }

    // Window > Bigger (steps 1) or Smaller (-1): 80 × 60 pt a step about the center, from the minimum size to the work
    // area, wholly inside it. A zoomed window leaves zoom from its own frame.
    static let sizeStep = CGSize(width: 80, height: 60)
    mutating func resize(_ app: DeskApp, steps: Int) { if let id = frontmost(app) { resize(id: id, steps: steps) } }
    mutating func resize(id: Int, steps: Int) {
        guard let i = index(id) else { return }
        let f = windows[i].frame
        let w = min(max(f.width + CGFloat(steps) * Self.sizeStep.width, Self.minSize.width), work.width)
        let h = min(max(f.height + CGFloat(steps) * Self.sizeStep.height, Self.minSize.height), work.height)
        var r = CGRect(x: f.midX - w / 2, y: f.midY - h / 2, width: w, height: h)
        r.origin.x = min(max(r.minX, work.minX), work.maxX - w)
        r.origin.y = min(max(r.minY, work.minY), work.maxY - h)
        windows[i].frame = r
        windows[i].zoomed = false
        remember(id: id)
    }

    mutating func move(_ app: DeskApp, to r: CGRect) { if let id = frontmost(app) { move(id: id, to: r) } }
    mutating func move(id: Int, to r: CGRect) { if let i = index(id) { windows[i].frame = clamp(r) } }

    mutating func cycle() {
        guard let back = windows.first(where: { !$0.minimized })?.id, back != frontWindow?.id else { return }
        raise(id: back)
    }

    func frame(of w: DeskWindow) -> CGRect {
        if w.zoomed { return frontWindow?.id == w.id ? screen : work }
        return compact ? work : w.frame
    }

    // At least the minimum size, never bigger than the work area; the title bar stays below the menu bar and reachable.
    func clamp(_ r: CGRect) -> CGRect {
        var r = r
        r.size.width = min(max(r.width, Self.minSize.width), work.width)
        r.size.height = min(max(r.height, Self.minSize.height), work.height)
        r.origin.y = max(work.minY, min(r.origin.y, work.maxY - 60))
        r.origin.x = max(work.minX - r.width + 120, min(r.origin.x, work.maxX - 120))
        if work.height - (r.origin.y - work.minY) < r.height { r.origin.y = max(work.minY, work.maxY - r.height) }   // fits below
        return r
    }
}

enum DeskLayout {
    static func isCompact(_ size: CGSize) -> Bool { size.height < 600 }

    // An iPhone in landscape reports the island's inset on both sides; the side away from the island is free.
    static func islandInsets(leading: CGFloat, trailing: CGFloat, island: IslandSide?) -> (CGFloat, CGFloat) {
        switch island {
        case .left: (leading, 0)
        case .right: (0, trailing)
        case nil: (leading, trailing)
        }
    }
    static func menuHeight(compact: Bool, scale: Double) -> CGFloat { (compact ? 26 : 32) * scale }
    static func dockThickness(iconSize: Double) -> CGFloat { iconSize * 1.32 + 8 }   // icon, glass padding, gap

    // The space windows get: below the menu bar, beside the dock, inside the safe area on the sides (the island).
    static func workArea(size: CGSize, leading: CGFloat, trailing: CGFloat, bottom: CGFloat,
                         menuHeight: CGFloat, dockThickness: CGFloat, edge: DockEdge) -> CGRect {
        let top = menuHeight + 6
        switch edge {
        case .bottom:
            return CGRect(x: leading + 6, y: top, width: size.width - leading - trailing - 12,
                          height: size.height - top - dockThickness - max(bottom - 10, 6))
        case .left:
            let x = max(leading - 4, 6) + dockThickness
            return CGRect(x: x, y: top, width: size.width - x - trailing - 6, height: size.height - top - 6)
        case .right:
            return CGRect(x: leading + 6, y: top, width: size.width - leading - 6 - dockThickness - max(trailing - 4, 6),
                          height: size.height - top - 6)
        }
    }

    // The controller's dock highlight: left/right along a bottom dock, up/down along a side one; the first press lands
    // on the first icon.
    static func dockStep(_ index: Int?, dx: Int, dy: Int, edge: DockEdge, count: Int) -> Int {
        guard let index else { return 0 }
        return max(0, min(count - 1, index + (edge == .bottom ? dx : dy)))
    }
}

// Desktop & Dock's settings, kept in UserDefaults like Appearance's.
@Observable @MainActor
final class ShellSettings {
    @ObservationIgnored private let defaults: UserDefaults

    // phone: an iPhone starts with its dock on the right, away from the island when it can be.
    init(defaults: UserDefaults = .standard, phone: Bool = false) {
        self.defaults = defaults
        picture = DeskPicture(rawValue: defaults.string(forKey: "desktop.picture") ?? "") ?? .midnight
        ownPicture = defaults.string(forKey: "desktop.ownPicture")
        startIn = StartChoice(rawValue: defaults.string(forKey: "shell.startIn") ?? "") ?? .last
        let size = defaults.double(forKey: "dock.size")
        dockSize = size == 0 ? 0 : min(max(size, Self.dockSizes.lowerBound), Self.dockSizes.upperBound)
        dockEdge = DockEdge(rawValue: defaults.string(forKey: "dock.edge") ?? "") ?? (phone ? .right : .bottom)
        dockClear = defaults.object(forKey: "dock.clear") as? Bool ?? true
        dockHides = defaults.bool(forKey: "dock.hides")
        menuScale = min(max(defaults.object(forKey: "menuBar.scale") as? Double ?? 1, Self.menuScales.lowerBound), Self.menuScales.upperBound)
        menuBackground = defaults.bool(forKey: "menuBar.background")
        pinsFree = defaults.bool(forKey: "desktop.pins.free")
        mode = .desktop
        mode = startMode
    }

    static let dockSizes: ClosedRange<Double> = 36...84, menuScales: ClosedRange<Double> = 0.8...1.5   // the sliders' ranges

    var mode: ShellMode { didSet { defaults.set(mode.rawValue, forKey: "shell.mode") } }   // also the last one used
    var startIn: StartChoice { didSet { defaults.set(startIn.rawValue, forKey: "shell.startIn") } }
    var dockSize: Double { didSet { defaults.set(dockSize, forKey: "dock.size") } }   // 0: the device's default
    var dockEdge: DockEdge { didSet { defaults.set(dockEdge.rawValue, forKey: "dock.edge") } }
    var dockClear: Bool { didSet { defaults.set(dockClear, forKey: "dock.clear") } }   // Liquid Glass clear, else frosted
    var dockHides: Bool { didSet { defaults.set(dockHides, forKey: "dock.hides") } }   // away while a window is open
    var menuScale: Double {
        didSet {
            let inRange = min(max(menuScale, Self.menuScales.lowerBound), Self.menuScales.upperBound)
            if menuScale != inRange { menuScale = inRange }
            defaults.set(menuScale, forKey: "menuBar.scale")
        }
    }
    var menuBackground: Bool { didSet { defaults.set(menuBackground, forKey: "menuBar.background") } }
    var pinsFree: Bool { didSet { defaults.set(pinsFree, forKey: "desktop.pins.free") } }   // pins anywhere, else on the grid
    var picture: DeskPicture { didSet { defaults.set(picture.rawValue, forKey: "desktop.picture") } }
    var ownPicture: String? { didSet { defaults.set(ownPicture, forKey: "desktop.ownPicture") } }   // one of DesktopPicture's, over `picture`
    var iconStamp = 0   // bumped when a dock icon of yours changes, so the dock reads them again (not saved)
    var pictureStamp = 0   // bumped when your pictures change, so the pane lists them again (not saved)

    var startMode: ShellMode {
        switch startIn {
        case .desktop: .desktop
        case .classic: .classic
        case .last: ShellMode(rawValue: defaults.string(forKey: "shell.mode") ?? "") ?? .desktop
        }
    }
    func iconSize(compact: Bool) -> Double { dockSize > 0 ? dockSize : (compact ? 36 : 60) }
    func menuFont(compact: Bool) -> Double { (compact ? 13 : 15) * menuScale }
}

// What a dock icon does. Steam and Heroic each run once per process and never both (HeroicKit's messages).
enum Restart: Equatable { case steamEnded, steamSilent, steamOpen, heroicOpen, heroicOnce }
enum DockAction: Equatable { case bigPicture, steamSetup, heroic, heroicSetup, window(DeskApp), classic, restart(Restart) }
struct LaunchState {
    var steamLaunched: Bool, steamEnded: Bool, steamCurrent: Bool, heroicInstalled: Bool, heroicEverStarted: Bool
    var steamSilent = false   // Steam runs without its UI, for pinned games
}

func dockAction(_ app: DeskApp, _ s: LaunchState) -> DockAction {
    switch app {
    case .steam:
        if s.heroicEverStarted { return .restart(.heroicOpen) }
        if s.steamLaunched && s.steamEnded { return .restart(.steamEnded) }
        if s.steamLaunched && s.steamSilent { return .restart(.steamSilent) }   // its UI needs a fresh process
        return s.steamCurrent ? .bigPicture : .steamSetup
    case .heroic:
        if !s.heroicInstalled { return .heroicSetup }
        if s.steamLaunched { return .restart(.steamOpen) }
        return s.heroicEverStarted ? .restart(.heroicOnce) : .heroic
    case .games, .files, .settings: return .window(app)
    case .classic: return .classic
    }
}

// What a pinned Steam game does: it starts with silent Steam (once one runs, that same one), or says why not.
enum PinAction: Equatable { case play, steamSetup, restart(Restart) }
func pinAction(_ s: LaunchState) -> PinAction {
    if s.heroicEverStarted { return .restart(.heroicOpen) }
    if s.steamLaunched && s.steamEnded { return .restart(.steamEnded) }
    return s.steamLaunched || s.steamCurrent ? .play : .steamSetup
}

// What a tap on a pinned game says while MacShack is busy (Steam is not in the list: its screen has no pins).
enum Busy { case adding, preparing, signing, starting(String) }
func pinWait(_ title: String, _ busy: Busy) -> String {
    let later = " Start “\(title)” when it is done."
    return switch busy {
    case .adding: "A game is being added." + later
    case .preparing: "A game is being prepared." + later
    case .signing: "Signing is being tested." + later
    case .starting(title): "“\(title)” is being started."   // tapped again: a Mac game's first start can take minutes
    case .starting(let other): "“\(other)” is being started." + later
    }
}

// The desktop Settings window's panes, in sidebar groups.
enum SettingsPane: String, CaseIterable, Identifiable {
    case steam, games, windows, desktop, jit, logs, selftest, device
    var id: String { rawValue }
    var title: String {
        switch self {
        case .steam: "Steam"
        case .games: "Games"
        case .windows: "Windows Games"
        case .desktop: "Desktop & Dock"
        case .jit: "JIT & Signing"
        case .logs: "Logs"
        case .selftest: "Self-test"
        case .device: "This Device"
        }
    }
    var symbol: String {
        switch self {
        case .steam: "play.fill"
        case .games: "gamecontroller.fill"
        case .windows: "square.grid.2x2.fill"
        case .desktop: "menubar.dock.rectangle"
        case .jit: "bolt.fill"
        case .logs: "doc.text.fill"
        case .selftest: "checkmark.seal.fill"
        case .device: "ipad.landscape"
        }
    }
    var color: UInt32 {
        switch self {
        case .steam: 0x2a6fb0
        case .games: 0x30b05a
        case .windows: 0x1f9bd1
        case .desktop: 0x5e5ce6
        case .jit: 0xff9f0a
        case .logs: 0x8e8e93
        case .selftest: 0x30b0a0
        case .device: 0x636366
        }
    }
    static let groups: [[SettingsPane]] = [[.steam, .games, .windows], [.desktop], [.jit, .logs, .selftest], [.device]]
}

// The one line under MacShack in the Settings sidebar.
func cardStatus(identity: Bool, pairing: Bool) -> String {
    guard identity else { return "Signing identity needed" }
    return pairing ? "Signing and JIT ready" : "Signing ready · JIT through StikDebug"
}
