import GameController
import SwiftUI
import UIKit

// While a TV or monitor has the picture, the device is what the player holds: a controller, or a trackpad with
// a keyboard. Over Steam, Heroic and games alike; what they do goes to a ScreenInput.
@MainActor
protocol ScreenInput {
    func move(_ dx: CGFloat, _ dy: CGFloat)       // points of the screen's view
    func button(_ n: Int, _ down: Bool)           // 0 left, 1 right
    func scroll(_ dx: CGFloat, _ dy: CGFloat)     // points, as the content follows the fingers
    func key(_ hid: Int, _ character: String, _ down: Bool)   // a USB HID keyboard usage, and what it types
    func takeKeys()   // a hardware keyboard's go to what has the screen
    func mouseScrolls()   // ScreenMouse.scrolls is on
    var hearsMouse: Bool { get }   // it has GCMouse's handlers itself (PlayInput.m) and gives ScreenMouse what is for the pointer
}
extension ScreenInput {
    // For a layout of keys.
    var keys: KeyInput {
        KeyInput(key: { key($0, $1, $2) }, button: { button($0, $1) }, move: { dx, dy in
            let across = PlayDisplayView().map { $0.bounds.width / max(UIScreen.main.bounds.width, 1) } ?? 1
            move(dx * across, dy * across)
        })
    }
}
extension ScreenInput { func takeKeys() {}; func mouseScrolls() {}; var hearsMouse: Bool { false } }

// A real mouse or trackpad while a TV or monitor has the picture. iPadOS's pointer is no use then: Apple's screen for apps takes none,
// and after iOS dropped a camera look's lock its places kept the arrow at the top until the app switcher and back (iPad, 12-26; perhaps
// it had left for the other screen, as arranged in Settings). So it stays locked, which hides it and gives it no edges, and the raw movement moves MacShack's own.
// Not locked (iOS may refuse), everything is as without this: the pointer's place on the device is the arrow's.
// Without a TV or monitor it is locked while a Mac game has taken the mouse off its cursor (camera look: Control's pointer ran over the
// picture, iPad, 12-27). The game then hears the movement from here; its clicks and scrolls still come from UIKit.
@objc final class ScreenMouse: NSObject {
    @MainActor private static weak var controls: ScreenControls?
    @MainActor private static var input: ScreenInput?, timer: Timer?, patched: Set<ObjectIdentifier> = [], down: Set<Int> = []
    @MainActor static var wanted = false
    @MainActor @objc static var log: (String) -> Void = { NSLog("[MacShack] %@", $0) }
    @MainActor static var locked = { scene?.pointerLockState?.isLocked == true }   // a check sets its own
    @MainActor private static var scene: UIWindowScene? { controls?.window?.windowScene ?? game?.windowScene }
    @MainActor private static weak var game: UIWindow?   // over a Mac game, on the device
    @MainActor private static var takes: () -> Bool = { false }, unlocked = 0
    @MainActor @objc static var refused: () -> Void = {}   // iOS has not locked the pointer 1 s after the game took it; once a run
    @MainActor @objc static var captured: Bool { wanted && locked() }
    // GCMouse has said something about scrolling: UIKit's scrolls would be the same ones again.
    @MainActor @objc private(set) static var scrolls = false

