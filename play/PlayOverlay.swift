import GameController
import SwiftUI
import UIKit

// MacShack Play's island menu over a Mac game, as MacShack's (host/GameOverlay.swift): a button over the Dynamic
// Island's spot opens a Liquid Glass panel (Keyboard, Controller, Quit); the on-screen controller shows while no
// physical pad is connected, and the frame cap (kept for the game by MacShack when it ends). ponytail: resolution stays
// in MacShack's game tile: it needs a restart anyway.
@Observable
@MainActor
final class PlayOverlayModel {
    var name = ""
    var showPanel = false
    var cap = 0
    var quitting = false
    var controllerWanted = !UserDefaults.standard.bool(forKey: "touchControlsHidden")
    var physicalPad = false
    private var padSeen = false
    var islandLeft = true
    var size = CGSize.zero
    var islandInset: CGFloat = 62
    var splashApp: URL?    // MacShack's launch splash, over the game until it has drawn for a moment
    var splashShownAt = Date.now
    var message: String?   // the splash's status line: JIT, or why the game did not start
    var islandRect: CGRect {   // as GameOverlayModel's: the island's spot, sideways, with a margin
        if size.height > size.width { return CGRect(x: (size.width - 175) / 2, y: 0, width: 175, height: max(40, islandInset)) }   // a phone held upright
        let width = max(60, islandInset + 6), height: CGFloat = 125 + 50
        return CGRect(x: islandLeft ? 0 : size.width - width, y: (size.height - height) / 2, width: width, height: height)
    }
    var onScreen = false    // a TV or monitor has the picture: the device's ScreenControls instead
    var screenComing = false   // MacShack had one: nothing on the device until it is here too
    var controllerShown: Bool { controllerWanted && !physicalPad && !showPanel && splashApp == nil && !onScreen }
    var splashHere: Bool { splashApp != nil && !onScreen && !screenComing }   // with a TV or monitor it is there (screenChanged)

    func openPanel() { cap = Int(PlayFrameCap()); showPanel = true; NSLog("[MacShack Play] island menu: cap %d, choices %@", cap, capChoices.description) }
    // As MacShack's panel; 120 Hz: 60, 40, 30, uncapped.
    var capChoices: [Int] { let hz = PlayGameHz(); return [hz / 2, hz / 3, hz / 4, 0] }
    func setCap(_ fps: Int) { cap = fps; PlaySetFrameCap(Int32(fps)) }
    func quit() { quitting = true; PlayRequestGameQuit() }
    // The game drew its first frame: the splash stays 6 s in all and 2.5 s past this, then fades (as MacShack's).
    func firstFrame() {
        guard splashApp != nil else { return }
        let wait = max(2.5, 6 - Date.now.timeIntervalSince(splashShownAt))
        Task {
            try? await Task.sleep(for: .seconds(wait))
            splashApp = nil
            try? await Task.sleep(for: .seconds(0.6))   // faded
            PlayOverlay.screenChanged(PlayDisplayView())
        }
    }
    func pickedLayout() {
        if !controllerWanted { controllerWanted = true; UserDefaults.standard.set(false, forKey: "touchControlsHidden") }
        showPanel = false
        updatePads()
    }
    func toggleController() {
        controllerWanted.toggle()
        UserDefaults.standard.set(!controllerWanted, forKey: "touchControlsHidden")
        showPanel = false
        updatePads()
    }
    func updatePads() {
        physicalPad = GCController.controllers().contains { $0.extendedGamepad != nil && String(describing: type(of: $0)) != "ShackTouchPadController" }
        // With keys instead the game gets no pad; one that it had already stays, at rest (ScreenControls.padPlugged).
        if controllerWanted, !physicalPad, !TouchControlsView.isKeys { padSeen = true }
        ShackTouchPadSetConnected((controllerWanted && !physicalPad && padSeen) || ScreenControls.padPlugged)
    }
}

private final class PlayPassthroughWindow: ControlsWindow {
    var model: PlayOverlayModel?
    let pad = TouchControlsView()
    var controls: ScreenControls?
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let model else { return nil }
        if rootViewController?.presentedViewController != nil { return super.hitTest(point, with: event) }
        if let controls, !controls.isHidden, !model.islandRect.contains(point), let hit = controls.hitTest(convert(point, to: controls), with: event) { return hit }
        if !pad.isHidden, !model.islandRect.contains(point), pad.point(inside: convert(point, to: pad), with: event) { return pad }
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return model.showPanel || model.splashHere || model.islandRect.contains(point) ? hit : nil
    }
    func trackPad() {
        guard let model else { return }
        // showPanel by itself: controllerShown stops at the first thing that hides the pad, and only what was read is watched.
        withObservationTracking { let panel = model.showPanel; pad.isHidden = !model.controllerShown; controls?.isHidden = panel }
            onChange: { Task { @MainActor [weak self] in self?.trackPad() } }
    }
}

