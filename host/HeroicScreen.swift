import GameController
import UIKit
import WebKit

// Heroic on a TV or monitor (play/PlayDisplay.m): that screen takes no input, so the device is its trackpad, with a pointer
// drawn there, and the pads reach the page from here.
// ponytail: clicks, scrolls and keys are the page's own events, so no hovering, no dragging and nothing inside another site's frame
// (a sign-in's captcha): those need Heroic on the device, which the button in the controls' bar gives.
final class HeroicTrackpad: UIView, UIPointerInteractionDelegate {
    private let click: (CGPoint) -> Void, scroll: (CGPoint, CGPoint) -> Void
    fileprivate let key: (String) -> Void

    init(here: @escaping () -> Void, click: @escaping (CGPoint) -> Void, scroll: @escaping (CGPoint, CGPoint) -> Void, key: @escaping (String) -> Void) {
        self.click = click
        self.scroll = scroll
        self.key = key
        super.init(frame: .zero)
        backgroundColor = .black
        let controls = ScreenControls(input: HeroicInput(pad: self), extra: UIAction(title: "Use Heroic Here") { _ in here() })
        addSubview(controls)
        // A real trackpad or mouse: its pointer's place here is the arrow's place there, and only that one shows.
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
        wheel.allowedScrollTypesMask = .all
        wheel.allowedTouchTypes = []
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered))
        let click = UITapGestureRecognizer(target: self, action: #selector(clicked))
        click.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]   // a finger's are the controls'
        for g in [wheel, hover, click] { addGestureRecognizer(g) }
        addInteraction(UIPointerInteraction(delegate: self))
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    // A hardware keyboard, as the on-screen one: the page is in a window that never gets keys.
    override var canBecomeFirstResponder: Bool { true }
    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { becomeFirstResponder() } }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for k in presses.compactMap(\.key) { let c = HardwareKey.character(k.keyCode.rawValue, k.modifierFlags.isDisjoint(with: [.command, .control]) ? k.characters : ""); if !c.isEmpty { key(c) } }
    }

    // The arrow's tip, in the web view's points.
    private(set) var at = CGPoint.zero
    func put(_ p: CGPoint) {
        guard let area = PlayDisplayView()?.bounds else { return }
        at = CGPoint(x: min(max(p.x, 0), area.width - 1), y: min(max(p.y, 0), area.height - 1))
        ScreenPointer.move(to: at)
    }
    // A finger across the device takes the pointer across the screen.
    private var gain: CGFloat { (PlayDisplayView()?.bounds.width ?? 0) / max(bounds.width, 1) }

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard !ScreenMouse.captured, g.state == .began || g.state == .changed, let area = PlayDisplayView()?.bounds, bounds.width > 0 else { return }
        let p = g.location(in: self)
        put(CGPoint(x: p.x / bounds.width * area.width, y: p.y / bounds.height * area.height))
    }
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? { .hidden() }
    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        guard !(ScreenMouse.captured && ScreenMouse.scrolls) else { return }
        scroll(at, CGPoint(x: -t.x * gain, y: -t.y * gain))
    }
    @objc private func clicked() { if !ScreenMouse.captured { click(at) } }   // locked, ScreenMouse has the click already
    fileprivate func tapped() { click(at) }
    fileprivate func scroll(by d: CGPoint) { scroll(at, d) }

    // x, y and dx, dy are CSS pixels of the page.
    static let clickScript = """
    const e = document.elementFromPoint(x, y)
    if (!e) return
    const send = (C, type, buttons) => e.dispatchEvent(new C(type, { bubbles: true, cancelable: true, composed: true, view: window,
      clientX: x, clientY: y, button: 0, buttons, detail: 1, pointerId: 1, pointerType: 'mouse', isPrimary: true }))
    send(PointerEvent, 'pointerdown', 1)
    if (send(MouseEvent, 'mousedown', 1)) e.closest('a[href], button, input, select, textarea, [tabindex]')?.focus()
    send(PointerEvent, 'pointerup', 0)
    send(MouseEvent, 'mouseup', 0)
    send(MouseEvent, 'click', 0)
    """
    // A key of the on-screen keyboard, for the page's focused field; Return, Tab and the arrows also as key events.
    static let keyScript = """
    const e = document.activeElement || document.body, name = { '\\r': 'Enter', '\\t': 'Tab', '\\u007f': 'Backspace', '\\u001b': 'Escape', '\\uf728': 'Delete',
      '\\uf700': 'ArrowUp', '\\uf701': 'ArrowDown', '\\uf702': 'ArrowLeft', '\\uf703': 'ArrowRight' }[c] || c
    const send = (type) => e.dispatchEvent(new KeyboardEvent(type, { key: name, bubbles: true, cancelable: true, composed: true }))
    if (send('keydown')) {
      if (name === 'Backspace') document.execCommand('delete')
      else if (name === 'Delete') document.execCommand('forwardDelete')
      else if (name === 'Enter' && e.tagName === 'INPUT') e.form?.requestSubmit()
      else if (name === 'Enter') e.tagName === 'TEXTAREA' ? document.execCommand('insertText', false, '\\n') : e.click()
      else if (name === 'Tab') {
        const all = [...document.querySelectorAll('a[href], button, input, select, textarea, [tabindex]:not([tabindex="-1"])')].filter((x) => !x.disabled && x.offsetParent)
        all[(all.indexOf(e) + 1) % all.length]?.focus()
      } else if (name.length === 1) document.execCommand('insertText', false, c)
    }
    send('keyup')
    """
    static let scrollScript = """
    let e = document.elementFromPoint(x, y)
    const can = (e, size, room, way) => e[room] > e[size] + 1 && /auto|scroll/.test(getComputedStyle(e)[way])
    const across = Math.abs(dx) > Math.abs(dy)
    while (e && !(across ? can(e, 'clientWidth', 'scrollWidth', 'overflowX') : can(e, 'clientHeight', 'scrollHeight', 'overflowY'))) e = e.parentElement
    ;(e || document.scrollingElement)?.scrollBy({ left: across ? dx : 0, top: across ? 0 : dy, behavior: 'instant' })
    """
}