    @MainActor static func use(_ c: ScreenControls, _ i: ScreenInput) {
        stop()   // the game's movement was heard without its buttons
        controls = c; input = i
        start()
    }
    @MainActor static func watch(_ over: UIWindow, _ i: ScreenInput, takes: @escaping () -> Bool) {
        game = over; Self.takes = takes
        if controls == nil { input = i }
        start()
    }
    @MainActor private static func start() {
        timer = timer ?? Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { look() } }
        look()
    }
    @MainActor static func leave(_ c: ScreenControls) {
        guard controls === c || controls == nil else { return }
        stop()   // before the input goes: nothing stays held
        controls = nil
        look()
        if game != nil { return }   // the same game, back on the device
        input = nil
        timer?.invalidate(); timer = nil
    }
    // Not over a menu on the device, which the pointer is for.
    @MainActor static func look() {
        let w = controls?.window
        let its = w != nil ? controls?.isHidden == false && w?.rootViewController?.presentedViewController == nil : takes()
        let want = its && !TouchControlsView.isEditing && mice() && UIApplication.shared.applicationState == .active
        if want != wanted {
            wanted = want
            if !want { stop() }
            ask(scene)
            log("mouse on the screen: \(want ? "asked for" : "given up")")
        } else if want, captured {
            if unlocked < 4 { unlocked = 0 }   // in a row, not over the whole run
        } else if want {
            ask(scene)   // a window may have another controller by now
            if w == nil { unlocked += 1; if unlocked == 4 { refused() } }
        }
        if want { listen() }
        if captured != was { was = captured; log("mouse on the screen: \(was ? "captured" : "not captured")") }
    }
    @MainActor private static var was = false
    @MainActor static var mice = { !GCMouse.mice().isEmpty }   // a check sets its own

    @MainActor private static func ask(_ scene: UIWindowScene?) {
        for root in scene?.windows.compactMap(\.rootViewController) ?? [] { patch(type(of: root)); root.setNeedsUpdateOfPrefersPointerLocked() }
    }
    // Whichever window iOS asks (Steam's, a game's, the menu's over them), it hears yes.
    @MainActor static func patch(_ c: UIViewController.Type) {
        guard patched.insert(ObjectIdentifier(c)).inserted else { return }
        let lock = #selector(getter: UIViewController.prefersPointerLocked), child = #selector(getter: UIViewController.childViewControllerForPointerLock)
        let ownLock = unsafeBitCast(class_getMethodImplementation(c, lock), to: (@convention(c) (AnyObject, Selector) -> Bool).self)
        let ownChild = unsafeBitCast(class_getMethodImplementation(c, child), to: (@convention(c) (AnyObject, Selector) -> Unmanaged<UIViewController>?).self)
        let newLock: @convention(block) (AnyObject) -> Bool = { me in MainActor.assumeIsolated { wanted } || ownLock(me, lock) }
        let newChild: @convention(block) (AnyObject) -> UIViewController? = { me in MainActor.assumeIsolated { wanted } ? nil : ownChild(me, child)?.takeUnretainedValue() }
        class_replaceMethod(c, lock, imp_implementationWithBlock(newLock), "B@:")
        class_replaceMethod(c, child, imp_implementationWithBlock(newChild), "@@:")
    }

    // A mouse has one handler of each kind, and a program may set its own over ours at any time (Steam's SDL3 as it starts: its raw
    // movement never came here, iPad, 12-26). So each look puts ours back, around the program's, which still hears everything.
    private struct Hook { let owner: NSObject, key: String, mine: AnyObject, old: Any?, steady: Bool }
    @MainActor private static var hooks: [Hook] = []
    typealias Moved = @convention(block) (AnyObject, Float, Float) -> Void
    typealias Pressed = @convention(block) (AnyObject, Float, Bool) -> Void

    @MainActor private static func listen() {
        guard input?.hearsMouse == false else { return }
        for m in GCMouse.mice().compactMap(\.mouseInput) {
            hook(m, "mouseMovedHandler") { old in
                let old = old.map { unsafeBitCast($0, to: Moved.self) }
                return { a, x, y in old?(a, x, y); onMain { moved(Double(x), Double(-y)) } } as Moved
            }
            if controls == nil { continue }
            for (n, b) in [m.leftButton, m.rightButton].enumerated() {
                guard let b else { continue }
                hook(b, "pressedChangedHandler") { old in
                    let old = old.map { unsafeBitCast($0, to: Pressed.self) }
                    return { a, v, on in old?(a, v, on); onMain { press(n, on) } } as Pressed
                }
            }
            hook(m.scroll, "valueChangedHandler") { old in   // the wheel is the first value, negative away from the player (PlayInput.m)
                let old = old.map { unsafeBitCast($0, to: Moved.self) }
                return { a, x, y in
                    old?(a, x, y)
                    onMain { if captured { scrolled(Double(x), Double(y)); input?.scroll(CGFloat(-y) * 40, CGFloat(-x) * 40) } }
                } as Moved
            }
        }
    }
    @MainActor static func hook(_ owner: NSObject, _ key: String, _ make: (AnyObject?) -> Any) {
        let now = owner.value(forKey: key) as AnyObject?
        if let now, hooks.contains(where: { $0.mine === now }) { return }
        if let had = hooks.first(where: { $0.owner === owner && $0.key == key }) {
            if !had.steady { return }   // it can't be told whose the handler is: never ours around ours
            log("mouse: the program set its own \(key); ours goes around it")
        }
        hooks.removeAll { $0.owner === owner && $0.key == key }
        owner.setValue(make(now), forKey: key)
        if let mine = owner.value(forKey: key) as AnyObject? { hooks.append(Hook(owner: owner, key: key, mine: mine, old: now, steady: owner.value(forKey: key) as AnyObject? === mine)) }
    }
    // The program may have moved the mouse's events to a queue of its own.
    private static func onMain(_ what: @escaping @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(what) } else { DispatchQueue.main.async(execute: what) }
    }
    @MainActor static func stop() {
        for h in hooks where h.owner.value(forKey: h.key) as AnyObject? === h.mine { h.owner.setValue(h.old, forKey: h.key) }
        hooks = []
        for n in down { input?.button(n, false) }
        down = []
    }
    @MainActor private static func press(_ n: Int, _ on: Bool) {
        guard on ? captured : down.contains(n) else { return }
        if on { down.insert(n) } else { down.remove(n) }
        input?.button(n, on)
    }
    // Slow is exact, fast goes further, as on a Mac. `across`: the screen's points to one of the device's.
    static func gain(_ step: Double, across: Double) -> Double { across * min(0.7 + step / 12, 2.2) }
    @MainActor @objc(movedX:y:) static func moved(_ dx: Double, _ dy: Double) {   // +y is down
        guard captured, let input else { return }
        let step = hypot(dx, dy), k = gain(step, across: controls.map { (PlayDisplayView()?.bounds.width ?? 1920) / max($0.bounds.width, 1) } ?? 1)
        count(step, 0)
        input.move(dx * k, dy * k)
    }
    @MainActor @objc(scrolledX:y:) static func scrolled(_ a: Double, _ b: Double) {
        guard a != 0 || b != 0 else { return }
        if !scrolls { scrolls = true; input?.mouseScrolls() }
        count(0, hypot(a, b))
    }
    @MainActor private static var since = 0.0, moves = 0, way = 0.0, most = 0.0, wheel = 0.0
    @MainActor private static func count(_ step: Double, _ scroll: Double) {   // to set the speed by: once a second
        moves += 1; way += step; most = max(most, step); wheel += scroll
        let now = CACurrentMediaTime()
        guard now - since > 1 else { return }
        since = now
        log(String(format: "mouse: %d events, %.0f raw, %.1f at most, scroll %.2f", moves, way, most, wheel))
        moves = 0; way = 0; most = 0; wheel = 0
    }
}

