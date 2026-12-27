import SwiftUI
import UIKit

// The on-screen controller's layouts: drag a control, set its size, keep as many layouts as you like. Every change is kept at once, for
// both apps (PadLayouts); MacShack's own layout stays as it is, a change to it starts a new one.
struct ControlsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var all = PadLayouts.all
    @State private var part: TouchControlsView.Part?
    @State private var upright = false   // a phone's other layout, edited lying down
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting = false
    private enum Naming { case new, rename }

    private var layout: PadLayout { all.current ?? PadLayout(name: Self.own) }
    private static let own = "MacShack"

    var body: some View {
        GeometryReader { area in
            let held = area.size.height > area.size.width, tall = held || upright
            VStack(spacing: 6) {
                bar(tall: tall, held: held)
                ControlsCanvas(layout: layout, tall: tall, part: $part) { change($0, tall: tall, to: $1) }
                    .ignoresSafeArea()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .onAppear { PadLayouts.reload(); all = PadLayouts.all }
        .alert(naming == .rename ? "Rename Layout" : "New Layout", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) { what in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { what == .new ? add(name) : all.rename(name); keep() }
        }
        .alert("Delete “\(layout.name)”?", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { all.saved.removeAll { $0.name == all.picked }; all.picked = nil; part = nil; keep() }
        }
    }

    private func bar(tall: Bool, held: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { presets; size(tall: tall); reset(tall: tall); if !held { turn }; done }
            VStack(spacing: 6) { HStack(spacing: 14) { presets; reset(tall: tall); done }; size(tall: tall) }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
    private var presets: some View {
        Menu {
            Picker("Layout", selection: Binding { all.picked } set: { all.picked = $0; part = nil; keep() }) {
                Text(Self.own).tag(String?.none)
                ForEach(all.saved, id: \.name) { Text($0.name).tag(String?.some($0.name)) }
            }
            Divider()
            Button("Save as New…", systemImage: "plus") { name = PadLayouts.All.free("My Layout", in: all.saved); naming = .new }
            if all.picked != nil {
                Button("Rename…", systemImage: "pencil") { name = layout.name; naming = .rename }
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = true }
            }
        } label: { Label(layout.name, systemImage: "gamecontroller").lineLimit(1).frame(maxWidth: 180).fixedSize(horizontal: true, vertical: false) }
    }
    private func size(tall: Bool) -> some View {
        HStack(spacing: 8) {
            Text(part?.label ?? "Tap or drag a control").font(.footnote).foregroundStyle(.secondary).lineLimit(1).frame(width: 140, alignment: .trailing)
            Slider(value: Binding { part.map { spots(tall)[$0.rawValue]?.size ?? 1 } ?? 1 } set: { new in
                if let part { edit(tall) { $0[part.rawValue, default: PadLayout.Spot()].size = new } }
            }, in: 0.6...1.8).frame(width: 150).disabled(part == nil)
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
    private var done: some View { Button("Done") { dismiss() }.buttonStyle(.borderedProminent) }

    private func spots(_ tall: Bool) -> [String: PadLayout.Spot] { tall ? layout.tall : layout.wide }
    private func edit(_ tall: Bool, _ how: (inout [String: PadLayout.Spot]) -> Void) {
        if all.current == nil { add("My Layout") }
        guard let i = all.saved.firstIndex(where: { $0.name == all.picked }) else { return }
        if tall { how(&all.saved[i].tall) } else { how(&all.saved[i].wide) }
        keep()
    }
    private func change(_ p: TouchControlsView.Part, tall: Bool, to spot: PadLayout.Spot) { edit(tall) { $0[p.rawValue] = spot } }
    private func add(_ name: String) {
        var new = layout
        new.name = PadLayouts.All.free(name, in: all.saved)
        all.saved.append(new)
        all.picked = new.name
    }
    private func keep() { PadLayouts.keep(all) }
}

// The way to it: in both kinds of Settings, and in the controls' pointer menu while a screen is connected.
struct ControllerLayoutSection: View {
    @State private var editing = false
    var body: some View {
        Section {
            Button("Edit Controller Layout…") { editing = true }
                .fullScreenCover(isPresented: $editing) { ControlsEditor() }
        } header: { Text("On-screen controller") } footer: { Text("Move and resize its buttons, and keep several layouts.") }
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
