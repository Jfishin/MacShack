import SwiftUI
import UIKit

// MacShack's desktop on a TV or monitor, in that screen's own shape, while the device is its controls (play/ScreenControls.swift), as over
// Steam, Heroic and games. iOS brings that screen no touches, so clicks go in as a finger's (ShackRemoteTouch). What a finger must
// answer (a question, Files, Photos, a color) opens on the device instead: some of it is another app's and takes no other touch.
@Observable @MainActor
final class DeskDisplay {
    static let shared = DeskDisplay()
    var view: UIView?      // of that screen, while Steam or Heroic doesn't have it
    var here = false       // the player's choice, until MacShack starts again
    @ObservationIgnored private var holder: UIWindow?
    @ObservationIgnored fileprivate weak var stage: DeskStage?

    // One hold on the screen for as long as the desktop is MacShack's first screen: Steam and Heroic borrow it (PlayDisplayStart), and
    // the picture doesn't go back to iOS between them. Its controller is in a window of its own: Steam replaces the main window's.
    func keep(_ on: Bool) {
        guard on != (holder != nil) else { return }
        if on {
            guard let scene = ShackDeviceScene() else { return }
            let w = ControlsWindow(windowScene: scene), controller = Holder()
            w.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            w.windowLevel = .normal + 0.5   // the main window stays the scene's first
            w.isUserInteractionEnabled = false
            w.backgroundColor = .clear
            w.rootViewController = controller
            w.isHidden = false
            holder = w
            PlayDisplayKeep(controller) { [weak self] view in
                NSLog("[MacShack] the desktop's screen: %@", view.map { "\($0.bounds.size)" } ?? "none")
                ScreenPointer.hide()
                if view == nil { self?.stage?.leave() }   // now: once Steam has the main window, SwiftUI may not get to it
                self?.view = view
                if view != nil { PlayDisplayLetTurn() }   // its shape is that screen's, however the phone is held
            }
        } else {
            PlayDisplayKeep(nil, nil)
            holder?.isHidden = true
            holder = nil
            view = nil
        }
    }
    private final class Holder: UIViewController {
        override var supportedInterfaceOrientations: UIInterfaceOrientationMask { PlayDisplayOrientations() }
    }
}

// Shows `content` there; here, the controls, or nothing (`press` nil: only a picture, such as Steam starting).
struct DeskOnMonitor<Content: View>: UIViewRepresentable {
    let screen: UIView
    var press: ((PadNav.Press) -> Void)?
    var useHere: () -> Void = {}
    let content: Content

    func makeCoordinator() -> DeskStage { DeskStage() }
    func makeUIView(context: Context) -> UIView { press == nil ? UIView() : DeskControls(stage: context.coordinator, useHere: useHere) }
    func updateUIView(_ v: UIView, context: Context) {
        let stage = context.coordinator
        stage.device = v
        stage.press = press ?? { _ in }
        stage.host.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        stage.host.rootView = AnyView(content.environment(\.onMonitor, true))
        stage.show(on: screen)
    }
    static func dismantleUIView(_ v: UIView, coordinator: DeskStage) { coordinator.leave() }
}

private final class DeskHost: UIHostingController<AnyView> {
    weak var device: UIView?
    override func present(_ v: UIViewController, animated: Bool, completion: (() -> Void)?) {
        guard !String(describing: type(of: v)).contains("ContextMenu"), var top = device?.window?.rootViewController else {   // menus are the pointer's
            super.present(v, animated: animated, completion: completion)
            return
        }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        v.popoverPresentationController?.sourceView = top.view   // it pointed at a view on the other screen
        v.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(v, animated: animated, completion: completion)
    }
}

// The desktop's view on that screen, and the pointer over it.
@MainActor
final class DeskStage: NSObject, ScreenInput {
    fileprivate let host = DeskHost(rootView: AnyView(EmptyView()))
    private let area = Area()
    var press: (PadNav.Press) -> Void = { _ in }
    weak var device: UIView? { didSet { host.device = device } }
    var at = CGPoint.zero        // the pointer, in the screen's points
    private(set) var leftDown = false, wheel: CGPoint?, wheelEnd: Timer?

    // Read from further away: laid out as on a screen 900 points high, as sharp as this one is.
    private final class Area: UIView {
        weak var host: UIViewController?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let host, bounds.height > 0 else { return }
            let k = max(1, bounds.height / 900)
            host.traitOverrides.displayScale = max(1, (window?.screen.scale ?? 1) * k)
            host.view.transform = CGAffineTransform(scaleX: k, y: k)
            host.view.bounds.size = CGSize(width: bounds.width / k, height: bounds.height / k)
            host.view.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    func show(on screen: UIView) {
        guard area.superview !== screen else { return }
        leave()
        area.host = host
        area.frame = screen.bounds
        area.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        screen.insertSubview(area, at: 0)   // the pointer stays above
        DeskDisplay.shared.stage = self
        let root = sequence(first: screen as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        area.setNeedsLayout()
        area.layoutIfNeeded()   // its size before it is seen: at the device's first, the windows were pushed into that
        root?.addChild(host)
        area.addSubview(host.view)
        host.didMove(toParent: root)
        put(CGPoint(x: screen.bounds.midX, y: screen.bounds.midY))
        // --desk-click x,y (0 to 1 of that screen): a click there after a moment, to see from the Mac that they arrive.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--desk-click"), i + 1 < args.count, !Self.clicked {
            Self.clicked = true
            let p = args[i + 1].split(separator: ",").compactMap { Double($0) }
            guard p.count == 2 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                put(CGPoint(x: area.bounds.width * p[0], y: area.bounds.height * p[1]))
                button(0, true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.button(0, false) }
            }
        }
    }
    private static var clicked = false
    func leave() {
        letGo()
        area.endEditing(true)
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
        area.removeFromSuperview()
    }

