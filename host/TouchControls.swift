import UIKit

// Where the in-game menu opens: the island on an iPhone, the side edge's middle on an iPad (hints in Settings and on
// Play's splash).
enum MenuSpot {
    static var text: String { UIDevice.current.userInterfaceIdiom == .pad ? "the middle of the screen's side edge" : "the Dynamic Island" }
}

// A layout of the on-screen controls, a controller's or one of keys, and all that the player made: one file in the App Group for both apps.
struct PadLayout: Codable, Equatable {
    struct Spot: Codable, Equatable { var x: Double?, y: Double?, size = 1.0 }   // the centre, in fractions of the view; none: only resized
    var name: String
    var keys: [Int]?     // Keys' ids: these, and no controller
    var sticks: [Int]?   // those of its crosses that are drawn and held as a joystick
    var wide: [String: Spot] = [:], tall: [String: Spot] = [:]   // by TouchControlsView.Part; one that is missing is where MacShack has it
    mutating func remove(key id: Int) {     // all of it: added again, it is as MacShack has it
        keys?.removeAll { $0 == id }; sticks?.removeAll { $0 == id }
        let part = "key\(id)"
        wide[part] = nil; tall[part] = nil
    }
    static let pad = PadLayout(name: "Controller Default"), keyboard = PadLayout(name: "Keyboard Default", keys: Keys.starter)
}
@MainActor
enum PadLayouts {
    struct All: Codable, Equatable {
        var saved: [PadLayout] = [], picked: String?   // nil: MacShack's own controller
        var games: [String: String]?    // what a game was given in its menu, by the game's name
        var every: [PadLayout] { [.pad, .keyboard] + saved }
        func layout(for game: String?) -> PadLayout {
            let name = game.flatMap { games?[$0] } ?? picked
            return every.first { $0.name == name } ?? (name == "MacShack Keys" ? .keyboard : .pad)   // its name until 2026-12-27
        }
        mutating func pick(_ name: String, for game: String?) {
            if let game { games = (games ?? [:]).merging([game: name]) { $1 } } else { picked = name }
        }
        nonisolated static func free(_ name: String, in saved: [PadLayout]) -> String {
            let name = name.trimmingCharacters(in: .whitespaces), base = name.isEmpty ? "My Layout" : name
            let taken = [PadLayout.pad.name, PadLayout.keyboard.name] + saved.map(\.name)
            return ([base] + (2...(taken.count + 2)).map { "\(base) \($0)" }).first { !taken.contains($0) }!
        }
        // Games that had it have it still.
        mutating func rename(_ old: String, _ name: String) {
            guard let i = saved.firstIndex(where: { $0.name == old }) else { return }
            let new = Self.free(name, in: saved.filter { $0.name != old })
            saved[i].name = new
            if picked == old { picked = new }
            games = games?.mapValues { $0 == old ? new : $0 }
        }
        mutating func delete(_ name: String) {
            saved.removeAll { $0.name == name }
            if picked == name { picked = nil }
            games = games?.filter { $0.value != name }
        }
    }
    static var group: URL? { didSet { reload(); _ = back } }
    // MacShack stays open behind a game in MacShack Play, where a layout can be made too.
    private static let back = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { reload() } }
    static var game: String? { didSet { changed() } }   // MacShack Play's
    private(set) static var all = All() { didSet { if all != oldValue { changed() } } }
    // Keys need something to type into: over Steam and Heroic it is always a controller.
    static var current: PadLayout { let l = all.layout(for: game); return l.keys != nil && TouchControlsView.input == nil ? .pad : l }
    static var choices: [String] { all.every.filter { $0.keys == nil || TouchControlsView.input != nil }.map(\.name) }
    static func pick(_ name: String) { reload(); var new = all; new.pick(name, for: game); keep(new) }
    static let didChange = Notification.Name("PadLayoutsDidChange")
    static func changed() { TouchControlsView.again(); NotificationCenter.default.post(name: didChange, object: nil) }
    private static var file: URL? { group?.appendingPathComponent("Controls/layouts.json") }
    static func reload() {   // the other app may have changed them
        guard let file else { return }
        if let kept = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(All.self, from: $0) }) { all = kept }
        else if !FileManager.default.fileExists(atPath: file.path) { all = All() }      // one that can't be read just now is not "none"
    }
    static func keep(_ new: All) {
        all = new
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(new).write(to: file, options: .atomic)
    }
}

