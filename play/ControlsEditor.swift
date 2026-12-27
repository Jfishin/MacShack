import SwiftUI
import UIKit

// The on-screen controls' layouts, a controller's or keys': drag a control, set its size, add and remove keys, keep as many layouts as
// you like. Every change is kept at once, for both apps (PadLayouts); MacShack's own two stay as they are, a change to one starts a new
// one. During a game it is about that game's.
struct ControlsEditor: View {
    private let over: (() -> Void)?     // over a running game, seen through it: what Done does there
    @Environment(\.dismiss) private var dismiss
    @State private var moved = CGSize.zero
    @State private var from = CGSize.zero
    @State private var all = PadLayouts.all
    @State private var part: TouchControlsView.Part?
    @State private var upright = false   // a phone's other layout, edited lying down
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting = false
    @State private var adding = false
    private enum Naming { case new, rename }
    init(over: (() -> Void)? = nil) { self.over = over }

    private var layout: PadLayout { all.layout(for: PadLayouts.game) }
    private var index: Int? { all.saved.firstIndex { $0.name == layout.name } }    // nil: one of MacShack's own

    var body: some View {
        GeometryReader { area in
            let held = area.size.height > area.size.width, tall = held || upright
            let canvas = ControlsCanvas(layout: layout, tall: tall, part: $part) { change($0, tall: tall, to: $1) }.ignoresSafeArea()
            if over != nil {    // each control where the game has it, and the bar can be moved out of the way
                ZStack {
                    canvas
                    VStack(spacing: 10) { rows(tall: tall); joystick }
                        .buttonStyle(.bordered)
                        .padding(16)
                        .background(.ultraThinMaterial, in: .rect(cornerRadius: 22))
                        .offset(moved)
                        .gesture(DragGesture(coordinateSpace: .global).onChanged { moved = CGSize(width: from.width + $0.translation.width, height: from.height + $0.translation.height) }.onEnded { _ in
                            moved.width = min(max(moved.width, -area.size.width / 2), area.size.width / 2)     // part of it stays in reach
                            moved.height = min(max(moved.height, -area.size.height / 2 + 40), area.size.height / 2 - 40)
                            from = moved
                        })
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: area.size) { moved = .zero; from = .zero }    // turned, or the monitor is gone: Done must be on the screen
            } else {
                VStack(spacing: 6) {
                    bar(tall: tall, held: held)
                    canvas.overlay(alignment: .top) { joystick.buttonStyle(.bordered).padding(.top, 6) }
                }
            }
        }
        .background(Color.black.opacity(over == nil || PlayDisplayView() != nil ? 1 : 0.35).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .onAppear { PadLayouts.reload(); all = PadLayouts.all }
        .alert(naming == .rename ? "Rename Layout" : "New Layout", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) { what in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { what == .new ? add(name) : all.rename(layout.name, name); keep() }
        }
        .alert("Delete “\(layout.name)”?", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { all.delete(layout.name); part = nil; keep() }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                KeyChooser { id in adding = false; edit { if !$0.keys!.contains(id) { $0.keys!.append(id) } }; part = .init(key: id) }
                    .padding(8).frame(maxHeight: 340)
                    .navigationTitle("Tap a Key").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Cancel") { adding = false } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func bar(tall: Bool, held: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { presets; if layout.keys != nil { keys }; size(tall: tall); reset(tall: tall); if !held { turn }; done }
            VStack(spacing: 6) { rows(tall: tall) }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
    @ViewBuilder private func rows(tall: Bool) -> some View {
        HStack(spacing: 14) { presets; reset(tall: tall); done }
        HStack(spacing: 14) { if layout.keys != nil { keys }; size(tall: tall) }
    }
    // W A S D and the arrows, once picked
    @ViewBuilder private var joystick: some View {
        if let id = part?.key, Keys.crosses[id] != nil {
            let is_ = layout.sticks?.contains(id) == true
            Button(is_ ? "Use as Keys" : "Use as Joystick", systemImage: is_ ? "dpad" : "l.joystick") {
                edit { $0.sticks = is_ ? $0.sticks?.filter { $0 != id } : ($0.sticks ?? []) + [id] }
            }
        }
    }
    private var presets: some View {
        Menu {
            Picker("Layout", selection: Binding { layout.name } set: { all.pick($0, for: PadLayouts.game); part = nil; keep() }) {
                ForEach(all.every, id: \.name) { Label($0.name, systemImage: $0.symbol).tag($0.name) }
            }
            Divider()
            Button("Save as New…", systemImage: "plus") { name = PadLayouts.All.free(layout.fresh, in: all.saved); naming = .new }
            if index != nil {
                Button("Rename…", systemImage: "pencil") { name = layout.name; naming = .rename }
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = true }
            }
        } label: { Label(layout.name, systemImage: layout.symbol).lineLimit(1).frame(maxWidth: 200).fixedSize(horizontal: true, vertical: false) }
    }
    private var keys: some View {
        Menu("Keys", systemImage: "plus") {
            Button("Add a Key…", systemImage: "keyboard") { adding = true }
            ForEach(Keys.extras.filter { !(layout.keys ?? []).contains($0.0) }, id: \.0) { id, name in
                Button("Add \(name)") { edit { $0.keys!.append(id) }; part = .init(key: id) }
            }
        }
        .fixedSize()
    }
    private func size(tall: Bool) -> some View {
        HStack(spacing: 8) {
            Text(part?.label ?? "Tap or drag a control").font(.footnote).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.trailing).frame(width: layout.keys == nil ? 140 : 80, alignment: .trailing)
            Slider(value: Binding { part.map { spots(tall)[$0.rawValue]?.size ?? 1 } ?? 1 } set: { new in
                if let part { edit(tall) { $0[part.rawValue, default: PadLayout.Spot()].size = new } }
            }, in: 0.6...1.8).frame(minWidth: 90, idealWidth: 150, maxWidth: 150).disabled(part == nil)
            if layout.keys != nil {     // the key with the yellow ring; a controller keeps all of its buttons
                Button(part.map { "Delete \($0.label)" } ?? "Delete Key", systemImage: "trash", role: .destructive) {
                    if let id = part?.key { edit { $0.remove(key: id) }; part = nil }
                }
                .labelStyle(.iconOnly).tint(.red).disabled(part?.key == nil)
            }
        }
    }
    private func reset(tall: Bool) -> some View {
        Menu("Reset") {
            if let part { Button("Reset \(part.label)") { edit(tall) { $0[part.rawValue] = nil } } }
            Button("Reset All") { edit(tall) { $0 = [:] } }
        }
        .disabled(spots(tall).isEmpty)
    }
    @ViewBuilder private var turn: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            Button(upright ? "Upright" : "Sideways", systemImage: upright ? "iphone" : "iphone.landscape") { upright.toggle(); part = nil }
        }
    }
    private var done: some View { Button("Done") { if let over { over() } else { dismiss() } }.buttonStyle(.borderedProminent) }

    private func spots(_ tall: Bool) -> [String: PadLayout.Spot] { tall ? layout.tall : layout.wide }
    private func edit(_ how: (inout PadLayout) -> Void) {
        if index == nil { add(layout.fresh) }
        guard let index else { return }
        how(&all.saved[index])
        keep()
    }
    private func edit(_ tall: Bool, _ how: (inout [String: PadLayout.Spot]) -> Void) { edit { tall ? how(&$0.tall) : how(&$0.wide) } }
    private func change(_ p: TouchControlsView.Part, tall: Bool, to spot: PadLayout.Spot) { edit(tall) { $0[p.rawValue] = spot } }
    private func add(_ name: String) {
        var new = layout
        new.name = PadLayouts.All.free(name, in: all.saved)
        all.saved.append(new)
        all.pick(new.name, for: PadLayouts.game)
    }
    private func keep() { PadLayouts.keep(all) }
}

