import UIKit

// Where the in-game menu opens: the island on an iPhone, the side edge's middle on an iPad (hints in Settings and on
// Play's splash).
enum MenuSpot {
    static var text: String { UIDevice.current.userInterfaceIdiom == .pad ? "the middle of the screen's side edge" : "the Dynamic Island" }
}

// A layout of the on-screen controller that the player made, and all of them: one file in the App Group for both apps.
struct PadLayout: Codable, Equatable {
    struct Spot: Codable, Equatable { var x: Double?, y: Double?, size = 1.0 }   // the centre, in fractions of the view; none: only resized
    var name: String
    var wide: [String: Spot] = [:], tall: [String: Spot] = [:]   // by TouchControlsView.Part; one that is missing is where MacShack has it
}
@MainActor
enum PadLayouts {
    struct All: Codable, Equatable {
        var saved: [PadLayout] = [], picked: String?   // nil: MacShack's own
        var current: PadLayout? { saved.first { $0.name == picked } }
        nonisolated static func free(_ name: String, in saved: [PadLayout]) -> String {
            let name = name.trimmingCharacters(in: .whitespaces), base = name.isEmpty ? "My Layout" : name
            return ([base] + (2...(saved.count + 2)).map { "\(base) \($0)" }).first { n in !saved.contains { $0.name == n } }!
        }
        mutating func rename(_ name: String) {
            guard let i = saved.firstIndex(where: { $0.name == picked }) else { return }
            let old = saved.remove(at: i)
            var new = old
            new.name = Self.free(name, in: saved)
            saved.insert(new, at: i)
            picked = new.name
        }
    }
    static var group: URL? { didSet { reload() } }
    private(set) static var all = All() { didSet { if all != oldValue { TouchControlsView.again() } } }
    private static var file: URL? { group?.appendingPathComponent("Controls/layouts.json") }
    static func reload() {   // the other app may have changed them
        guard let file else { return }
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(All.self, from: $0) } ?? All()
    }
    static func keep(_ new: All) {
        all = new
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(new).write(to: file, options: .atomic)
    }
}

// The on-screen controller: a full Xbox layout over Steam (GameOverlay) or the running game (PlayOverlay, MacShackPlay.m).
// Every touch owns one control: a stick keeps its touch past the ring, a touch on the face buttons slides between
// them, any other button stays held until its touch lifts. A phone ticks under them. The whole pad is recomputed from the live touches on every
// event and handed to ShackTouchPad (which drops unchanged values), so no press can stick. A finger beside the controls does
// nothing (it clicked in the game), unless `letsTouchesBy`; a real mouse's or trackpad's events always go by.
// Where they are: MacShack's own layout, one for a phone held upright, or the player's (PadLayout, play/ControlsEditor.swift).
final class TouchControlsView: UIView {
    private enum Hold { case button(ShackPadButton), face, stick(Int), dpad }

    // Centres are fractions of the view, sizes points. The island strip (60 x 160 at a short edge) stays clear.
    private static let pills: [(ShackPadButton, CGPoint, CGSize, String)] = [
        (.LT, CGPoint(x: 0.06, y: 0.10), CGSize(width: 64, height: 32), "LT"),
        (.LB, CGPoint(x: 0.16, y: 0.10), CGSize(width: 64, height: 32), "LB"),
        (.view, CGPoint(x: 0.42, y: 0.10), CGSize(width: 44, height: 30), "rectangle.on.rectangle"),
        (.menu, CGPoint(x: 0.58, y: 0.10), CGSize(width: 44, height: 30), "line.3.horizontal"),
        (.guide, CGPoint(x: 0.50, y: 0.10), CGSize(width: 62, height: 30), "STEAM"),
        (.RB, CGPoint(x: 0.84, y: 0.10), CGSize(width: 64, height: 32), "RB"),
        (.RT, CGPoint(x: 0.94, y: 0.10), CGSize(width: 64, height: 32), "RT"),
    ]
    private static let faceSize: CGFloat = 50, faceSpacing: CGFloat = 50
    private static let faces: [(ShackPadButton, CGVector, String, UIColor)] = [
        (.A, CGVector(dx: 0, dy: 1), "A", .systemGreen), (.B, CGVector(dx: 1, dy: 0), "B", .systemRed),
        (.X, CGVector(dx: -1, dy: 0), "X", .systemBlue), (.Y, CGVector(dx: 0, dy: -1), "Y", .systemYellow),
    ]
    private static let sticks: [(radius: CGFloat, click: ShackPadButton, label: String)] = [(58, .L3, "L3"), (48, .R3, "R3")]
    // A phone held upright (while a TV or monitor has the picture): all within the thumbs' reach.
    private static let tallPills: [ShackPadButton: CGPoint] = [
        .LT: CGPoint(x: 0.12, y: 0.36), .view: CGPoint(x: 0.33, y: 0.36), .guide: CGPoint(x: 0.50, y: 0.36), .menu: CGPoint(x: 0.67, y: 0.36),
        .RT: CGPoint(x: 0.88, y: 0.36), .LB: CGPoint(x: 0.12, y: 0.43), .RB: CGPoint(x: 0.88, y: 0.43),
    ]
    private var tall: Bool { bounds.height > bounds.width }

