import PhotosUI
import SwiftUI
import UIKit

// The pointer on a TV or monitor: iOS keeps its own on the device, so MacShack (Steam, Heroic) and MacShack Play (games) draw one
// there. Its look is the player's, kept in the App Group for both apps.
struct PointerLook: Codable, Equatable {
    var style = Style.arrow, size = 1.0, red = 1.0, green = 1.0, blue = 1.0
    var speed = 1.0        // of the on-screen trackpad (ScreenControls.swift)
    var stays = false      // or it goes 3 s after it last moved

    enum Style: String, Codable, CaseIterable {
        case arrow, pixel, hand, crosshair, ipad, gnome, breeze, round, picture
        init(from d: Decoder) throws { self = Style(rawValue: try d.singleValueContainer().decode(String.self)) ?? .arrow }   // one that is gone
        var name: String { ["ipad": "iPad", "gnome": "Linux, GNOME", "breeze": "Linux, KDE"][rawValue] ?? rawValue.capitalized }
    }
    var color: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
    private var outline: UIColor { 0.3 * red + 0.6 * green + 0.1 * blue > 0.45 ? .black : .white }

    // `height` high; the hot spot in fractions of the image.
    func image(height: CGFloat, picture: UIImage?) -> (image: UIImage, tip: CGPoint) {
        switch style {
        case .picture:
            guard let picture, picture.size.height > 0 else { fallthrough }
            let k = height * 1.2 / max(picture.size.height, picture.size.width)
            let size = CGSize(width: picture.size.width * k, height: picture.size.height * k)
            return (Self.draw(size) { _ in picture.draw(in: CGRect(origin: .zero, size: size)) }, .zero)
        case .arrow, .gnome, .breeze, .round:
            let points: [(CGFloat, CGFloat)] = switch style {
            case .gnome: [(0, 0), (0, 0.80), (0.20, 0.63), (0.33, 0.93), (0.49, 0.86), (0.36, 0.57), (0.60, 0.55)]
            case .breeze: [(0, 0), (0, 0.90), (0.24, 0.66), (0.62, 0.62)]
            case .round: [(0.04, 0.04), (0.10, 0.80), (0.30, 0.58), (0.62, 0.52)]
            default: [(0, 0), (0, 0.84), (0.19, 0.66), (0.31, 0.95), (0.43, 0.90), (0.31, 0.62), (0.57, 0.62)]
            }
            // Linux's are dark with a light edge, until another color is picked. The round one's corners come from its own thick line.
            let linux = style == .gnome || style == .breeze, dark = linux && red + green + blue > 2.99
            let fill = dark ? UIColor(white: 0.1, alpha: 1) : color, edge = dark ? .white : outline
            let line = height * (style == .round ? 0.13 : style == .breeze ? 0.05 : 0.07), path = UIBezierPath()
            for (i, p) in points.enumerated() {
                let at = CGPoint(x: line + p.0 * height * 0.9, y: line + p.1 * height * 0.9)
                i == 0 ? path.move(to: at) : path.addLine(to: at)
            }
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = line * 2
            let size = CGSize(width: height * 0.9 * points.map(\.0).max()! + line * 2, height: height * 0.9 * points.map(\.1).max()! + line * 2)
            return (Self.draw(size) { _ in
                edge.setStroke(); path.stroke()
                fill.set()
                if style == .round { path.lineWidth = line; path.stroke() }
                path.fill()
            }, CGPoint(x: line / size.width, y: line / size.height))
        case .pixel:
            let rows = ["X", "XX", "X.X", "X..X", "X...X", "X....X", "X.....X", "X......X", "X.......X", "X........X", "X.....XXXXX", "X..X..X", "X.X X..X", "XX  X..X", "X    X..X", "     X..X", "      XX"]
            let dot = height / CGFloat(rows.count)
            return (Self.draw(CGSize(width: dot * 11, height: height)) { _ in
                for (y, row) in rows.enumerated() { for (x, c) in row.enumerated() where c != " " {
                    (c == "X" ? outline : color).setFill()
                    UIRectFill(CGRect(x: CGFloat(x) * dot, y: CGFloat(y) * dot, width: dot + 0.3, height: dot + 0.3))
                } }
            }, .zero)
        case .crosshair:
            let r = height * 0.36, c = height / 2, path = UIBezierPath()
            for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
                path.move(to: CGPoint(x: c + dx * r * 0.35, y: c + dy * r * 0.35))
                path.addLine(to: CGPoint(x: c + dx * r * 1.1, y: c + dy * r * 1.1))
            }
            path.lineCapStyle = .round
            return (Self.draw(CGSize(width: height, height: height)) { _ in
                outline.setStroke(); path.lineWidth = height * 0.17; path.stroke()
                color.set(); path.lineWidth = height * 0.08; path.stroke()
            }, CGPoint(x: 0.5, y: 0.5))
        case .ipad:   // iPadOS's own: see-through, gray until another color is picked
            let r = height * 0.3, shade = red + green + blue > 2.99 ? UIColor(white: 0.68, alpha: 1) : color
            return (Self.draw(CGSize(width: r * 2, height: r * 2)) { c in
                shade.withAlphaComponent(0.7).setFill()
                let disc = CGRect(x: 0, y: 0, width: r * 2, height: r * 2).insetBy(dx: r * 0.05, dy: r * 0.05)
                c.cgContext.fillEllipse(in: disc)
                outline.withAlphaComponent(0.45).setStroke()   // seen on its own gray too
                c.cgContext.setLineWidth(r * 0.1)
                c.cgContext.strokeEllipse(in: disc)
            }, CGPoint(x: 0.5, y: 0.5))
        case .hand:
            let at = UIImage.SymbolConfiguration(pointSize: height * 0.8, weight: .bold)
            guard let symbol = UIImage(systemName: "hand.point.up.left.fill", withConfiguration: at) else { return (UIImage(), .zero) }
            let line = height * 0.06, size = CGSize(width: symbol.size.width + line * 2, height: symbol.size.height + line * 2)
            return (Self.draw(size) { _ in
                let under = symbol.withTintColor(outline), over = symbol.withTintColor(color)
                for i in 0..<12 {
                    let a = CGFloat(i) * .pi / 6
                    under.draw(at: CGPoint(x: line + cos(a) * line, y: line + sin(a) * line))
                }
                over.draw(at: CGPoint(x: line, y: line))
            }, CGPoint(x: 0.2, y: 0.05))
        }
    }
    private static func draw(_ size: CGSize, _ paint: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
        UIGraphicsImageRenderer(size: size).image(actions: paint)
    }
}