// The keys of a US keyboard by USB HID usage, and past those what else a layout of keys can have.
enum Keys {
    struct Key { let hid: Int, plain: String, shifted: String, label: String, wide: CGFloat }
    private static func typed(_ plain: String, _ shifted: String, _ hids: [Int]) -> [Key] {
        zip(zip(plain, shifted), hids).map { Key(hid: $1, plain: String($0.0), shifted: String($0.1), label: String($0.0).uppercased(), wide: 1) }
    }
    private static func named(_ label: String, _ hid: Int, _ wide: CGFloat = 1, _ types: String = "") -> Key { Key(hid: hid, plain: types, shifted: types, label: label, wide: wide) }
    private static let letters = Dictionary(uniqueKeysWithValues: zip("abcdefghijklmnopqrstuvwxyz", 0x04...0x1D))
    private static func word(_ s: String) -> [Key] { typed(s, s.uppercased(), s.map { letters[$0]! }) }
    static let rows: [[Key]] = [
        [named("esc", 0x29, 1.5, "\u{1B}")] + (0..<12).map { named("F\($0 + 1)", 0x3A + $0) } + [named("del", 0x4C, 1.5, "\u{F728}")],
        typed("`1234567890-=", "~!@#$%^&*()_+", [0x35] + Array(0x1E...0x27) + [0x2D, 0x2E]) + [named("⌫", 0x2A, 2, "\u{7F}")],
        [named("tab", 0x2B, 1.5, "\t")] + word("qwertyuiop") + typed("[]", "{}", [0x2F, 0x30]) + typed("\\", "|", [0x31]),
        [named("caps", 0x39, 1.8)] + word("asdfghjkl") + typed(";'", ":\"", [0x33, 0x34]) + [named("return", 0x28, 2.2, "\r")],
        [named("shift", 0xE1, 2.3)] + word("zxcvbnm") + typed(",./", "<>?", [0x36, 0x37, 0x38]) + [named("↑", 0x52, 1, "\u{F700}"), named("shift", 0xE5, 1.7)],
        [named("ctrl", 0xE0, 1.5), named("alt", 0xE2, 1.3), named("⌘", 0xE3, 1.3), named("", 0x2C, 6.4, " "), named("ctrl", 0xE4, 1.5),
         named("←", 0x50, 1, "\u{F702}"), named("↓", 0x51, 1, "\u{F701}"), named("→", 0x4F, 1, "\u{F703}")]
    ]
    private static let all = Dictionary(uniqueKeysWithValues: rows.joined().map { ($0.hid, $0) })
    static func types(_ hid: Int, shifted: Bool) -> String { all[hid].map { shifted ? $0.shifted : $0.plain } ?? "" }