    // What a layout can move (PadLayout): the face buttons and the d-pad go as one.
    enum Part: String, CaseIterable {
        case LT, LB, view, guide, menu, RB, RT, left, L3, right, R3, dpad, faces
        var label: String { ["view": "View", "guide": "STEAM", "menu": "Menu", "left": "Left stick", "right": "Right stick", "dpad": "D-pad", "faces": "A B X Y"][rawValue] ?? rawValue }
    }
    private static let partOf: [ShackPadButton: Part] = [.LT: .LT, .LB: .LB, .view: .view, .guide: .guide, .menu: .menu, .RB: .RB, .RT: .RT, .L3: .L3, .R3: .R3]
    var draft: PadLayout? { didSet { if draft != oldValue { setNeedsLayout() } } }   // the editor's
    private var layout: PadLayout? { draft ?? PadLayouts.all.current }
    private func spot(_ p: Part) -> PadLayout.Spot? { (tall ? layout?.tall : layout?.wide)?[p.rawValue] }
    private func size(_ p: Part) -> CGFloat {
        if let s = spot(p) { return s.size }
        return p == .L3 ? size(.left) : p == .R3 ? size(.right) : 1
    }
    private static func own(_ p: Part, tall: Bool) -> CGPoint {   // L3 and R3 sit on their sticks (centre)
        switch p {
        case .faces: tall ? CGPoint(x: 0.76, y: 0.61) : CGPoint(x: 0.84, y: 0.55)
        case .dpad: tall ? CGPoint(x: 0.24, y: 0.85) : CGPoint(x: 0.29, y: 0.80)
        case .left, .L3: tall ? CGPoint(x: 0.24, y: 0.61) : CGPoint(x: 0.14, y: 0.55)
        case .right, .R3: tall ? CGPoint(x: 0.72, y: 0.85) : CGPoint(x: 0.71, y: 0.80)
        default: { let b = pills.first { partOf[$0.0] == p }!; return tall ? tallPills[b.0] ?? b.1 : b.1 }()
        }
    }
    private func extent(_ p: Part) -> CGSize {
        let k = size(p)
        let s: CGSize = switch p {
        case .faces: CGSize(width: Self.faceSpacing * 2 + Self.faceSize, height: Self.faceSpacing * 2 + Self.faceSize)
        case .dpad: CGSize(width: Self.dpadSize, height: Self.dpadSize)
        case .left, .right: CGSize(width: radius(p == .left ? 0 : 1) * 2 / k, height: radius(p == .left ? 0 : 1) * 2 / k)
        case .L3, .R3: CGSize(width: Self.clickSize, height: Self.clickSize)
        default: Self.pills.first { Self.partOf[$0.0] == p }!.2
        }
        return CGSize(width: s.width * k, height: s.height * k)
    }
    func centre(_ p: Part) -> CGPoint {
        if let s = spot(p), let x = s.x, let y = s.y { return inside(p, at(CGPoint(x: x, y: y))) }
        if p == .L3 || p == .R3 {
            let stick = p == .L3 ? Part.left : .right, c = centre(stick)
            return CGPoint(x: c.x, y: c.y - extent(stick).height / 2 - extent(p).height / 2 - 8)
        }
        return at(Self.own(p, tall: tall))
    }
    // A moved one stays on the view and off the island menu's strips, whatever the screen: it could not be reached there.
    private func inside(_ p: Part, _ c: CGPoint) -> CGPoint {
        let w = extent(p).width / 2, h = extent(p).height / 2
        var x = min(max(c.x, w), max(w, bounds.width - w))
        let y = min(max(c.y, h), max(h, bounds.height - h))
        if !tall {
            let strips = Self.menuStrips(in: bounds), box = CGRect(x: x - w, y: y - h, width: w * 2, height: h * 2)
            if box.intersects(strips[0]) { x = strips[0].maxX + w } else if box.intersects(strips[1]) { x = strips[1].minX - w }
        }
        return CGPoint(x: x, y: y)
    }
    static func menuStrips(in b: CGRect) -> [CGRect] { [0, b.width - 68].map { CGRect(x: $0, y: b.midY - 110, width: 68, height: 190) } }   // the bar above may push the view down
    // For the editor.
    func part(at p: CGPoint) -> Part? {
        switch control(at: p) {
        case .button(let b): Self.partOf[b]
        case .face: .faces
        case .dpad: .dpad
        case .stick(let i): i == 0 ? .left : .right
        case nil: nil
        }
    }
    func frame(of p: Part) -> CGRect { let c = centre(p), s = extent(p); return CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height) }
    func spot(_ p: Part, at c: CGPoint) -> PadLayout.Spot {
        let c = inside(p, c)
        return PadLayout.Spot(x: c.x / max(bounds.width, 1), y: c.y / max(bounds.height, 1), size: size(p))
    }

    private var faceCentre: CGPoint { centre(.faces) }
    private var dpadCentre: CGPoint { centre(.dpad) }
    private func stickCentre(_ i: Int) -> CGPoint { centre(i == 0 ? .left : .right) }
    private func radius(_ i: Int) -> CGFloat { Self.sticks[i].radius * size(i == 0 ? .left : .right) }
    private static let dpadSize: CGFloat = 112, clickSize: CGFloat = 36
    private static let armDirections = [CGVector(dx: 0, dy: -1), CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0), CGVector(dx: 1, dy: 0)]

    // The STEAM button: Guide over Steam itself, over a game that Steam started what `steamAction` does (its menu is on
    // MacShack's screen), and not there else.
    @objc static var steamAction: (() -> Void)? { didSet { showSteam() } }
    static var steamIsGuide = false { didSet { showSteam() } }
    private static let live = NSHashTable<TouchControlsView>.weakObjects()
    private static func showSteam() { again() }
    static func again() { for v in live.allObjects { v.setNeedsLayout() } }

    private var holds: [AnyHashable: (hold: Hold, at: CGPoint)] = [:]
    private var glyphs: [ShackPadButton: Glyph] = [:]
    private var rings: [Glyph] = [], knobs: [Glyph] = [], arms: [Glyph] = []   // arms: up, down, left, right

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        for (b, _, size, label) in Self.pills { glyphs[b] = add(Glyph(size: size, label: label, round: false)) }
        for (b, _, label, tint) in Self.faces { glyphs[b] = add(Glyph(size: CGSize(width: Self.faceSize, height: Self.faceSize), label: label, tint: tint)) }
        Self.live.add(self)
        for s in Self.sticks {
            rings.append(add(Glyph(size: CGSize(width: s.radius * 2, height: s.radius * 2), label: "")))
            knobs.append(add(Glyph(size: CGSize(width: s.radius, height: s.radius), label: "")))
            glyphs[s.click] = add(Glyph(size: CGSize(width: Self.clickSize, height: Self.clickSize), label: s.label))
        }
        for dir in ["up", "down", "left", "right"] {
            arms.append(add(Glyph(size: CGSize(width: Self.dpadSize / 3, height: Self.dpadSize / 3), label: "arrowtriangle.\(dir).fill", round: false)))
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func add(_ g: Glyph) -> Glyph { addSubview(g); return g }
    private func at(_ f: CGPoint) -> CGPoint { CGPoint(x: bounds.width * f.x, y: bounds.height * f.y) }
    private func faceCentre(_ v: CGVector) -> CGPoint {
        let c = faceCentre; return CGPoint(x: c.x + v.dx * Self.faceSpacing * size(.faces), y: c.y + v.dy * Self.faceSpacing * size(.faces))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for (b, p) in Self.partOf { glyphs[b]?.scale = size(p); glyphs[b]?.center = centre(p) }
        glyphs[.guide]?.isHidden = Self.steamAction == nil && !Self.steamIsGuide && draft == nil
        for (b, v, _, _) in Self.faces { glyphs[b]?.scale = size(.faces); glyphs[b]?.center = faceCentre(v) }
        for i in Self.sticks.indices {
            rings[i].scale = size(i == 0 ? .left : .right); knobs[i].scale = rings[i].scale
            rings[i].center = stickCentre(i)
        }
        let d = dpadCentre, step = Self.dpadSize * size(.dpad) / 3
        for (arm, v) in zip(arms, Self.armDirections) { arm.scale = size(.dpad); arm.center = CGPoint(x: d.x + v.dx * step, y: d.y + v.dy * step) }
        sync()
    }

    // The control a new touch at p takes: small buttons first, then the face group, the d-pad and the sticks.
    private func control(at p: CGPoint) -> Hold? {
        let isFace = Set(Self.faces.map(\.0))
        if let b = glyphs.first(where: { !isFace.contains($0.key) && !$0.value.isHidden && $0.value.frame.insetBy(dx: -10, dy: -10).contains(p) })?.key { return .button(b) }
        if p.distance(to: faceCentre) <= (Self.faceSpacing + Self.faceSize / 2) * size(.faces) + 12 { return .face }
        if p.distance(to: dpadCentre) <= Self.dpadSize * size(.dpad) / 2 + 12 { return .dpad }
        if let i = Self.sticks.indices.first(where: { p.distance(to: stickCentre($0)) <= radius($0) * 1.4 }) { return .stick(i) }
        return nil
    }
    // A Windows game on the device has no menu to put the controls away with: there a finger beside them stays its mouse.
    @objc var letsTouchesBy = false
    override func point(inside p: CGPoint, with event: UIEvent?) -> Bool {
        control(at: p) != nil || (!letsTouchesBy && bounds.contains(p) && !Self.isPointer(event))
    }
    static func isPointer(_ e: UIEvent?) -> Bool { e.map { $0.type == .hover || $0.type == .scroll || !$0.buttonMask.isEmpty } ?? false }

    // On a phone (an iPad has no motor): a press, a slide to another button, a stick taken, and the left one crossing to up, down, left
    // or right.
    private(set) static var ticks = 0   // for the check
    private lazy var press: UIImpactFeedbackGenerator = UIImpactFeedbackGenerator(style: .medium, view: self)
    private lazy var turn: UISelectionFeedbackGenerator = UISelectionFeedbackGenerator(view: self)
    private var felt = Set<Int>(), way: Int?
    private func feel(_ down: Set<Int>, left: CGVector) {
        if !down.subtracting(felt).isEmpty { Self.ticks += 1; press.impactOccurred(); press.prepare() }
        felt = down
        let was = way
        if hypot(left.dx, left.dy) < 0.35 { way = nil } else {
            // It keeps its way until well past the diagonal: a thumb resting there would buzz.
            let a = atan2(left.dy, left.dx) / (.pi / 2)
            if let w = way, abs((a - CGFloat(w)).remainder(dividingBy: 4)) < 0.62 {} else { way = (Int(a.rounded()) + 4) % 4 }
        }
        if let way, way != was { Self.ticks += 1; turn.selectionChanged(); turn.prepare() }
    }

    private func faceButton(at p: CGPoint) -> ShackPadButton? {
        Self.faces.map { ($0.0, p.distance(to: faceCentre($0.1))) }.filter { $0.1 <= Self.faceSize * size(.faces) * 0.8 }.min { $0.1 < $1.1 }?.0
    }
    private func stickValue(_ i: Int, _ p: CGPoint) -> CGVector {
        let c = stickCentre(i), r = radius(i)
        let v = CGVector(dx: (p.x - c.x) / r, dy: (c.y - p.y) / r)   // pads report up as +y
        let len = (v.dx * v.dx + v.dy * v.dy).squareRoot()
        return len > 1 ? CGVector(dx: v.dx / len, dy: v.dy / len) : v
    }
    // Eight directions: a component counts past sin 22.5° (0.38); a small centre dead zone.
    private func dpadValue(_ p: CGPoint) -> CGVector {
        let c = dpadCentre, dx = p.x - c.x, dy = c.y - p.y, len = (dx * dx + dy * dy).squareRoot()
        guard len > Self.dpadSize * size(.dpad) * 0.12 else { return .zero }
        func axis(_ v: CGFloat) -> CGFloat { abs(v / len) > 0.38 ? (v > 0 ? 1 : -1) : 0 }
        return CGVector(dx: axis(dx), dy: axis(dy))
    }

    // Touch entry points (UIKit's touches, and the simulator check).
    func begin(_ key: AnyHashable, at p: CGPoint) {
        if let h = control(at: p) {
            holds[key] = (h, p)
            if case .button(.guide) = h { Self.steamAction?() }
        }
        sync()
    }
    func move(_ key: AnyHashable, to p: CGPoint) { holds[key]?.at = p; sync() }
    func end(_ key: AnyHashable) { holds[key] = nil; sync() }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { begin(ObjectIdentifier(t), at: t.location(in: self)) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { holds[ObjectIdentifier(t)]?.at = t.location(in: self) }
        sync()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t)) } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t)) } }
    override var isHidden: Bool { didSet { if isHidden { holds = [:]; sync() } } }   // hidden (panel open): nothing stays pressed
    override func willMove(toWindow window: UIWindow?) { if window == nil { holds = [:]; sync() } }

    // The pad from the live touches, sent whole, and drawn.
    private func sync() {
        ShackTouchPadSetTouching(!holds.isEmpty)
        var taken = Set<Int>()   // of feel: buttons, 100 on the d-pad's arms, 200 on the sticks
        var pressed = Set<ShackPadButton>(), sticks = [CGVector.zero, .zero], dpad = CGVector.zero
        for (hold, p) in holds.values {
            switch hold {
            case .button(let b): pressed.insert(b)
            case .face: if let b = faceButton(at: p) { pressed.insert(b) }
            case .stick(let i): sticks[i] = stickValue(i, p); taken.insert(200 + i)
            case .dpad: dpad = dpadValue(p)
            }
        }
        for (b, g) in glyphs { ShackTouchPadButton(b, pressed.contains(b) && (b != .guide || Self.steamAction == nil)); g.pressed = pressed.contains(b) }
        for i in sticks.indices {
            ShackTouchPadStick(i, Float(sticks[i].dx), Float(sticks[i].dy))
            let c = stickCentre(i), r = radius(i)
            knobs[i].center = CGPoint(x: c.x + sticks[i].dx * r, y: c.y - sticks[i].dy * r)
            knobs[i].pressed = sticks[i] != .zero
        }
        ShackTouchPadDpad(Float(dpad.dx), Float(dpad.dy))
        for (arm, on) in zip(arms, [dpad.dy > 0, dpad.dy < 0, dpad.dx < 0, dpad.dx > 0]) { arm.pressed = on }
        for (i, arm) in arms.enumerated() where arm.pressed { taken.insert(100 + i) }
        feel(taken.union(pressed.map { Int($0.rawValue) }), left: sticks[0])
    }
}