@MainActor
@objc final class ScreenPointer: NSObject {
    // The App Group's, set by each app before a screen can come.
    @objc static var group: URL? { didSet { reload() } }
    static var look = PointerLook() { didSet { if look != oldValue { made = nil; save(); if !view.isHidden { move(to: at) } } } }
    private(set) static var picture: UIImage?
    private static let view = UIImageView()
    private static var at = CGPoint.zero, tip = CGPoint.zero, made: CGFloat?   // made: for a screen this high
    private static var loading = false
    private static var folder: URL? { group?.appendingPathComponent("Pointer", isDirectory: true) }

    static func reload() {   // the other app may have changed it
        guard let folder else { return }
        loading = true
        defer { loading = false }
        picture = UIImage(contentsOfFile: folder.appendingPathComponent("picture.png").path)
        look = (try? Data(contentsOf: folder.appendingPathComponent("look.json"))).flatMap { try? JSONDecoder().decode(PointerLook.self, from: $0) } ?? PointerLook()
        made = nil
    }
    private static func save() {
        guard !loading, let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(look).write(to: folder.appendingPathComponent("look.json"), options: .atomic)
    }
    static func use(picture data: Data) -> Bool {
        guard let folder, let full = UIImage(data: data), let small = full.preparingThumbnail(of: fit(full.size, 256)), let png = small.pngData() else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? png.write(to: folder.appendingPathComponent("picture.png"), options: .atomic)) != nil else { return false }
        picture = small
        made = nil
        look.style = .picture
        return true
    }
    private static func fit(_ s: CGSize, _ most: CGFloat) -> CGSize {
        let k = min(1, most / max(s.width, s.height, 1))
        return CGSize(width: max(1, s.width * k), height: max(1, s.height * k))
    }

    // p in the screen's view (PlayDisplayView).
    @objc static func move(to p: CGPoint) {
        guard let screen = PlayDisplayView() else { return }
        at = p
        if made != screen.bounds.height {
            made = screen.bounds.height
            let (image, tip) = look.image(height: screen.bounds.height / 30 * look.size, picture: picture)
            view.image = image
            view.bounds.size = image.size
            Self.tip = tip
        }
        if screen.subviews.last !== view { screen.addSubview(view) }
        view.frame.origin = CGPoint(x: p.x - tip.x * view.bounds.width, y: p.y - tip.y * view.bounds.height)
        view.isHidden = false
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hide), object: nil)
        if !look.stays { perform(#selector(hide), with: nil, afterDelay: 3) }
    }
    @objc static func hide() { view.isHidden = true }
    // Touch: where the finger is while it is down. No pointer, which would seem to jump back to wherever a finger lands.
    static func finger(at p: CGPoint, down: Bool) {
        guard down, let screen = PlayDisplayView() else { spot.isHidden = true; return }
        hide()
        let side = screen.bounds.height / 22
        spot.frame = CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)
        spot.layer.cornerRadius = side / 2
        spot.layer.borderWidth = side / 16
        spot.layer.borderColor = UIColor.black.withAlphaComponent(0.35).cgColor
        spot.backgroundColor = UIColor.white.withAlphaComponent(0.45)
        if screen.subviews.last !== spot { screen.addSubview(spot) }
        spot.isHidden = false
    }
    private static let spot = UIView()

    // What the device is while a screen has the picture (ScreenControls.Mode), for both apps.
    static var controls: String? {
        get { folder.flatMap { try? String(contentsOf: $0.appendingPathComponent("controls"), encoding: .utf8) } ?? picked }
        set {
            picked = newValue
            guard let folder, let newValue else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? newValue.write(to: folder.appendingPathComponent("controls"), atomically: true, encoding: .utf8)
        }
    }
    private static var picked: String?
}