private final class PlayOverlayController: UIHostingController<PlayOverlayView> {
    let model: PlayOverlayModel
    init(model: PlayOverlayModel) {
        self.model = model
        super.init(rootView: PlayOverlayView(model: model))
        view.backgroundColor = .clear
    }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        model.size = view.bounds.size
        model.islandLeft = view.window?.windowScene?.effectiveGeometry.interfaceOrientation != .landscapeLeft
        if let insets = view.window?.safeAreaInsets { model.islandInset = model.size.height > model.size.width ? insets.top : model.islandLeft ? insets.left : insets.right }
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { PlayDisplayOrientations() }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
}

struct PlayOverlayView: View {
    @Bindable var model: PlayOverlayModel
    var body: some View {
        ZStack {
            Color.white.opacity(0.001)
                .frame(width: model.islandRect.width, height: model.islandRect.height)
                .position(x: model.islandRect.midX, y: model.islandRect.midY)
                .onTapGesture { model.openPanel() }
                .onLongPressGesture(minimumDuration: 0.3) { model.openPanel() }
            if model.showPanel {
                ZStack {
                    Color.black.opacity(0.3).ignoresSafeArea()
                        .onTapGesture { if !model.quitting { model.showPanel = false } }
                    VStack(spacing: 16) {
                        Text(model.quitting ? "Saving and quitting…" : model.name).font(.title3.bold())
                        if model.quitting {
                            ProgressView()
                        } else {
                            HStack(spacing: 12) {
                                Button { model.showPanel = false; PlayToggleKeyboard() } label: { Label("Keyboard", systemImage: "keyboard") }
                                    .buttonStyle(.glass)
                                Button { model.toggleController() } label: {
                                    Label(model.controllerWanted ? "Hide Controls" : "Controls", systemImage: "gamecontroller")
                                }.buttonStyle(.glass)
                                Button(role: .destructive) { model.quit() } label: { Label("Quit", systemImage: "xmark.circle") }
                                    .buttonStyle(.glassProminent)
                            }
                            LayoutChoices { model.pickedLayout() }
                            HStack(spacing: 8) {   // every choice at once, as plain buttons (a menu never set one: 12-08)
                                ForEach(model.capChoices, id: \.self) { fps in
                                    let label = fps == 0 ? "Uncapped" : "\(fps) fps"
                                    if fps == model.cap {
                                        Button(label) { model.setCap(fps) }.buttonStyle(.glassProminent)
                                    } else {
                                        Button(label) { model.setCap(fps) }.buttonStyle(.glass)
                                    }
                                }
                            }
                            HStack(spacing: 12) {
                                Button { model.showPanel = false; LayoutEditor.open { model.pickedLayout() } } label: { Label("Edit Controls", systemImage: "slider.horizontal.3") }
                                    .buttonStyle(.glass)
                                if PlaySteamMenuReady() {
                                    Button { model.showPanel = false; PlaySteamMenuOpen() } label: { Label("Steam menu", systemImage: "list.bullet") }
                                        .buttonStyle(.glass)
                                }
                            }
                            Button("Back to game") { model.showPanel = false }.buttonStyle(.glass)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)   // upright
                    .padding(28)
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))
                }
            }
            PlaySplash(model: model, shown: model.splashHere)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

private struct PlaySplash: View {
    let model: PlayOverlayModel, shown: Bool
    var body: some View {
        ZStack {
            if shown, let app = model.splashApp { SplashView(game: app, name: model.name, status: model.message ?? "").transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.5), value: model.splashApp)
    }
}
// On the TV or monitor.
private struct PlayScreenSplash: View {
    let model: PlayOverlayModel
    var body: some View { PlaySplash(model: model, shown: true).ignoresSafeArea() }
}

@objc final class PlayOverlay: NSObject {
    @MainActor private static var window: UIWindow?
    @MainActor private static var model: PlayOverlayModel?
    @MainActor private static var splash: UIHostingController<PlayScreenSplash>?
    // Over the game's window (the AppKit shim fills Play's own), for the whole run; before the game looks for pads.
    @MainActor @objc static func show(name: String, app: String, screenComing: Bool) {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.first(where: { $0.session.role == .windowApplication }) as? UIWindowScene else { return }
        let model = PlayOverlayModel()
        model.name = name
        model.splashApp = URL(fileURLWithPath: app)
        Self.model = model
        model.screenComing = screenComing
        TouchControlsView.input = AppKitInput().keys
        PadLayouts.game = name
        Task { try? await Task.sleep(for: .seconds(screenWait)); model.screenComing = false }
        let w = PlayPassthroughWindow(windowScene: scene)
        w.model = model
        w.windowLevel = .normal + 1
        w.backgroundColor = .clear
        w.rootViewController = PlayOverlayController(model: model)
        w.isHidden = false   // shown, never key: the game keeps keyboard and controller focus
        w.pad.frame = w.bounds
        w.pad.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        w.addSubview(w.pad)
        w.trackPad()
        window = w
        ScreenMouse.watch(w, AppKitInput(), takes: { !model.showPanel && AppKitInput.mouseDetached() })
        model.updatePads()
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect, PadLayouts.didChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { model.updatePads() } }
        }
        NotificationCenter.default.addObserver(forName: Notification.Name("ShackGameFirstFrame"), object: nil, queue: .main) { _ in   // ShackMetal.m
            MainActor.assumeIsolated { model.firstFrame() }
        }
    }
    static let screenWait = 3.0   // it takes 1.3 to 1.6 s (iPad, 12-26); after this it is not coming
    @MainActor @objc static func drawPointer() { AppKitInput.drawPointer() }
    // A TV or monitor came or went (nil: PlayDisplayView is still there then).
    @MainActor @objc static func screenChanged(_ screen: UIView?) {
        guard let w = window as? PlayPassthroughWindow, let model else { return }
        let on = screen != nil
        if on, w.controls == nil {
            let c = ScreenControls(input: AppKitInput())
            c.frame = w.bounds
            c.isHidden = model.showPanel
            w.insertSubview(c, belowSubview: w.pad)
            w.controls = c
        } else if !on {
            w.controls?.removeFromSuperview()
            w.controls = nil
        }
        model.onScreen = on
        if on { model.screenComing = false }
        guard let screen, model.splashApp != nil else {
            splash?.view.removeFromSuperview()
            splash = nil
            return
        }
        let s = splash ?? UIHostingController(rootView: PlayScreenSplash(model: model))
        splash = s
        place(s, on: screen, scale: max(1, screen.bounds.height / 600))
    }
    // `scale`: a TV or monitor is read from further away: laid out as on a screen 600 points high, and drawn as sharp as this one is.
    @MainActor fileprivate static func place(_ s: UIViewController, on screen: UIView, scale k: CGFloat) {
        s.traitOverrides.displayScale = screen.traitCollection.displayScale * k
        s.view.transform = CGAffineTransform(scaleX: k, y: k)
        s.view.bounds.size = CGSize(width: screen.bounds.width / k, height: screen.bounds.height / k)
        s.view.center = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY)
        s.view.backgroundColor = .clear
        s.view.layer.zPosition = 1000   // the game's view comes later
        screen.addSubview(s.view)
    }
    // Its controller stays in its window for the run, while the game's takes the main window's (PlayDisplayStart).
    @MainActor @objc static var controller: UIViewController? { window?.rootViewController }
    // The splash's status line (JIT), or why the game did not start; nil: "Starting <name>…".
    @MainActor @objc static func setMessage(_ text: String?) { model?.message = text }
    // The game's main was called: if it never draws through Metal, the splash still goes 45 s later.
    @MainActor @objc static func gameStarted() {
        Task { try? await Task.sleep(for: .seconds(45)); model?.firstFrame() }
    }
}