private extension PadLayout {
    var symbol: String { keys == nil ? "gamecontroller" : "keyboard" }
    var fresh: String { keys == nil ? "My Layout" : "My Keys" }
}
// The whole keyboard, to tap one.
private struct KeyChooser: UIViewRepresentable {
    let chose: (Int) -> Void
    private struct Tap: ScreenInput {
        let chose: (Int) -> Void
        func move(_ dx: CGFloat, _ dy: CGFloat) {}
        func button(_ n: Int, _ down: Bool) {}
        func scroll(_ dx: CGFloat, _ dy: CGFloat) {}
        func key(_ hid: Int, _ character: String, _ down: Bool) { if down { DispatchQueue.main.async { chose(hid) } } }
    }
    func makeUIView(context: Context) -> KeyboardSurface { KeyboardSurface(Tap(chose: chose)) }
    func updateUIView(_ v: KeyboardSurface, context: Context) {}
}

// The way to it: in both kinds of Settings, and in the controls' pointer menu while a screen is connected.
struct ControllerLayoutSection: View {
    @State private var editing = false
    @State private var all = PadLayouts.all
    var body: some View {
        Section {
            Picker("Layout", selection: Binding { all.layout(for: PadLayouts.game).name } set: { PadLayouts.pick($0); all = PadLayouts.all }) {
                ForEach(all.every, id: \.name) { Text($0.name).tag($0.name) }
            }
            Button("Edit Layouts…") { if PadLayouts.game == nil { editing = true } else { LayoutEditor.open { all = PadLayouts.all } } }
                .fullScreenCover(isPresented: $editing, onDismiss: { all = PadLayouts.all }) { ControlsEditor() }
        } header: { Text("On-screen controls") } footer: {
            Text(PadLayouts.game.map { "For “\($0)”, which keeps it." }
                 ?? "A controller or keys of your own: move, resize and keep several. This one is for every game that has none of its own; hold \(MenuSpot.text) in a game to give it one. Steam and Heroic always have a controller.")
        }
        .onAppear { PadLayouts.reload(); all = PadLayouts.all }
        .onReceive(NotificationCenter.default.publisher(for: PadLayouts.didChange)) { _ in all = PadLayouts.all }
    }
}

