import GameController
import UIKit
import WebKit

// Heroic on a TV or monitor (play/PlayDisplay.m): that screen takes no input, so the device is its trackpad, with a pointer
// drawn there, and the pads reach the page from here.
// ponytail: clicks and scrolls are the page's own events, so no hovering, no dragging and nothing inside another site's frame
// (a sign-in's captcha); typing needs Heroic on the device, which the button here gives.
final class HeroicTrackpad: UIView, UIPointerInteractionDelegate {
    let pointer = UIImageView(image: UIImage(systemName: "cursorarrow", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .bold)))
    private let click: (CGPoint) -> Void, scroll: (CGPoint, CGPoint) -> Void

    init(here: @escaping () -> Void, click: @escaping (CGPoint) -> Void, scroll: @escaping (CGPoint, CGPoint) -> Void) {
        self.click = click
        self.scroll = scroll
        super.init(frame: .zero)
        backgroundColor = .black
        pointer.tintColor = .white
        pointer.layer.shadowOpacity = 1
        pointer.layer.shadowRadius = 2
        pointer.layer.shadowOffset = .zero
        let text = UILabel()
        text.text = "Heroic is on the connected screen.\nSlide a finger or use a trackpad to move the pointer, tap to click, scroll with two fingers.\nTo type or sign in, use Heroic here."
        text.numberOfLines = 0
        text.textAlignment = .center
        text.textColor = .gray
        text.font = .systemFont(ofSize: 17, weight: .medium)
        let button = UIButton(configuration: .gray(), primaryAction: UIAction(title: "Use Heroic Here") { _ in here() })
        button.isPointerInteractionEnabled = true   // the device's own pointer shows over it
        let stack = UIStackView(arrangedSubviews: [text, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor), stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48)
        ])
        let move = UIPanGestureRecognizer(target: self, action: #selector(moved))
        move.maximumNumberOfTouches = 1
        move.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        let two = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
        two.minimumNumberOfTouches = 2
        // A real trackpad or mouse: its pointer's place here is the arrow's place there, and only that one shows.
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
        wheel.allowedScrollTypesMask = .all
        wheel.allowedTouchTypes = []
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered))
        for g in [move, two, wheel, hover, UITapGestureRecognizer(target: self, action: #selector(tapped))] { addGestureRecognizer(g) }
        addInteraction(UIPointerInteraction(delegate: self))
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    // The arrow's tip, in the web view's points.
    private(set) var at = CGPoint.zero
    func put(_ p: CGPoint) {
        guard let area = pointer.superview?.bounds else { return }
        at = CGPoint(x: min(max(p.x, 0), area.width - 1), y: min(max(p.y, 0), area.height - 1))
        pointer.frame.origin = CGPoint(x: at.x - pointer.bounds.width * 0.2, y: at.y - pointer.bounds.height * 0.1)
    }
    // A finger across the device takes the pointer across the screen.
    private var gain: CGFloat { (pointer.superview?.bounds.width ?? 0) / max(bounds.width, 1) }

    @objc private func moved(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        put(CGPoint(x: at.x + t.x * gain, y: at.y + t.y * gain))
    }
    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard g.state == .began || g.state == .changed, let area = pointer.superview?.bounds, bounds.width > 0 else { return }
        let p = g.location(in: self)
        put(CGPoint(x: p.x / bounds.width * area.width, y: p.y / bounds.height * area.height))
    }
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? { .hidden() }
    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        scroll(at, CGPoint(x: -t.x * gain, y: -t.y * gain))
    }
    @objc private func tapped() { click(at) }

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
    static let scrollScript = """
    let e = document.elementFromPoint(x, y)
    const can = (e, size, room, way) => e[room] > e[size] + 1 && /auto|scroll/.test(getComputedStyle(e)[way])
    const across = Math.abs(dx) > Math.abs(dy)
    while (e && !(across ? can(e, 'clientWidth', 'scrollWidth', 'overflowX') : can(e, 'clientHeight', 'scrollHeight', 'overflowY'))) e = e.parentElement
    ;(e || document.scrollingElement)?.scrollBy({ left: across ? dx : 0, top: across ? 0 : dy, behavior: 'instant' })
    """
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