// One drawn control: a translucent circle or rounded pill with a letter or an SF Symbol (a name with a dot).
private final class Glyph: UIView {
    var pressed = false { didSet { if pressed != oldValue { backgroundColor = Self.fill(pressed) } } }
    private static func fill(_ on: Bool) -> UIColor { UIColor.white.withAlphaComponent(on ? 0.45 : 0.14) }

    var scale: CGFloat = 1 {
        didSet {
            guard scale != oldValue else { return }
            transform = CGAffineTransform(scaleX: scale, y: scale)
            for v in subviews { v.contentScaleFactor = traitCollection.displayScale * max(1, scale) }   // letters stay sharp
        }
    }

    init(size: CGSize, label: String, round: Bool = true, tint: UIColor = .white) {
        super.init(frame: CGRect(origin: .zero, size: size))
        isUserInteractionEnabled = false
        backgroundColor = Self.fill(false)
        let side = min(size.width, size.height)
        layer.cornerRadius = round ? side / 2 : side * 0.35
        layer.borderWidth = 1.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        if label.contains("."), let image = UIImage(systemName: label) {
            let icon = UIImageView(image: image)
            icon.tintColor = tint.withAlphaComponent(0.85)
            icon.contentMode = .scaleAspectFit
            icon.frame = bounds.insetBy(dx: side * 0.28, dy: side * 0.28)
            addSubview(icon)
        } else if !label.isEmpty {
            let text = UILabel(frame: bounds)
            text.text = label
            text.textAlignment = .center
            text.font = .systemFont(ofSize: side * 0.42, weight: .bold)
            text.textColor = tint.withAlphaComponent(0.9)
            text.adjustsFontSizeToFitWidth = true
            addSubview(text)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
}

private extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
}