// The editor over a running game. In a window of its own: the controls' window is never key, and a layout's name has to be typed.
@MainActor
enum LayoutEditor {
    private static var window: UIWindow?
    private final class Controller: UIHostingController<ControlsEditor> {
        override var supportedInterfaceOrientations: UIInterfaceOrientationMask { PlayDisplayOrientations() }
        override var prefersHomeIndicatorAutoHidden: Bool { true }
        override var prefersStatusBarHidden: Bool { true }
    }
    static func open(done: @escaping () -> Void) {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.first(where: { $0.session.role == .windowApplication }) as? UIWindowScene else { return }
        let games = scene.keyWindow, w = UIWindow(windowScene: scene)
        let root = Controller(rootView: ControlsEditor {
            TouchControlsView.isEditing = false
            window?.isHidden = true
            window = nil
            games?.makeKey()
            done()
        })
        root.view.backgroundColor = .clear
        TouchControlsView.isEditing = true
        w.windowLevel = .normal + 2     // over the island menu's
        w.backgroundColor = .clear
        w.rootViewController = root
        window = w
        w.makeKeyAndVisible()
    }
}

// In the island menus: every layout at once, as plain buttons (a menu never set one there: 12-08).
struct LayoutChoices: View {
    let picked: () -> Void
    @State private var now = PadLayouts.current.name
    var body: some View {
        let names = PadLayouts.choices
        if names.count > 1 {
            ViewThatFits(in: .horizontal) {
                row(names)
                ScrollView(.horizontal, showsIndicators: false) { row(names) }
            }
        }
    }
    private func row(_ names: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(names, id: \.self) { name in
                let button = Button(name) { PadLayouts.pick(name); now = name; picked() }
                if name == now { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.glass) }
            }
        }
    }
}