private struct HeroicInput: ScreenInput {
    weak var pad: HeroicTrackpad?
    func move(_ dx: CGFloat, _ dy: CGFloat) { if let pad { pad.put(CGPoint(x: pad.at.x + dx, y: pad.at.y + dy)) } }
    func button(_ n: Int, _ down: Bool) { if n == 0, !down { pad?.tapped() } }
    func scroll(_ dx: CGFloat, _ dy: CGFloat) { pad?.scroll(by: CGPoint(x: -dx, y: -dy)) }
    func key(_ hid: Int, _ character: String, _ down: Bool) { if down, !character.isEmpty { pad?.key(character) } }
    func takeKeys() { pad?.window?.makeKey(); pad?.becomeFirstResponder() }
}

// WebKit gives pads and focus only to a web view in the key window, and a TV's or monitor's never is: while Heroic is there its
// page gets the pads from here, and believes that it has the focus. Before the page's own scripts, for each page.
@MainActor
final class HeroicPads {
    static let script = """
    (() => {
      const real = navigator.getGamepads.bind(navigator), focus = document.hasFocus.bind(document)
      let pads = null
      navigator.getGamepads = () => pads ?? real()
      document.hasFocus = () => pads !== null || focus()
      window.__macshackPads = (list) => {
        const had = navigator.getGamepads().filter(Boolean)
        pads = list && list.map((p, index) => ({ ...p, index, connected: true, mapping: 'standard', timestamp: performance.now(),
          buttons: p.buttons.map((value) => ({ value, pressed: value > 0.5, touched: value > 0 })) }))
        const has = navigator.getGamepads().filter(Boolean)
        const tell = (type, gamepad) => window.dispatchEvent(Object.assign(new Event(type), { gamepad }))
        for (const p of has.slice(had.length)) tell('gamepadconnected', p)
        for (const p of had.slice(has.length)) tell('gamepaddisconnected', p)
      }
    })()
    """
    private var timer: Timer?, last = ""
    private weak var web: WKWebView?

    func start(_ web: WKWebView) {
        self.web = web
        last = ""
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func again() { last = "" }   // a new page knows no pads
    func stop() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        web?.evaluateJavaScript("window.__macshackPads?.(null)")
    }
    private func poll() {
        let list = Self.json(GCController.controllers().compactMap { c in c.extendedGamepad.map { (c.vendorName ?? "Controller", $0) } })
        guard list != last else { return }
        last = list
        web?.evaluateJavaScript("window.__macshackPads?.(\(list))")
    }
    // The Gamepad API's standard layout, named as WebKit names them.
    private static func json(_ pads: [(String, GCExtendedGamepad)]) -> String {
        let list = pads.map { name, p -> [String: Any] in
            let buttons: [GCControllerButtonInput?] = [p.buttonA, p.buttonB, p.buttonX, p.buttonY, p.leftShoulder, p.rightShoulder, p.leftTrigger, p.rightTrigger,
                p.buttonOptions, p.buttonMenu, p.leftThumbstickButton, p.rightThumbstickButton, p.dpad.up, p.dpad.down, p.dpad.left, p.dpad.right, p.buttonHome]
            let axes = [p.leftThumbstick.xAxis.value, -p.leftThumbstick.yAxis.value, p.rightThumbstick.xAxis.value, -p.rightThumbstick.yAxis.value]
            func short(_ v: Float) -> Double { (Double(v) * 100).rounded() / 100 }
            return ["id": "\(name) Extended Gamepad", "buttons": buttons.map { short($0?.value ?? 0) }, "axes": axes.map(short)]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: list, options: .sortedKeys) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