// The controls' and the island menu's window. A tapped window becomes the key one, and with a TV or monitor every tap is here: Steam and
// the games then heard no hardware keyboard. So only for a menu that is open on it (a color's or a layout's name).
class ControlsWindow: UIWindow {
    override var canBecomeKey: Bool { rootViewController?.presentedViewController != nil }
}
// What a hardware key types, as the on-screen keyboard's (KeyboardSurface).
enum HardwareKey {
    static func character(_ hid: Int, _ typed: String) -> String {
        [0x28: "\r", 0x58: "\r", 0x29: "\u{1B}", 0x2A: "\u{7F}", 0x2B: "\t", 0x4C: "\u{F728}", 0x52: "\u{F700}", 0x51: "\u{F701}", 0x50: "\u{F702}", 0x4F: "\u{F703}"][hid]
            ?? (typed.count == 1 && typed >= " " ? typed : "")
    }
}
// On a phone the popover is a sheet over the whole screen, which only a button closes.
private struct PointerForm: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form { ControllerLayoutSection(); PointerSettings() }
                .navigationTitle("Controls and pointer").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
private final class PointerSheet: UIHostingController<AnyView> {
    var gone: () -> Void = {}
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); gone() }
}

// Steam and Mac games: the AppKit shim's window that has the screen. libShackAppKit loads late in Play, so by name.
struct AppKitInput: ScreenInput {
    private static func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) } }
    private func send(_ what: Int32, _ x: Double, _ y: Double, _ c: UInt16 = 0) {
        Self.find("ShackAppKitRemote", (@convention(c) (Int32, Double, Double, UInt16) -> Void).self)?(what, x, y, c)
    }
    func move(_ dx: CGFloat, _ dy: CGFloat) { send(0, dx, dy) }
    func button(_ n: Int, _ down: Bool) { send(1, Double(n), down ? 1 : 0) }
    func scroll(_ dx: CGFloat, _ dy: CGFloat) { send(2, dx, dy) }
    func key(_ hid: Int, _ character: String, _ down: Bool) { send(3, Double(hid), down ? 1 : 0, character.utf16.first ?? 0) }
    func mouseScrolls() { send(4, 0, 0) }
    func takeKeys() { Self.find("ShackAppKitTakeKeys", (@convention(c) () -> Void).self)?() }
    static func mouseDetached() -> Bool { find("ShackAppKitMouseDetached", (@convention(c) () -> ObjCBool).self)?().boolValue ?? false }
    // Where the pointer is, from fingers and a real trackpad alike.
    static func drawPointer() {
        find("ShackAppKitSetPointed", (@convention(c) (@convention(c) (CGPoint) -> Void) -> Void).self)? { p in MainActor.assumeIsolated { ScreenPointer.move(to: p) } }
    }
}