// The controller itself, not playable: a finger picks and drags a control.
private struct ControlsCanvas: UIViewRepresentable {
    let layout: PadLayout, tall: Bool
    @Binding var part: TouchControlsView.Part?
    let moved: (TouchControlsView.Part, PadLayout.Spot) -> Void
    func makeUIView(context: Context) -> ControlsCanvasView { ControlsCanvasView() }
    func updateUIView(_ v: ControlsCanvasView, context: Context) {
        v.picked = { part = $0 }
        v.moved = moved
        v.tall = tall
        v.part = part
        v.pad.draft = layout
        v.setNeedsLayout()
    }
}
final class ControlsCanvasView: UIView {
    let pad = TouchControlsView()
    var tall = false, part: TouchControlsView.Part?
    var picked: (TouchControlsView.Part?) -> Void = { _ in }, moved: (TouchControlsView.Part, PadLayout.Spot) -> Void = { _, _ in }
    private let ring = UIView(), menus = [UILabel(), UILabel()]
    private var drag: (touch: UITouch, offset: CGVector)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        pad.isUserInteractionEnabled = false
        ring.isUserInteractionEnabled = false
        ring.layer.borderColor = UIColor.systemYellow.cgColor
        ring.layer.borderWidth = 2
        ring.layer.cornerRadius = 12
        for m in menus {   // the island menu's place: no control stays there
            m.text = "MENU"
            m.textAlignment = .center
            m.font = .systemFont(ofSize: 11, weight: .semibold)
            m.textColor = .darkGray
            m.layer.borderColor = UIColor.darkGray.cgColor
            m.layer.borderWidth = 1
            m.layer.cornerRadius = 10
            pad.addSubview(m)
        }
        addSubview(pad)
        pad.addSubview(ring)
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }
    override func layoutSubviews() {
        super.layoutSubviews()
        var size = bounds.size
        if tall, size.width > size.height, let w = window?.bounds.size { size = CGSize(width: min(w.width, w.height), height: max(w.width, w.height) - 100) }
        guard size.width > 0, size.height > 0 else { return }
        let k = min(1, bounds.width / size.width, (bounds.height - (size == bounds.size ? 0 : 12)) / size.height)
        pad.bounds = CGRect(origin: .zero, size: size)
        pad.transform = CGAffineTransform(scaleX: k, y: k)
        pad.center = CGPoint(x: bounds.midX, y: bounds.midY)
        pad.layer.borderColor = UIColor.darkGray.cgColor
        pad.layer.borderWidth = size == bounds.size ? 0 : 2
        pad.layer.cornerRadius = size == bounds.size ? 0 : 40
        pad.setNeedsLayout()
        pad.layoutIfNeeded()
        for (m, r) in zip(menus, TouchControlsView.menuStrips(in: pad.bounds)) { m.frame = r.insetBy(dx: 4, dy: 4); m.isHidden = tall }
        ring.isHidden = part == nil
        if let part { ring.frame = pad.frame(of: part).insetBy(dx: -6, dy: -6) }
    }

    // UIKit's touches, and the simulator check's.
    func pick(_ p: CGPoint) -> CGVector? {
        let hit = pad.part(at: p)
        picked(hit)
        return hit.map { let c = pad.centre($0); part = $0; return CGVector(dx: c.x - p.x, dy: c.y - p.y) }
    }
    func move(to c: CGPoint) {
        guard let part else { return }
        moved(part, pad.spot(part, at: c))
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drag == nil, let t = touches.first else { return }
        drag = pick(t.location(in: pad)).map { (t, $0) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let drag, touches.contains(drag.touch) else { return }
        let p = drag.touch.location(in: pad)
        move(to: CGPoint(x: p.x + drag.offset.dx, y: p.y + drag.offset.dy))
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { if let drag, touches.contains(drag.touch) { self.drag = nil } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }
}
