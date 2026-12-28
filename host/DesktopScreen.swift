import SwiftUI
import UIKit

// MacShack's desktop: a picture, a menu bar with no bar, a Liquid Glass dock and MacShack's own screens in windows
// (DesktopWindow.swift). It needs no Steam, so
// host/probe/test_desktop.swift shows it in the simulator; LauncherView.swift wires it to MacShack.

// What the desktop remembers while MacShack runs: its windows, the Settings pane, the ◆ menu, the dock's controller
// highlight. LauncherView keeps it, so the windows are still there when Steam or Heroic hands the screen back.
@Observable @MainActor
final class DesktopState {
    var stack = WindowStack() {
        didSet {
            if stack.remembered != oldValue.remembered { saveFrames() }
            // A closed Files window's state goes with it.
            guard !files.isEmpty else { return }
            let open = Set(stack.windows.map(\.id))
            if files.keys.contains(where: { !open.contains($0) }) { files = files.filter { open.contains($0.key) } }
        }
    }
    var files: [Int: FilesWindowState] = [:]   // each Files window's folder, history and choices (FilesWindow.swift)
    var fileRoots = FileRoots(container: URL(fileURLWithPath: NSHomeDirectory()), group: nil)   // LauncherView adds the App Group
    let pins = DesktopPins()
    // The external drives, as LauncherView has them from AppModel: which record in LocalGames a program there has (by library/path),
    // those whose drive is not plugged in, and making one.
    @ObservationIgnored var driveGames: [String: String] = [:]
    var away = Set<String>()
    @ObservationIgnored var addFromDrive: (_ library: String, _ path: String, _ done: @escaping (URL) -> Void) -> Void = { _, _, _ in }
    func isAway(_ pin: DeskPin) -> Bool { pin.kind == .local ? away.contains(pin.path) : pin.drive(fileRoots)?.drive.away == true }
    var scans = 0   // changes when Local Games was read again: a pin's game may have another picture now
    var problem: String?   // something Files could not do: shown as the notice card
    var pane: SettingsPane = .steam
    var menuOpen = false
    var dockFocus: Int?
    var pinWork = CGRect.zero   // the pins' space: always clear of the dock, hidden or not
    var dockPeek = false   // a hidden dock, back over the open windows
    var moving: String?   // Move Pin: the pin (its id) being placed; the windows step aside meanwhile
    var pinFocus: Int?   // the controller's highlight is on this pin, not the dock
    @ObservationIgnored private var pending: [DeskApp] = []   // asked for before the screen had room