final class ScreenControls: UIView {
    enum Mode: String, CaseIterable {
        case controller, keyboard
        @MainActor var name: String { self == .keyboard ? "Mouse & Keyboard" : TouchControlsView.isKeys ? "Keys" : "Controller" }
    }
    // The on-screen pad stays plugged in once it was: unplugged under a running game, menus ran down on their own (iPad, 11-13).
    private(set) static var padPlugged = false

    private let input: ScreenInput, modes = Mode.allCases
    private let bar = UIStackView(), pad = TouchControlsView(), surface: TrackpadSurface, keys: KeyboardSurface
    private var picker = UISegmentedControl()
    private(set) var mode = Mode.keyboard

    // `extra`: one more button in the bar.
    init(input: ScreenInput, extra: UIAction? = nil) {
        self.input = input
        surface = TrackpadSurface(input)
        keys = KeyboardSurface(input)
        super.init(frame: .zero)
        picker = UISegmentedControl(items: modes.map(\.name))
        for (i, w) in [110, 160].enumerated() { picker.setWidth(CGFloat(w), forSegmentAt: i) }
        picker.addAction(UIAction { [weak self] _ in self?.picked() }, for: .valueChanged)
        let look = UIButton(configuration: .gray(), primaryAction: UIAction(image: UIImage(systemName: "cursorarrow.motionlines")) { [weak self] a in self?.showLook(a.sender as? UIView) })
        look.accessibilityLabel = "Pointer and controller layout"
        bar.addArrangedSubview(picker)
        bar.addArrangedSubview(look)
        if let extra { bar.addArrangedSubview(UIButton(configuration: .gray(), primaryAction: extra)) }
        bar.spacing = 10
        bar.alignment = .center
        bar.alpha = 0.75
        bar.overrideUserInterfaceStyle = .dark
        for v in [surface, keys, pad, bar] { addSubview(v) }
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        use()
        NotificationCenter.default.addObserver(self, selector: #selector(layoutChanged), name: PadLayouts.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(use), name: UIApplication.willEnterForegroundNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    // The mode picked last, here or in the other app: a game's stays on for Steam's menu, and back.
    @objc private func layoutChanged() {
        picker.setTitle(Mode.controller.name, forSegmentAt: 0)
        plug()
    }
    @objc private func use() {
        ScreenPointer.reload()
        PadLayouts.reload()
        let physical = GCController.controllers().contains { $0.extendedGamepad != nil && String(describing: type(of: $0)) != "ShackTouchPadController" }
        let first = ScreenPointer.controls.flatMap(Mode.init) ?? .controller
        show(first == .controller && physical ? .keyboard : first)
    }

    private func picked() {
        let m = modes[picker.selectedSegmentIndex]
        ScreenPointer.controls = m.rawValue
        show(m)
    }
    func show(_ m: Mode) {
        mode = m
        picker.selectedSegmentIndex = modes.firstIndex(of: m) ?? 0
        surface.isHidden = m != .keyboard
        keys.isHidden = m != .keyboard
        pad.isHidden = m != .controller
        plug()
        setNeedsLayout()
    }
    // Only once it shows: Heroic makes its controls without a TV or monitor too, and a pad nobody holds is still a pad to its page.
    private func plug() {
        guard mode == .controller, window != nil, !TouchControlsView.isKeys else { return }
        Self.padPlugged = true
        ShackTouchPadSetConnected(true)
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        plug()
        if window != nil { input.takeKeys(); ScreenMouse.use(self, input) } else { ScreenMouse.leave(self) }
    }
    private func showLook(_ from: UIView?) {
        guard var on = window?.rootViewController else { return }
        while let next = on.presentedViewController { on = next }
        let sheet = PointerSheet(rootView: AnyView(PointerForm()))
        sheet.gone = { [input] in input.takeKeys() }
        sheet.modalPresentationStyle = .popover
        sheet.preferredContentSize = CGSize(width: 400, height: 520)
        sheet.popoverPresentationController?.sourceView = from ?? bar
        on.present(sheet, animated: true)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: safeAreaInsets), want = bar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        bar.frame = CGRect(x: bounds.midX - want.width / 2, y: max(area.minY, 8), width: want.width, height: 40)
        let below = CGRect(x: 0, y: bar.frame.maxY + 6, width: bounds.width, height: bounds.height - bar.frame.maxY - 6)
        pad.frame = below
        // The strip at the sides' middle opens the MacShack menu; the keyboard keeps to the safe area.
        let high = min(below.height * 0.62, 400, bounds.width * 0.6)
        keys.frame = CGRect(x: area.minX + 6, y: area.maxY - high, width: area.width - 12, height: high)
        let side = bounds.height > bounds.width && traitCollection.userInterfaceIdiom == .phone ? 6 : max(66, safeAreaInsets.left + 8, safeAreaInsets.right + 8)
        surface.frame = CGRect(x: side, y: below.minY + 4, width: bounds.width - side * 2, height: keys.frame.minY - 8 - below.minY - 4)
    }
    override func hitTest(_ p: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden else { return nil }
        if let hit = bar.hitTest(convert(p, to: bar), with: event) { return hit }
        // A real mouse's or trackpad's events are for the view below, which knows the pointer.
        if TouchControlsView.isPointer(event) { return nil }
        for v in [pad, keys, surface] as [UIView] where !v.isHidden { if let hit = v.hitTest(convert(p, to: v), with: event) { return hit } }
        return self   // beside them a finger does nothing
    }
}

// One finger moves the pointer, a tap clicks, a second tap held drags; two fingers scroll, their tap is a right click. Two buttons to
// hold are below.
final class TrackpadSurface: UIView {
    private let input: ScreenInput
    private var fingers: [AnyHashable: CGPoint] = [:]   // the two buttons' fingers are not among them
    private var held: [AnyHashable: Int] = [:]
    private var began = 0.0, tapped = 0.0, far: CGFloat = 0, most = 0, dragging = false
    private let buttons = [UILabel(), UILabel()], hint = UILabel()