// A Windows game's start screen, where its picture will be: until it draws, or a launcher needs the player.
@Observable @MainActor
private final class WindowsSplashModel {
    var name = ""
    var picture: URL?
    var message = ""
    var shown = true
}
private struct WindowsSplashView: View {
    let model: WindowsSplashModel
    var body: some View {
        ZStack {
            if model.shown { SplashView(game: nil, name: model.name, windows: true, picture: model.picture, status: model.message).transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.5), value: model.shown)
        .ignoresSafeArea()
    }
}
@objc final class WindowsSplash: NSObject {
    @MainActor private static let model = WindowsSplashModel()
    @MainActor private static var host: UIHostingController<WindowsSplashView>?
    @MainActor private static var since = Date.now

    // `coming`: a TV or monitor, so nothing on `view`, the device, unless it does not come.
    @MainActor @objc static func show(name: String, picture: String?, on view: UIView, screenComing coming: Bool) {
        model.name = name
        model.picture = picture.map { URL(fileURLWithPath: $0) }
        model.message = "Getting JIT ready (a few seconds)…"
        since = .now
        let h = UIHostingController(rootView: WindowsSplashView(model: model))
        h.view.isUserInteractionEnabled = false   // never between the player and the program
        host = h
        guard coming else { return move(to: view) }
        Task {
            try? await Task.sleep(for: .seconds(PlayOverlay.screenWait))
            if host === h, h.view.superview == nil { move(to: view) }
        }
    }
    @MainActor @objc static func move(to view: UIView) {
        guard let host else { return }
        PlayOverlay.place(host, on: view, scale: view === PlayDisplayView() ? max(1, view.bounds.height / 600) : 1)
        host.view.autoresizingMask = view === PlayDisplayView() ? [] : [.flexibleWidth, .flexibleHeight]
    }
    @MainActor @objc static func setMessage(_ text: String?) { model.message = text ?? "" }
    // The first pictures are often black: as a Mac game's, 2.5 s more and 6 s in all.
    @MainActor @objc static func firstFrame() { end(after: max(2.5, 6 - Date.now.timeIntervalSince(since))) }
    @MainActor @objc(endAfter:) static func end(after seconds: Double) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            model.shown = false
            try? await Task.sleep(for: .seconds(0.6))   // faded
            host?.view.removeFromSuperview()
            host = nil
        }
    }
}