    static let left = 1001, right = 1002, mouse = 1003, wasd = 1004, arrows = 1005
    static let extras = [(wasd, "WASD Pad"), (arrows, "Arrow Pad"), (mouse, "Mouse Pad"), (left, "Left Click"), (right, "Right Click")]
    static let crosses = [wasd: [0x1A, 0x16, 0x04, 0x07], arrows: [0x52, 0x51, 0x50, 0x4F]]   // up, down, left, right
    static func label(_ id: Int) -> String {
        [left: "L click", right: "R click", mouse: "mouse", 0x2C: "space", 0x4C: "del"][id] ?? all[id]?.label ?? "?"
    }
    static func name(_ id: Int) -> String { extras.first { $0.0 == id }?.1 ?? label(id) }
    static func size(_ id: Int) -> CGSize {
        switch id {
        case wasd, arrows: CGSize(width: 144, height: 144)
        case mouse: CGSize(width: 210, height: 150)
        case 0x2C: CGSize(width: 120, height: 46)
        default: CGSize(width: label(id).count > 2 ? 66 : 48, height: 46)
        }
    }
    // Keyboard Default: where each is, sideways and upright.
    static let starter = [wasd, mouse, left, right, 0x2C, 0xE1, 0xE0, 0x08, 0x15, 0x09, 0x29, 0x2B]
    static let spots: [Int: (wide: CGPoint, tall: CGPoint)] = [
        wasd: (CGPoint(x: 0.17, y: 0.60), CGPoint(x: 0.24, y: 0.70)), mouse: (CGPoint(x: 0.66, y: 0.56), CGPoint(x: 0.71, y: 0.54)),
        left: (CGPoint(x: 0.86, y: 0.62), CGPoint(x: 0.59, y: 0.70)), right: (CGPoint(x: 0.86, y: 0.44), CGPoint(x: 0.82, y: 0.70)),
        0x2C: (CGPoint(x: 0.32, y: 0.92), CGPoint(x: 0.66, y: 0.88)), 0xE1: (CGPoint(x: 0.07, y: 0.92), CGPoint(x: 0.12, y: 0.88)),
        0xE0: (CGPoint(x: 0.17, y: 0.92), CGPoint(x: 0.32, y: 0.88)), 0x08: (CGPoint(x: 0.76, y: 0.88), CGPoint(x: 0.58, y: 0.79)),
        0x15: (CGPoint(x: 0.84, y: 0.88), CGPoint(x: 0.74, y: 0.79)), 0x09: (CGPoint(x: 0.92, y: 0.88), CGPoint(x: 0.90, y: 0.79)),
        0x29: (CGPoint(x: 0.06, y: 0.09), CGPoint(x: 0.12, y: 0.36)), 0x2B: (CGPoint(x: 0.15, y: 0.09), CGPoint(x: 0.32, y: 0.36)),
    ]
}
// What keys and the mouse go to: a ScreenInput (play/ScreenControls.swift).
struct KeyInput {
    var key: (Int, String, Bool) -> Void, button: (Int, Bool) -> Void, move: (CGFloat, CGFloat) -> Void
}