    init(_ input: ScreenInput) {
        self.input = input
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = UIColor.white.withAlphaComponent(0.05)
        layer.cornerRadius = 20
        hint.text = "Slide to move. Tap to click, tap and hold to drag.\nTwo fingers scroll, a two-finger tap is a right click."
        hint.numberOfLines = 0
        hint.textAlignment = .center
        hint.textColor = .darkGray
        hint.font = .systemFont(ofSize: 15)
        addSubview(hint)
        for (b, text) in zip(buttons, ["Left", "Right"]) {
            b.text = text
            b.textAlignment = .center
            b.textColor = .gray
            b.font = .systemFont(ofSize: 15, weight: .medium)
            b.layer.cornerRadius = 14
            b.layer.masksToBounds = true
            b.backgroundColor = UIColor.white.withAlphaComponent(0.07)
            addSubview(b)
        }
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let h = min(64, bounds.height * 0.22), w = (bounds.width - 24) / 2
        for (i, b) in buttons.enumerated() { b.frame = CGRect(x: 8 + CGFloat(i) * (w + 8), y: bounds.height - h - 8, width: w, height: h) }
        hint.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - h - 8)
    }
    override var isHidden: Bool { didSet { if isHidden { letGo() } } }
    override func willMove(toWindow w: UIWindow?) { super.willMove(toWindow: w); if w == nil { letGo() } }
    private func letGo() {
        for n in held.values { press(n, false) }
        if dragging { input.button(0, false) }
        held = [:]; fingers = [:]; dragging = false; most = 0
    }
    private func press(_ n: Int, _ down: Bool) {
        input.button(n, down)
        buttons[n].backgroundColor = UIColor.white.withAlphaComponent(down ? 0.3 : 0.07)
    }
    private func click(_ n: Int) {   // long enough for a game that looks once a frame
        input.button(n, true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [input] in input.button(n, false) }
    }