    private static let framesKey = "desktop.windows"   // app: x, y, width, height
    init() {
        for (name, r) in UserDefaults.standard.dictionary(forKey: Self.framesKey) as? [String: [Double]] ?? [:] {
            if let app = DeskApp(rawValue: name), r.count == 4 { stack.remembered[app] = CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) }
        }
    }
    private func saveFrames() {
        let all = stack.remembered.map { ($0.key.rawValue, [$0.value.minX, $0.value.minY, $0.value.width, $0.value.height].map(Double.init)) }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: all), forKey: Self.framesKey)
    }

    func open(_ app: DeskApp) {
        menuOpen = false
        moving = nil   // the windows are back to show it
        if stack.roomy { stack.open(app) } else { pending.append(app) }
    }

    // File > New Window (⌘N): another Files window (waits like open while MacShack starts), at `folder` if given.
    func newWindow(_ app: DeskApp, at folder: URL? = nil) {
        menuOpen = false
        moving = nil
        guard stack.roomy else { pending.append(app); return }
        let id = stack.openNew(app)
        if let folder { files[id] = FilesWindowState(history: FileHistory(current: folder)) }
    }

    // Files' menu: pins an item (Steam's manifests are read off the main thread) or takes its pin off again.
    func togglePin(_ url: URL, _ file: FileKind) {
        guard let kind = DeskPin.kind(of: url, file, roots: fileRoots) else { return }
        if let pin = pin(at: url, kind) { pins.remove(pin); return }
        if kind == .local, let (drive, at) = fileRoots.onDrive(url) { addFromDrive(drive.library, at) { self.addPin($0, file == .app ? .app : .folder) }; return }   // its record there
        addPin(url, file)
    }
    private func addPin(_ url: URL, _ file: FileKind) {
        let roots = fileRoots
        Task {
            do { pins.add(try await Task.detached(priority: .userInitiated) { try DeskPin.make(url, file, roots: roots) }.value) }
            catch { problem = error.localizedDescription }
        }
    }

    func pin(at url: URL, _ kind: DeskPin.Kind) -> DeskPin? {
        guard kind == .local, let (drive, at) = fileRoots.onDrive(url) else { return pins.pin(at: url, kind, roots: fileRoots) }
        return driveGames[drive.library + "/" + at].flatMap { game in pins.all.first { $0.kind == .local && $0.path == game } }
    }

    // A Files window's state, made on first use (it starts at FileRoots.start).
    func filesBinding(_ id: Int) -> Binding<FilesWindowState> {
        Binding { [self] in files[id] ?? FilesWindowState(history: FileHistory(current: fileRoots.start)) }
            set: { [self] in files[id] = $0 }
    }

    func setWork(_ work: CGRect, pins: CGRect, screen: CGSize, compact: Bool) {
        pinWork = pins
        stack.compact = compact
        stack.setWork(work, screen: CGRect(origin: .zero, size: screen))
        guard stack.roomy else { return }   // windows asked for while MacShack starts wait for the full screen
        let waiting = pending
        pending = []
        for app in waiting { stack.open(app) }
    }
}

// The menu bar's right side. battery nil: unknown (the simulator), not shown.
struct MenuStatus: Equatable {
    var controller: Bool
    var battery: Float?
}

struct DesktopScreen<Content: View>: View {
    @Environment(ShellSettings.self) private var shell
    let state: DesktopState
    let status: MenuStatus
    let launch: (DeskApp) -> Void   // Steam, Heroic, Classic: LauncherView decides
    let play: (DeskPin) -> Void   // a pinned game: LauncherView decides
    let content: (DeskApp) -> Content
    @Binding var notice: String?   // an error: a card under the menu bar until its × (the desktop's windows stay usable)
    @State private var island: IslandSide? = DesktopScreen.islandSide()

    init(state: DesktopState, status: MenuStatus, notice: Binding<String?> = .constant(nil), launch: @escaping (DeskApp) -> Void,
         play: @escaping (DeskPin) -> Void = { _ in }, @ViewBuilder content: @escaping (DeskApp) -> Content) {
        _notice = notice
        self.state = state
        self.status = status
        self.launch = launch
        self.play = play
        self.content = content
    }