    private func touch(_ finger: Int32, _ phase: Int32, _ p: CGPoint) {
        guard let w = area.window else { return }
        _ = ShackRemoteTouch(w, finger, phase, area.convert(p, to: nil))
    }
    private func letGo() {
        if leftDown { leftDown = false; touch(0, 2, at) }
        endWheel()
    }
    private func endWheel() {
        wheelEnd?.invalidate()
        if let wheel { touch(2, 2, wheel) }
        wheel = nil
    }

    func put(_ p: CGPoint) {
        at = CGPoint(x: min(max(p.x, 0), max(0, area.bounds.width - 1)), y: min(max(p.y, 0), max(0, area.bounds.height - 1)))
        ScreenPointer.move(to: at)
        if leftDown { touch(0, 1, at) }
    }
    func move(_ dx: CGFloat, _ dy: CGFloat) { put(CGPoint(x: at.x + dx, y: at.y + dy)) }
    func button(_ n: Int, _ down: Bool) {
        endWheel()
        if n == 0 {
            guard down != leftDown else { return }
            leftDown = down
            touch(0, down ? 0 : 2, at)
        } else if down {   // a menu: a finger that rests
            let p = at
            touch(1, 0, p)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in self?.touch(1, 2, p) }
        }
    }
    func scroll(_ dx: CGFloat, _ dy: CGFloat) {   // a finger that drags the page from where the pointer is
        if let w = wheel, !area.bounds.contains(CGPoint(x: w.x + dx, y: w.y + dy)) { endWheel() }
        if wheel == nil { wheel = at; touch(2, 0, at) }
        guard var w = wheel else { return }
        w.x += dx; w.y += dy
        wheel = w
        touch(2, 1, w)
        wheelEnd?.invalidate()
        wheelEnd = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.endWheel() } }
    }

    // Typing goes to the field that has the focus there; without one the arrows, Return and Escape are a controller's.
    func key(_ hid: Int, _ character: String, _ down: Bool) {
        guard down else { return }
        func focused(_ v: UIView) -> UIView? { v.isFirstResponder ? v : v.subviews.lazy.compactMap(focused).first }
        if let field = area.window.flatMap(focused) as? UIView & UIKeyInput {
            switch character {
            case "\r":
                guard let line = field as? UITextField else { field.insertText("\n"); return }
                if line.delegate?.textFieldShouldReturn?(line) ?? true { line.resignFirstResponder() }
            case "\u{7F}": field.deleteBackward()
            case "\u{1B}": field.resignFirstResponder()
            default: if character >= " ", !("\u{F700}"..."\u{F8FF}").contains(character) { field.insertText(character) }
            }
            return
        }
        let presses: [String: PadNav.Press] = ["\u{F700}": .up, "\u{F701}": .down, "\u{F702}": .left, "\u{F703}": .right, "\r": .a, "\u{1B}": .b]
        if let p = presses[character] { press(p) }
    }
    func takeKeys() { device?.window?.makeKey(); device?.becomeFirstResponder() }
}

// What the device shows meanwhile. A real trackpad or mouse on it: its place here is the arrow's place there.
final class DeskControls: UIView, UIPointerInteractionDelegate {
    let stage: DeskStage
    init(stage: DeskStage, useHere: @escaping () -> Void) {
        self.stage = stage
        super.init(frame: .zero)
        backgroundColor = .black
        addSubview(ScreenControls(input: stage, extra: UIAction(title: "Use Desktop Here") { _ in useHere() }))
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
        wheel.allowedScrollTypesMask = .all
        wheel.allowedTouchTypes = []
        addGestureRecognizer(wheel)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        addInteraction(UIPointerInteraction(delegate: self))
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }
    private func there(_ p: CGPoint) -> CGPoint {
        let area = PlayDisplayView()?.bounds.size ?? bounds.size
        return CGPoint(x: p.x / max(bounds.width, 1) * area.width, y: p.y / max(bounds.height, 1) * area.height)
    }
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? { .hidden() }
    @objc private func hovered(_ g: UIHoverGestureRecognizer) { if !ScreenMouse.captured, g.state == .began || g.state == .changed { stage.put(there(g.location(in: self))) } }
    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        let t = there(g.translation(in: self))
        g.setTranslation(.zero, in: self)
        if t != .zero, !(ScreenMouse.captured && ScreenMouse.scrolls) { stage.scroll(t.x, t.y) }
    }
    // Locked, UIKit still sends the clicks, at the place where it hid the pointer: ScreenMouse has them already (iPad, 12-26).
    private var right = false, held = false
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, t.type == .indirectPointer, !ScreenMouse.captured else { return }
        held = true
        right = event?.buttonMask.contains(.secondary) ?? false
        stage.put(there(t.location(in: self)))
        stage.button(right ? 1 : 0, true)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = touches.first, held, !ScreenMouse.captured { stage.put(there(t.location(in: self))) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { if held { held = false; stage.button(right ? 1 : 0, false) } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    override var canBecomeFirstResponder: Bool { true }
    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { becomeFirstResponder() } }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for k in presses.compactMap(\.key) {
            let c = HardwareKey.character(k.keyCode.rawValue, k.modifierFlags.isDisjoint(with: [.command, .control]) ? k.characters : "")
            if !c.isEmpty { stage.key(k.keyCode.rawValue, c, true) }
        }
    }
}