    // UIKit's touches, and the simulator check's (host/probe/test_screen_controls.swift).
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { begin(ObjectIdentifier(t), at: t.location(in: self), t.timestamp) } }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { slide(Dictionary(uniqueKeysWithValues: touches.map { (ObjectIdentifier($0), $0.location(in: self)) })) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t), t.timestamp) } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t), .infinity) } }

    func begin(_ t: AnyHashable, at p: CGPoint, _ time: Double) {
        hint.isHidden = true
        if let n = buttons.firstIndex(where: { $0.frame.contains(p) }) { held[t] = n; press(n, true); return }
        if fingers.isEmpty {
            began = time; far = 0; most = 0
            if began - tapped < 0.25 { dragging = true; input.button(0, true) }
        }
        fingers[t] = p
        most = max(most, fingers.count)
    }
    func slide(_ to: [AnyHashable: CGPoint]) {
        var dx: CGFloat = 0, dy: CGFloat = 0
        for (t, p) in to {
            guard let from = fingers[t] else { continue }
            dx += p.x - from.x; dy += p.y - from.y
            fingers[t] = p
        }
        guard !fingers.isEmpty, dx != 0 || dy != 0 else { return }
        dx /= CGFloat(fingers.count); dy /= CGFloat(fingers.count)
        let step = hypot(dx, dy)
        far += step
        let across = (PlayDisplayView()?.bounds.width ?? 1920) / max(bounds.width, 1)
        if most >= 2, !dragging { if far > 6 { input.scroll(dx * across, dy * across) }; return }
        let gain = ScreenMouse.gain(step, across: across)
        input.move(dx * gain, dy * gain)
    }
    func end(_ t: AnyHashable, _ time: Double) {
        if let n = held.removeValue(forKey: t) { press(n, false); return }
        guard fingers.removeValue(forKey: t) != nil, fingers.isEmpty else { return }
        if dragging { dragging = false; input.button(0, false); tapped = 0; return }
        guard far < 8, time - began < 0.3 else { return }
        click(most >= 2 ? 1 : 0)
        tapped = most >= 2 ? 0 : time
    }
}