    var body: some View {
        GeometryReader { outer in
            let safe = outer.safeAreaInsets
            // The dock and the windows keep clear of the island only on its own side; the menu bar keeps both (corners).
            let (lead, trail) = DeskLayout.islandInsets(leading: safe.leading, trailing: safe.trailing, island: island)
            GeometryReader { g in
                let size = g.size
                let compact = DeskLayout.isCompact(size)
                let icon = shell.iconSize(compact: compact)
                let menuHeight = DeskLayout.menuHeight(compact: compact, scale: shell.menuScale)
                let bottom = max(safe.bottom - 10, 6)
                let work = DeskLayout.workArea(size: size, leading: lead, trailing: trail, bottom: safe.bottom,
                                               menuHeight: menuHeight, dockThickness: DeskLayout.dockThickness(iconSize: icon),
                                               edge: shell.dockEdge)
                // A dock that hides gives the windows its space, even while it shows: they never change size with it.
                let room = !shell.dockHides ? work
                    : DeskLayout.workArea(size: size, leading: lead, trailing: trail, bottom: safe.bottom, menuHeight: menuHeight,
                                          dockThickness: 0, edge: shell.dockEdge)
                let full = state.stack.full && state.moving == nil
                let away = (shell.dockHides || full) && state.stack.front != nil && state.moving == nil
                ZStack(alignment: .topLeading) {
                    shortcuts
                    DeskBackground(picture: shell.picture, own: shell.ownPicture)
                    DesktopIcons(state: state, work: work, compact: compact, open: open)
                    windows(insets: compact ? EdgeInsets(top: 0, leading: max(lead, 16), bottom: 6, trailing: max(trail, 16)) : EdgeInsets())
                        .opacity(state.moving == nil ? 1 : 0).allowsHitTesting(state.moving == nil)
                    if !full {
                        MenuBar(state: state, status: status, height: menuHeight, font: shell.menuFont(compact: compact),
                                inset: max(safe.leading, safe.trailing, 10), sizes: !compact)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if away && state.dockPeek { Color.clear.contentShape(.rect).onTapGesture { peek(false) } }
                    if !away || state.dockPeek {
                        DockView(state: state, size: icon, tap: tap)
                            .padding(dockPadding(leading: lead, trailing: trail, bottom: bottom))
                            .frame(width: size.width, height: size.height, alignment: dockAlignment)
                            .transition(.move(edge: dockSide).combined(with: .opacity))
                    } else {
                        DockHandle(edge: shell.dockEdge, onWindow: full) { peek(true) }
                            .padding(handlePadding(leading: lead, trailing: trail, bottom: bottom))
                            .frame(width: size.width, height: size.height, alignment: dockAlignment)
                            .transition(.opacity)
                    }
                    if let text = notice {
                        DeskNotice(text: text) { withAnimation(.snappy(duration: 0.2)) { notice = nil } }
                            .padding(.top, menuHeight + 6).padding(.trailing, max(trail, 10) + 4)
                            .frame(width: size.width, alignment: .trailing)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    if state.menuOpen {   // above the dock, which a left dock would otherwise put over it
                        Color.clear.contentShape(.rect).onTapGesture { state.menuOpen = false }
                        ShackMenu(state: state, launch: launch)
                            .padding(.top, menuHeight + 4).padding(.leading, max(safe.leading, 10) + 4)
                    }
                }
                .coordinateSpace(.named("desk"))
                .onAppear { state.setWork(room, pins: work, screen: size, compact: compact) }
                .onChange(of: [room, work]) { _, w in state.setWork(w[0], pins: w[1], screen: size, compact: DeskLayout.isCompact(size)) }
                .onChange(of: state.pins.all.count) { state.pinFocus = nil }   // its number may be another pin's now, or none
                .onChange(of: state.stack.frontWindow?.id) { state.dockPeek = false }
                .animation(.snappy(duration: 0.22), value: away)
                .animation(.snappy(duration: 0.22), value: full)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)   // the keyboard covers the desktop; it doesn't move the dock or shrink the windows
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            DispatchQueue.main.async { island = Self.islandSide() }   // after the interface has turned
        }
        .animation(.snappy(duration: 0.25), value: shell.dockEdge)
        .animation(.snappy(duration: 0.25), value: notice)
        .onChange(of: state.problem) { _, text in if let text { notice = text; state.problem = nil } }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .padHandler(press)
    }

    // A dock icon or the ◆ menu: windows open here, everything else is LauncherView's.
    private func tap(_ app: DeskApp) {
        if state.dockPeek { peek(false) }
        state.menuOpen = false   // Steam, Heroic and Classic take the screen: the ◆ menu doesn't stay behind
        if app.windowed { withAnimation(.snappy(duration: 0.22)) { state.open(app) } } else { launch(app) }
    }

    // A pin: a folder opens a Files window there, a game is LauncherView's.
    private func open(_ pin: DeskPin) {
        state.menuOpen = false
        guard let url = pin.url(state.fileRoots), FileManager.default.fileExists(atPath: url.path) else {
            notice = "“\(pin.title)” isn't there any more. \(pin.kind == .local ? "Add" : "Install") it again, or remove it from the desktop."
            return
        }
        guard pin.kind == .folder else { play(pin); return }
        withAnimation(.snappy(duration: 0.22)) { state.newWindow(.files, at: url) }
    }

    // Back to front; minimized windows are not drawn (their content is rebuilt when they come back).
    private func windows(insets: EdgeInsets) -> some View {
        ForEach(state.stack.windows.filter { !$0.minimized }) { w in
            WindowChrome(window: w, state: state, title: title(w), underBar: w.app == .settings, fullInsets: insets) {
                if w.app == .files {
                    FilesWindow(id: w.id, state: state, active: state.stack.frontWindow?.id == w.id, compact: state.stack.compact)
                } else {
                    content(w.app)
                }
            }
        }
    }

    private func title(_ w: DeskWindow) -> String {
        switch w.app {
        case .settings: state.pane.title
        case .files: state.files[w.id]?.title ?? "Files"
        default: w.app.title
        }
    }

    // ⌘, Settings · ⌘W close · ⌘M minimize · ⌃⌘F full screen · ⌘` next window · ⌘+ ⌘− window size (iPad keyboards).
    private var shortcuts: some View {
        Group {
            Button("Settings") { tap(.settings) }.keyboardShortcut(",", modifiers: .command)
            Button("New Files Window") { withAnimation(.snappy(duration: 0.22)) { state.newWindow(.files) } }
                .keyboardShortcut("n", modifiers: .command)
            Button("Close Window") { if let f = state.stack.frontWindow { withAnimation(.snappy(duration: 0.2)) { state.stack.close(id: f.id) } } }
                .keyboardShortcut("w", modifiers: .command)
            Button("Minimize") { if let f = state.stack.frontWindow { withAnimation(.snappy(duration: 0.2)) { state.stack.minimize(id: f.id) } } }
                .keyboardShortcut("m", modifiers: .command)
            Button("Full Screen") { if let f = state.stack.frontWindow { withAnimation(.snappy(duration: 0.22)) { state.stack.toggleZoom(id: f.id) } } }
                .keyboardShortcut("f", modifiers: [.command, .control])
            Button("Next Window") { state.stack.cycle() }.keyboardShortcut("`", modifiers: .command)
            Button("Bigger") { if let f = state.stack.frontWindow { withAnimation(.snappy(duration: 0.2)) { state.stack.resize(id: f.id, steps: 1) } } }
                .keyboardShortcut("+", modifiers: .command)
            Button("Smaller") { if let f = state.stack.frontWindow { withAnimation(.snappy(duration: 0.2)) { state.stack.resize(id: f.id, steps: -1) } } }
                .keyboardShortcut("-", modifiers: .command)
        }
        .disabled(state.moving != nil)   // not for windows nobody sees
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // The oldest handler: a window's own handlers get a press first. Menu switches to Classic; B closes the front
    // window; with no window open the arrows and A work the dock, and the pins from the dock's inner side. X moves a pin.
    private func press(_ p: PadNav.Press) -> Bool {
        if let id = state.moving { placePin(id, p); return true }
        if p == .menu { launch(.classic); return true }
        if let front = state.stack.frontWindow {
            guard p == .b else { return false }
            withAnimation(.snappy(duration: 0.2)) { state.stack.close(id: front.id) }
            return true
        }
        let apps = DeskApp.allCases
        switch p {
        case .left, .right, .up, .down:
            let dx = p == .left ? -1 : p == .right ? 1 : 0, dy = p == .up ? -1 : p == .down ? 1 : 0
            let pins = state.pins.all.count
            let outwards = switch shell.dockEdge { case .bottom: dy > 0; case .left: dx < 0; case .right: dx > 0 }
            if let at = state.pinFocus, at < pins {
                let points = state.pins.points(work: state.pinWork, compact: state.stack.compact, free: shell.pinsFree)
                state.pinFocus = PinLayout.next(at, points, dx: dx, dy: dy) ?? (outwards ? nil : at)   // none that way: the dock, on its side
                return true
            }
            state.pinFocus = nil
            let inwards = switch shell.dockEdge { case .bottom: dy < 0; case .left: dx > 0; case .right: dx < 0 }
            if inwards && pins > 0 { state.pinFocus = 0; return true }
            state.dockFocus = DeskLayout.dockStep(state.dockFocus, dx: dx, dy: dy, edge: shell.dockEdge, count: apps.count)
        case .a:
            if let at = state.pinFocus, at < state.pins.all.count { open(state.pins.all[at]) } else { tap(apps[state.dockFocus ?? 0]) }
        case .x:
            guard let at = state.pinFocus, at < state.pins.all.count else { return false }
            withAnimation(.snappy(duration: 0.2)) { state.moving = state.pins.all[at].id }
        default:
            return false
        }
        return true
    }

    // The controller while a pin moves: the arrows place it (the next empty cell that way, or a step), any button ends it.
    private func placePin(_ id: String, _ p: PadNav.Press) {
        let dx = p == .left ? -1 : p == .right ? 1 : 0, dy = p == .up ? -1 : p == .down ? 1 : 0
        let work = state.pinWork, compact = state.stack.compact, free = shell.pinsFree
        guard dx != 0 || dy != 0, let i = state.pins.all.firstIndex(where: { $0.id == id }) else {
            withAnimation(.snappy(duration: 0.2)) { state.moving = nil }
            return
        }
        let cell = PinLayout.cell(compact: compact), step = free ? CGSize(width: 24, height: 24) : cell
        var to = state.pins.points(work: work, compact: compact, free: free)[i]
        withAnimation(.snappy(duration: 0.15)) {
            repeat {
                to.x += CGFloat(dx) * step.width
                to.y += CGFloat(dy) * step.height
                if state.pins.move(id, to: to, work: work, compact: compact, free: free) { return }
            } while work.contains(to)
        }
    }

    private var dockAlignment: Alignment {
        switch shell.dockEdge { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }

    private var dockSide: Edge {
        switch shell.dockEdge { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }

    private func peek(_ on: Bool) { withAnimation(.snappy(duration: 0.22)) { state.dockPeek = on } }

    // The handle sits in the margin DeskLayout.workArea leaves, next to the windows (clear of the island).
    private func handlePadding(leading: CGFloat, trailing: CGFloat, bottom: CGFloat) -> EdgeInsets {
        func inset(_ margin: CGFloat) -> CGFloat { max(margin - 9, 1) }
        return switch shell.dockEdge {
        case .bottom: EdgeInsets(top: 0, leading: 0, bottom: min(inset(bottom), 6), trailing: 0)
        case .left: EdgeInsets(top: 0, leading: inset(max(leading - 4, 6)), bottom: 0, trailing: 0)
        case .right: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: inset(max(trailing - 4, 6)))
        }
    }

    private func dockPadding(leading: CGFloat, trailing: CGFloat, bottom: CGFloat) -> EdgeInsets {
        switch shell.dockEdge {
        case .bottom: EdgeInsets(top: 0, leading: 0, bottom: bottom, trailing: 0)
        case .left: EdgeInsets(top: 0, leading: max(leading - 4, 6), bottom: 0, trailing: 0)
        case .right: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: max(trailing - 4, 6))
        }
    }

    // An iPhone in landscape: the island is on the left when the screen's top is (landscapeRight), else on the right.
    static func islandSide() -> IslandSide? {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let scene = ShackDeviceScene() else { return nil }
        switch scene.effectiveGeometry.interfaceOrientation {
        case .landscapeRight: return .left
        case .landscapeLeft: return .right
        default: return nil
        }
    }
}

// Your own picture when you chose one (read from disk while the desktop is drawn, let go with it), else the stock one.
struct DeskBackground: View {
    let picture: DeskPicture
    let own: String?   // a DesktopPicture name
    @State private var image: UIImage?
    var body: some View {
        Group {
            if own != nil, let image {
                Color.black.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
            } else {
                Wallpaper(picture: picture)
            }
        }
        .ignoresSafeArea()
        .task(id: own) {
            guard let own else { image = nil; return }
            image = await Task.detached(priority: .userInitiated) {   // decoded here, not while drawing the first frame
                UIImage(contentsOfFile: DesktopPicture.folder.appendingPathComponent(own).path)?.preparingForDisplay()
            }.value
        }
    }
}

// Original art: a deep gradient field (one of DeskPicture's) with soft glows, MacShack's shack (the app icon's white strokes) and its
// name. Drawn once and flattened: nothing here moves. No Apple artwork. The shack comes from the asset catalog's purgeable
// cache, not a static: nothing of the desktop stays in memory while Steam or Heroic has the screen.
struct Wallpaper: View {
    private let logo = UIImage(named: "ShackLogo")
    var picture: DeskPicture = .midnight
    @Environment(\.onMonitor) private var onMonitor

    var body: some View {
        if onMonitor { field } else { field.drawingGroup() }   // flattened, it is cut to the device's size
    }
    private var field: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                let base = picture.base, glow = picture.glows
                LinearGradient(colors: [Color(rgb: base.0), Color(rgb: base.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(rgb: glow.0).opacity(0.38), .clear], center: UnitPoint(x: 0.15, y: 0.1), startRadius: 0, endRadius: w * 0.6)
                RadialGradient(colors: [Color(rgb: glow.1).opacity(0.55), .clear], center: UnitPoint(x: 0.9, y: 0.95), startRadius: 0, endRadius: w * 0.55)
                RadialGradient(colors: [Color(rgb: glow.2).opacity(0.18), .clear], center: UnitPoint(x: 0.75, y: 0.15), startRadius: 0, endRadius: w * 0.35)
                VStack(spacing: h * 0.02) {
                    if let logo {
                        // Keep only the icon's light strokes: its dark tile goes.
                        Color.white.opacity(0.92)
                            .mask { Image(uiImage: logo).resizable().scaledToFit().brightness(-0.3).contrast(3).luminanceToAlpha() }
                            .frame(width: h * 0.34, height: h * 0.34)
                            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    }
                    Text("MacShack").font(.system(size: h * 0.06, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9)).shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                }
                .offset(y: -h * 0.04)
            }
        }
        .ignoresSafeArea()
    }
}
extension EnvironmentValues { @Entry var onMonitor = false }   // the desktop is on a TV or monitor (DesktopOnScreen.swift)

// The top line: the ◆ menu (a shack), the front window's name (on iPad a menu: its size, full screen, minimize,
// close), then controller, battery and clock on the right.
// No bar behind it unless Desktop & Dock asks for one; a soft shadow keeps it readable on any picture.
struct MenuBar: View {
    @Environment(ShellSettings.self) private var shell
    let state: DesktopState
    let status: MenuStatus
    let height: CGFloat
    let font: Double
    let inset: CGFloat
    var sizes = false   // iPad: the front window's name opens its Window menu