// The on-screen controller: a full Xbox layout over Steam (GameOverlay) or the running game (PlayOverlay, MacShackPlay.m).
// Every touch owns one control: a stick keeps its touch past the ring, a touch on the face buttons slides between
// them, any other button stays held until its touch lifts. A phone ticks under them. The whole pad is recomputed from the live touches on every
// event and handed to ShackTouchPad (which drops unchanged values), so no press can stick. A finger beside the controls does
// nothing (it clicked in the game), unless `letsTouchesBy`; a real mouse's or trackpad's events always go by.
// Where they are: MacShack's own layout, one for a phone held upright, or the player's (PadLayout, play/ControlsEditor.swift).
// A layout with keys has those instead: held as long as the finger is on them, two crosses of four that a thumb slides over, and a
// pad that moves the mouse by, whose tap is a click. The controller stays at rest then.
final class TouchControlsView: UIView {
    private enum Hold { case button(ShackPadButton), face, stick(Int), dpad, key(Int) }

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
    struct Part: Hashable {
        let rawValue: String
        init(_ name: String) { rawValue = name }
        init(key: Int) { rawValue = "key\(key)" }
        static let LT = Part("LT"), LB = Part("LB"), view = Part("view"), guide = Part("guide"), menu = Part("menu"), RB = Part("RB"), RT = Part("RT")
        static let left = Part("left"), L3 = Part("L3"), right = Part("right"), R3 = Part("R3"), dpad = Part("dpad"), faces = Part("faces")
        var key: Int? { rawValue.hasPrefix("key") ? Int(rawValue.dropFirst(3)) : nil }
        var label: String {
            key.map(Keys.name) ?? ["view": "View", "guide": "STEAM", "menu": "Menu", "left": "Left stick", "right": "Right stick", "dpad": "D-pad", "faces": "A B X Y"][rawValue] ?? rawValue
        }
    }
    private static let partOf: [ShackPadButton: Part] = [.LT: .LT, .LB: .LB, .view: .view, .guide: .guide, .menu: .menu, .RB: .RB, .RT: .RT, .L3: .L3, .R3: .R3]
    var draft: PadLayout? { didSet { if draft != oldValue { setNeedsLayout() } } }   // the editor's
    private var layout: PadLayout { draft ?? PadLayouts.current }
    private func spot(_ p: Part) -> PadLayout.Spot? { (tall ? layout.tall : layout.wide)[p.rawValue] }
    // Set by MacShack Play for its game; and whether that has keys instead of the controller now.
    static var input: KeyInput? { didSet { PadLayouts.changed() } }
    @objc static var isKeys: Bool { PadLayouts.current.keys != nil }
    private func size(_ p: Part) -> CGFloat {
        if let s = spot(p) { return s.size }
        return p == .L3 ? size(.left) : p == .R3 ? size(.right) : 1
    }
    private static func own(_ p: Part, tall: Bool) -> CGPoint {   // L3 and R3 sit on their sticks (centre)
        switch p {
        case _ where p.key != nil: Keys.spots[p.key!].map { tall ? $0.tall : $0.wide } ?? CGPoint(x: 0.5, y: tall ? 0.45 : 0.3)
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
        case _ where p.key != nil: Keys.size(p.key!)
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
        case .key(let id): Part(key: id)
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
    // Each control on the device's screen now, for what must not cover them (play/AchievementOverlay.swift).
    static var shownControls: [CGRect] {
        live.allObjects.filter { $0.window != nil && !$0.isHidden && $0.alpha > 0 }.flatMap { v in v.subviews.filter { !$0.isHidden }.map { v.convert($0.frame, to: nil) } }
    }
    // The editor is over the game (LayoutEditor): its own controls are seen there.
    static var isEditing = false { didSet { for v in live.allObjects where v.draft == nil { v.alpha = isEditing ? 0 : 1; if isEditing { v.letGo() } }; NotificationCenter.default.post(name: editing, object: isEditing) } }
    static let editing = Notification.Name("LayoutEditorShown")     // PlayInput.m: the keyboard is the editor's meanwhile

    private var holds: [AnyHashable: (hold: Hold, at: CGPoint)] = [:]
    private var keys: [Int: [Glyph]] = [:], down = Set<Int>()    // the layout's keys as drawn, a cross's four; and those the game was told of
    private var levers = Set<Int>()   // of keys: a cross as a joystick, its ring and knob
    private var travel: [AnyHashable: (since: Double, far: CGFloat)] = [:]   // on the mouse pad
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
        showKeys()
        for (b, p) in Self.partOf { glyphs[b]?.scale = size(p); glyphs[b]?.center = centre(p) }
        let isPad = layout.keys == nil
        for g in Array(glyphs.values) + rings + knobs + arms { g.isHidden = !isPad }
        glyphs[.guide]?.isHidden = !isPad || (Self.steamAction == nil && !Self.steamIsGuide && draft == nil)
        for (b, v, _, _) in Self.faces { glyphs[b]?.scale = size(.faces); glyphs[b]?.center = faceCentre(v) }
        for i in Self.sticks.indices {
            rings[i].scale = size(i == 0 ? .left : .right); knobs[i].scale = rings[i].scale
            rings[i].center = stickCentre(i)
        }
        let d = dpadCentre, step = Self.dpadSize * size(.dpad) / 3
        for (arm, v) in zip(arms, Self.armDirections) { arm.scale = size(.dpad); arm.center = CGPoint(x: d.x + v.dx * step, y: d.y + v.dy * step) }
        sync()
    }

    private func showKeys() {
        let want = layout.keys ?? []
        let sticks = Set(layout.sticks ?? []).intersection(want)
        if Set(want) != Set(keys.keys) || sticks != levers {
            levers = sticks
            holds = [:]; travel = [:]
            for g in keys.values.joined() { g.removeFromSuperview() }
            keys = Dictionary(uniqueKeysWithValues: Set(want).map { id in
                let size = Keys.size(id)
                if sticks.contains(id) {
                    return (id, [add(Glyph(size: size, label: "")), add(Glyph(size: CGSize(width: size.width / 2, height: size.height / 2), label: id == Keys.wasd ? "WASD" : "arrow.up.and.down.and.arrow.left.and.right"))])
                }
                guard let four = Keys.crosses[id] else { return (id, [add(Glyph(size: size, label: Keys.label(id), round: false))]) }
                return (id, four.map { add(Glyph(size: CGSize(width: size.width / 3, height: size.height / 3), label: Keys.label($0), round: false)) })
            })
            if let pad = keys[Keys.mouse]?.first { sendSubviewToBack(pad) }   // the others can lie on it
        }
        for (id, drawn) in keys {
            let p = Part(key: id), c = centre(p), k = size(p), step = Keys.size(id).width * k / 3
            for (g, v) in zip(drawn, drawn.count < 4 ? [.zero, .zero] : Self.armDirections) { g.scale = k; g.center = CGPoint(x: c.x + v.dx * step, y: c.y + v.dy * step) }
        }
    }

    // The control a new touch at p takes: small buttons first, then the face group, the d-pad and the sticks.
    private func control(at p: CGPoint) -> Hold? {
        if layout.keys != nil {   // the nearest one's; the mouse pad under all
            let hit = keys.keys.filter { frame(of: Part(key: $0)).insetBy(dx: -6, dy: -6).contains(p) }
            return hit.min { a, b in a == Keys.mouse ? false : b == Keys.mouse ? true : p.distance(to: centre(Part(key: a))) < p.distance(to: centre(Part(key: b))) }.map { .key($0) }
        }
        let isFace = Set(Self.faces.map(\.0))
        if let b = glyphs.first(where: { !isFace.contains($0.key) && !$0.value.isHidden && $0.value.frame.insetBy(dx: -10, dy: -10).contains(p) })?.key { return .button(b) }
        if p.distance(to: faceCentre) <= (Self.faceSpacing + Self.faceSize / 2) * size(.faces) + 12 { return .face }
        if p.distance(to: dpadCentre) <= Self.dpadSize * size(.dpad) / 2 + 12 { return .dpad }
        if let i = Self.sticks.indices.first(where: { p.distance(to: stickCentre($0)) <= radius($0) * 1.4 }) { return .stick(i) }
        return nil
    }
    // A Windows game on the device has no menu to put the controls away with: there a finger beside them stays its mouse, and beside keys
    // it is everywhere.
    @objc var letsTouchesBy = false
    override func point(inside p: CGPoint, with event: UIEvent?) -> Bool {
        control(at: p) != nil || (!letsTouchesBy && layout.keys == nil && bounds.contains(p) && !Self.isPointer(event))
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
    private func dpadValue(_ p: CGPoint, _ part: Part = .dpad) -> CGVector {
        let c = centre(part), dx = p.x - c.x, dy = c.y - p.y, len = (dx * dx + dy * dy).squareRoot()
        guard len > extent(part).width * 0.12 else { return .zero }
        func axis(_ v: CGFloat) -> CGFloat { abs(v / len) > 0.38 ? (v > 0 ? 1 : -1) : 0 }
        return CGVector(dx: axis(dx), dy: axis(dy))
    }

    // Touch entry points (UIKit's touches, and the simulator check).
    func begin(_ key: AnyHashable, at p: CGPoint, _ time: Double = 0) {
        if let h = control(at: p) {
            holds[key] = (h, p)
            if case .button(.guide) = h { Self.steamAction?() }
            if case .key(Keys.mouse) = h { travel[key] = (time, 0) }
        }
        sync()
    }
    func move(_ key: AnyHashable, to p: CGPoint) {
        if let was = holds[key]?.at, travel[key] != nil {
            let step = p.distance(to: was)
            travel[key]!.far += step
            Self.input?.move((p.x - was.x) * Self.gain(step), (p.y - was.y) * Self.gain(step))
        }
        holds[key]?.at = p
        sync()
    }
    // Slow is exact, fast goes further (ScreenMouse.gain).
    private static func gain(_ step: CGFloat) -> CGFloat { min(0.9 + step / 12, 2.4) }
    func end(_ key: AnyHashable, _ time: Double = .infinity) {
        if let t = travel.removeValue(forKey: key), t.far < 8, time - t.since < 0.3, !down.contains(Keys.left), let input = Self.input {
            input.button(0, true)   // long enough for a game that looks once a frame
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { input.button(0, false) }
        }
        holds[key] = nil
        sync()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { begin(ObjectIdentifier(t), at: t.location(in: self), t.timestamp) } }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { move(ObjectIdentifier(t), to: t.location(in: self)) } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t), t.timestamp) } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { end(ObjectIdentifier(t)) } }
    override var isHidden: Bool { didSet { if isHidden, !oldValue { letGo() } } }   // hidden (panel open): nothing stays pressed
    override func willMove(toWindow window: UIWindow?) { if window == nil { letGo() } }
    private func letGo() { holds = [:]; travel = [:]; sync() }

    // The keys that went down and up since the last time: a modifier first down and last up, so "A" is Shift and a.
    private func type(_ now: Set<Int>) {
        for (id, drawn) in keys where !levers.contains(id) {
            for (hid, g) in zip(Keys.crosses[id] ?? [id], drawn) { g.pressed = now.contains(hid) }
        }
        let new = now.subtracting(down), gone = down.subtracting(now)
        guard !new.isEmpty || !gone.isEmpty else { return }
        let shifted = [now, down].contains { $0.contains(0xE1) || $0.contains(0xE5) }
        down = now
        guard let input = Self.input else { return }
        func tell(_ id: Int, _ on: Bool) {
            switch id {
            case Keys.mouse: break
            case Keys.left, Keys.right: input.button(id - Keys.left, on)
            default: input.key(id, Keys.types(id, shifted: shifted), on)
            }
        }
        let modifier = { (id: Int) in (0xE0...0xE7).contains(id) }
        for id in new.filter(modifier) + new.filter({ !modifier($0) }) { tell(id, true) }
        for id in gone.filter({ !modifier($0) }) + gone.filter(modifier) { tell(id, false) }
    }

    // The pad from the live touches, sent whole, and drawn.
    private func sync() {
        ShackTouchPadSetTouching(!holds.isEmpty)
        var taken = Set<Int>()   // of feel: buttons, 100 on the d-pad's arms, 200 on the sticks, 1000 on the keys
        var now = Set<Int>(), knob: [Int: CGPoint] = [:]
        var pressed = Set<ShackPadButton>(), sticks = [CGVector.zero, .zero], dpad = CGVector.zero
        for (hold, p) in holds.values {
            switch hold {
            case .button(let b): pressed.insert(b)
            case .face: if let b = faceButton(at: p) { pressed.insert(b) }
            case .stick(let i): sticks[i] = stickValue(i, p); taken.insert(200 + i)
            case .dpad: dpad = dpadValue(p)
            case .key(let id):
                guard let four = Keys.crosses[id] else { now.insert(id); continue }
                let v = dpadValue(p, Part(key: id))
                knob[id] = p
                for (hid, on) in zip(four, [v.dy > 0, v.dy < 0, v.dx < 0, v.dx > 0]) where on { now.insert(hid) }
            }
        }
        type(now)
        for id in levers {
            let part = Part(key: id), c = centre(part), r = extent(part).width / 2, p = knob[id] ?? c, k = min(1, r / max(p.distance(to: c), 1))
            keys[id]?.last?.center = CGPoint(x: c.x + (p.x - c.x) * k, y: c.y + (p.y - c.y) * k)
            keys[id]?.last?.pressed = Keys.crosses[id]!.contains { now.contains($0) }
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
        for id in now where id != Keys.mouse { taken.insert(1000 + id) }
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
            let text = UILabel(frame: round ? bounds.insetBy(dx: side * 0.12, dy: 0) : bounds)
            text.text = label
            text.textAlignment = .center
            text.font = .systemFont(ofSize: min(side * 0.42, 24), weight: .bold)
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