// A whole US keyboard whose keys can be held, several at once: iOS's own only types.
final class KeyboardSurface: UIView {
    private typealias Key = Keys.Key
    private final class Cap: UILabel {
        let key: Key
        init(_ k: Key) {
            key = k
            super.init(frame: .zero)
            text = k.label
            textAlignment = .center
            textColor = .lightGray
            adjustsFontSizeToFitWidth = true
            minimumScaleFactor = 0.5
            layer.cornerRadius = 7
            layer.masksToBounds = true
        }
        required init?(coder: NSCoder) { fatalError("not from a storyboard") }
    }
    private let input: ScreenInput
    private var caps: [[Cap]] = [], held: [AnyHashable: Cap] = [:], latched: Set<Int> = [], used = false
    private var again: Timer?

    init(_ input: ScreenInput) {
        self.input = input
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        caps = Keys.rows.map { $0.map { let c = Cap($0); addSubview(c); return c } }
        paint()
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }
    private var all: [Cap] { caps.flatMap(\.self) }
    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height / CGFloat(caps.count)
        for (y, row) in caps.enumerated() {
            let unit = bounds.width / row.reduce(0) { $0 + $1.key.wide }
            var x: CGFloat = 0
            for c in row {
                c.frame = CGRect(x: x, y: CGFloat(y) * h, width: c.key.wide * unit, height: h).insetBy(dx: 2.5, dy: 2.5)
                c.font = .systemFont(ofSize: min(18, h * 0.45), weight: .medium)
                x += c.key.wide * unit
            }
        }
    }
    override var isHidden: Bool { didSet { if isHidden { letGo() } } }
    override func willMove(toWindow w: UIWindow?) { super.willMove(toWindow: w); if w == nil { letGo() } }
    private func letGo() {
        again?.invalidate()
        for c in held.values where !latched.contains(c.key.hid) { send(c.key, false) }
        for hid in latched { input.key(hid, "", false) }
        held = [:]; latched = []
        paint()
    }
    private func isModifier(_ k: Key) -> Bool { k.hid >= 0xE0 }
    private func isDown(_ hid: Int) -> Bool { latched.contains(hid) || held.values.contains { $0.key.hid == hid } }
    private func send(_ k: Key, _ down: Bool) { input.key(k.hid, isDown(0xE1) || isDown(0xE5) ? k.shifted : k.plain, down) }
    private func paint() { for c in all { c.backgroundColor = UIColor.white.withAlphaComponent(isDown(c.key.hid) ? 0.38 : 0.1) } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { begin(ObjectIdentifier(t), at: t.location(in: self)) } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t)) } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t)) } }

    func centre(of hid: Int) -> CGPoint? { all.first { $0.key.hid == hid }?.center }   // for the check
    func begin(_ t: AnyHashable, at p: CGPoint) {
        guard let c = all.first(where: { $0.frame.insetBy(dx: -2.5, dy: -2.5).contains(p) }), !held.values.contains(c) else { return }
        defer { paint() }
        held[t] = c
        if isModifier(c.key) {   // tapped, it stays for the next key; tapped again, it is off
            used = latched.remove(c.key.hid) != nil
            if !used { send(c.key, true) }
            return
        }
        used = true
        send(c.key, true)
        guard c.key.hid == 0x2A else { return }   // only this one repeats: a game takes a repeat for a new press
        again?.invalidate()
        again = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in MainActor.assumeIsolated {
            self?.again = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { _ in MainActor.assumeIsolated { self?.send(c.key, false); self?.send(c.key, true) } }
        } }
    }
    func end(_ t: AnyHashable) {
        guard let c = held.removeValue(forKey: t) else { return }
        defer { paint() }
        if isModifier(c.key), !used { latched.insert(c.key.hid); return }
        send(c.key, false)
        if c.key.hid == 0x2A { again?.invalidate() }
        guard !isModifier(c.key) else { return }
        for hid in latched { input.key(hid, "", false) }
        latched = []
    }
}