// In MacShack's Settings, and from the controls on the device while a screen is connected.
struct PointerSettings: View {
    @State private var look = ScreenPointer.look
    @State private var pick: PhotosPickerItem?
    @State private var failed = false
    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 10)], spacing: 10) {
                ForEach(PointerLook.Style.allCases.filter { $0 != .picture || ScreenPointer.picture != nil }, id: \.self) { style in
                    let on = look.style == style
                    Button { look.style = style } label: {
                        Image(uiImage: preview(style)).frame(width: 58, height: 58)
                            .background(Color.gray.opacity(on ? 0.45 : 0.18), in: .rect(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(style.name)
                }
            }
            .padding(.vertical, 4)
            PhotosPicker(selection: $pick, matching: .images) { Label("Use a picture…", systemImage: "photo") }
            ColorPicker("Color", selection: Binding { Color(uiColor: look.color) } set: { new in
                var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
                UIColor(new).getRed(&r, green: &g, blue: &b, alpha: &a)
                look.red = min(max(r, 0), 1); look.green = min(max(g, 0), 1); look.blue = min(max(b, 0), 1)
            }, supportsOpacity: false)
            LabeledContent("Size") { Slider(value: $look.size, in: 0.5...3) }
            LabeledContent("Trackpad speed") { Slider(value: $look.speed, in: 0.3...3) }
            Toggle("Always visible", isOn: $look.stays)
        } header: { Text("Pointer on a TV or monitor") } footer: {
            Text(failed ? "That picture couldn't be used." : "A picture points with its top left corner. A game that draws its own cursor keeps it.")
        }
        .onAppear { ScreenPointer.reload(); look = ScreenPointer.look }
        .onChange(of: look) { ScreenPointer.look = look }
        .onChange(of: pick) {
            guard let pick else { return }
            Task {
                failed = !((try? await pick.loadTransferable(type: Data.self)).map { ScreenPointer.use(picture: $0) } ?? false)
                look = ScreenPointer.look
                self.pick = nil
            }
        }
    }
    private func preview(_ style: PointerLook.Style) -> UIImage {
        var its = look
        its.style = style
        return its.image(height: 34, picture: ScreenPointer.picture).image
    }
}