    var body: some View {
        HStack(spacing: font * 1.2) {
            Button { state.menuOpen.toggle() } label: {
                ShackGlyph().frame(width: font * 1.25, height: font * 1.25)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(state.menuOpen ? Color.white.opacity(0.2) : .clear, in: .rect(cornerRadius: 5))
            }
            .accessibilityLabel("MacShack menu")
            if sizes, let window = state.stack.frontWindow {
                let front = window.id
                Menu {
                    if window.app == .files {
                        Button("New Files Window", systemImage: "macwindow.badge.plus") {
                            withAnimation(.snappy(duration: 0.22)) { state.newWindow(.files) }
                        }
                        Divider()
                    }
                    Button("Bigger", systemImage: "plus.magnifyingglass") { step(front, 1) }
                    Button("Smaller", systemImage: "minus.magnifyingglass") { step(front, -1) }
                    Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                        withAnimation(.snappy(duration: 0.22)) { state.stack.toggleZoom(id: front) }
                    }
                    Divider()
                    Button("Minimize", systemImage: "minus") { withAnimation(.snappy(duration: 0.22)) { state.stack.minimize(id: front) } }
                    Button("Close Window", systemImage: "xmark") { withAnimation(.snappy(duration: 0.22)) { state.stack.close(id: front) } }
                } label: {
                    Text(window.app.title).fontWeight(.bold)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityHint("Window size and controls")
            } else {
                Text(state.stack.front?.title ?? "MacShack").fontWeight(.bold)
            }
            Spacer()
            if status.controller { Image(systemName: "gamecontroller.fill").accessibilityLabel("Controller connected") }
            if let battery = status.battery {
                HStack(spacing: 4) {
                    Text("\(Int((battery * 100).rounded()))%").monospacedDigit()
                    Image(systemName: Self.batterySymbol(battery))
                }
            }
            TimelineView(.everyMinute) { t in
                Text(t.date.formatted(.dateTime.weekday(.abbreviated).hour().minute())).monospacedDigit()
            }
        }
        .font(.system(size: font, weight: .medium))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, inset + 4)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(shell.menuBackground ? 0 : 0.5), radius: 3, y: 1)
        .background { if shell.menuBackground && state.moving == nil { Rectangle().fill(.ultraThinMaterial.opacity(0.85)) } }
        .environment(\.colorScheme, .dark)
    }

    private func step(_ id: Int, _ steps: Int) {
        withAnimation(.snappy(duration: 0.22)) { state.stack.resize(id: id, steps: steps) }
    }

    static func batterySymbol(_ level: Float) -> String {
        switch level {
        case ..<0.13: "battery.0percent"
        case ..<0.38: "battery.25percent"
        case ..<0.63: "battery.50percent"
        case ..<0.88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

// The shack mark at menu-bar size: roof, walls and a door of four panes, drawn so it stays crisp.
struct ShackGlyph: View {
    var body: some View {
        Canvas { ctx, s in
            let w = s.width, h = s.height
            var roof = Path()
            roof.move(to: CGPoint(x: 0.02 * w, y: 0.45 * h))
            roof.addLine(to: CGPoint(x: 0.5 * w, y: 0.06 * h))
            roof.addLine(to: CGPoint(x: 0.98 * w, y: 0.45 * h))
            ctx.stroke(roof, with: .color(.white), style: StrokeStyle(lineWidth: 0.12 * w, lineCap: .round, lineJoin: .round))
            ctx.fill(Path(roundedRect: CGRect(x: 0.14 * w, y: 0.44 * h, width: 0.72 * w, height: 0.52 * h), cornerRadius: 0.06 * w),
                     with: .color(.white))
            for r in 0..<2 {
                for c in 0..<2 {
                    let pane = CGRect(x: (0.3 + Double(c) * 0.22) * w, y: (0.55 + Double(r) * 0.19) * h, width: 0.16 * w, height: 0.14 * h)
                    ctx.fill(Path(roundedRect: pane, cornerRadius: 0.03 * w), with: .color(Color(rgb: 0x1b2838)))
                }
            }
        }
    }
}

// The ◆ menu: About MacShack, Settings…, Switch to Classic Screen.
struct ShackMenu: View {
    let state: DesktopState
    let launch: (DeskApp) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row("About MacShack") { state.pane = .device; state.open(.settings) }
            Divider().padding(.vertical, 3)
            row("Settings…", key: "⌘,") { state.open(.settings) }
            Divider().padding(.vertical, 3)
            row("Switch to Classic Screen") { state.menuOpen = false; launch(.classic) }
        }
        .padding(6)
        .frame(width: 260)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .environment(\.colorScheme, .dark)
    }

    private func row(_ title: String, key: String = "", _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.22)) { action() } } label: {
            HStack { Text(title); Spacer(); Text(key).foregroundStyle(.secondary) }
                .font(.system(size: 14)).padding(.horizontal, 10).padding(.vertical, 6).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .hoverEffect(.highlight)
    }
}

// Something went wrong: a glass card at the top right, like a notification. It waits for its × rather than blocking
// the desktop, and the words can be selected and copied.
struct DeskNotice: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 3) {
                Text("Something went wrong").font(.system(size: 14, weight: .semibold))
                Text(text).font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 28, height: 28).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .padding(.leading, 14).padding(.vertical, 10).padding(.trailing, 4)
        .frame(maxWidth: 360, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)   // over the picture, like the menu bar
    }
}