// A Windows game's, over its view on the device.
private struct WindowsInput: ScreenInput {
    var hearsMouse: Bool { true }
    func move(_ dx: CGFloat, _ dy: CGFloat) { ShackPlayRemoteMove(dx, dy) }
    func button(_ n: Int, _ down: Bool) { ShackPlayRemoteButton(n, down) }
    func scroll(_ dx: CGFloat, _ dy: CGFloat) { ShackPlayRemoteScroll(dx, dy) }
    func key(_ hid: Int, _ character: String, _ down: Bool) { ShackPlayRemoteKey(hid, down) }
}
// A Windows game's menu, where the others' is, but only for a hold: a tap there is the game's.
@objc final class WindowsMenu: NSObject, UIGestureRecognizerDelegate {
    @MainActor private static let shared = WindowsMenu()
    @MainActor @objc(startWithGame:on:) static func start(game: String?, on view: UIView) {
        TouchControlsView.input = WindowsInput().keys
        PadLayouts.game = game
        let hold = UILongPressGestureRecognizer(target: shared, action: #selector(held))
        hold.minimumPressDuration = 0.4
        hold.cancelsTouchesInView = false
        hold.delegate = shared
        view.addGestureRecognizer(hold)
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let v = g.view else { return false }
        return Self.spots(in: v.bounds, top: v.safeAreaInsets.top).contains { $0.contains(touch.location(in: v)) }
    }
    // Both sides' middle (the island is at one of them), or a phone's top held upright.
    @MainActor static func spots(in b: CGRect, top: CGFloat) -> [CGRect] {
        b.height > b.width ? [CGRect(x: b.midX - 90, y: 0, width: 180, height: max(44, top))] : [0, b.width - 68].map { CGRect(x: $0, y: b.midY - 88, width: 68, height: 176) }
    }
    @MainActor @objc private func held(_ g: UIGestureRecognizer) {
        guard g.state == .began, var on = g.view?.window?.rootViewController else { return }
        while let next = on.presentedViewController { on = next }
        guard !(on is UIAlertController) else { return }
        let menu = UIAlertController(title: "On-screen controls", message: PadLayouts.game.map { "For “\($0)”, which keeps your choice." }, preferredStyle: .alert)
        let now = PadLayouts.current.name
        for name in PadLayouts.choices {
            let a = UIAlertAction(title: (name == now ? "✓ " : "") + name, style: .default) { _ in PadLayouts.pick(name) }
            menu.addAction(a)
            if name == now { menu.preferredAction = a }
        }
        menu.addAction(UIAlertAction(title: "Edit Controls…", style: .default) { _ in LayoutEditor.open {} })
        if PlaySteamMenuReady() { menu.addAction(UIAlertAction(title: "Steam menu", style: .default) { _ in PlaySteamMenuOpen() }) }
        menu.addAction(UIAlertAction(title: "Back to game", style: .cancel))
        on.present(menu, animated: true)
    }
}
@objc final class WindowsScreenControls: NSObject {
    @MainActor private static var controls: ScreenControls?
    @MainActor @objc static var padPlugged: Bool { ScreenControls.padPlugged }
    @MainActor @objc(show:over:) static func show(_ on: Bool, over view: UIView) {
        guard on != (controls != nil) else { return }
        controls?.removeFromSuperview()
        controls = on ? ScreenControls(input: WindowsInput()) : nil
        guard let controls else { return }
        controls.frame = view.bounds
        view.addSubview(controls)
    }
}
