import PhotosUI
import SwiftUI
import UIKit

// The pointer on a TV or monitor: iOS keeps its own on the device, so MacShack (Steam, Heroic) and MacShack Play (games) draw one
// there. Its look is the player's, kept in the App Group for both apps.
struct PointerLook: Codable, Equatable {
    var style = Style.arrow, size = 1.0, red = 1.0, green = 1.0, blue = 1.0
    var speed = 1.0        // of the on-screen trackpad (ScreenControls.swift)
    var stays = false      // or it goes 3 s after it last moved

    enum Style: String, Codable, CaseIterable { case arrow, pixel, hand, crosshair, ring, dot, star, paw, picture }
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
        case .arrow:
            let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 0.84), (0.19, 0.66), (0.31, 0.95), (0.43, 0.90), (0.31, 0.62), (0.57, 0.62)]
            let line = height * 0.07, path = UIBezierPath()
            for (i, p) in points.enumerated() {
                let at = CGPoint(x: line + p.0 * height * 0.9, y: line + p.1 * height * 0.9)
                i == 0 ? path.move(to: at) : path.addLine(to: at)
            }
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = line * 2
            let size = CGSize(width: height * 0.57 + line * 2, height: height)
            return (Self.draw(size) { _ in outline.setStroke(); path.stroke(); color.setFill(); path.fill() }, CGPoint(x: line / size.width, y: line / size.height))
        case .pixel:
            let rows = ["X", "XX", "X.X", "X..X", "X...X", "X....X", "X.....X", "X......X", "X.......X", "X........X", "X.....XXXXX", "X..X..X", "X.X X..X", "XX  X..X", "X    X..X", "     X..X", "      XX"]
            let dot = height / CGFloat(rows.count)
            return (Self.draw(CGSize(width: dot * 11, height: height)) { _ in
                for (y, row) in rows.enumerated() { for (x, c) in row.enumerated() where c != " " {
                    (c == "X" ? outline : color).setFill()
                    UIRectFill(CGRect(x: CGFloat(x) * dot, y: CGFloat(y) * dot, width: dot + 0.3, height: dot + 0.3))
                } }
            }, .zero)
        case .crosshair, .ring, .dot:
            let r = style == .dot ? height * 0.2 : height * 0.36, c = height / 2, path = UIBezierPath()
            if style == .crosshair {
                for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
                    path.move(to: CGPoint(x: c + dx * r * 0.35, y: c + dy * r * 0.35))
                    path.addLine(to: CGPoint(x: c + dx * r * 1.1, y: c + dy * r * 1.1))
                }
            } else { path.append(UIBezierPath(arcCenter: CGPoint(x: c, y: c), radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true)) }
            path.lineCapStyle = .round
            return (Self.draw(CGSize(width: height, height: height)) { _ in
                outline.setStroke(); path.lineWidth = height * 0.17; path.stroke()
                color.set(); path.lineWidth = height * 0.08; path.stroke()
                if style == .dot { path.fill() }
            }, CGPoint(x: 0.5, y: 0.5))
        case .hand, .star, .paw:
            let name = style == .hand ? "hand.point.up.left.fill" : style == .star ? "star.fill" : "pawprint.fill"
            let at = UIImage.SymbolConfiguration(pointSize: height * 0.8, weight: .bold)
            guard let symbol = UIImage(systemName: name, withConfiguration: at) else { return (UIImage(), .zero) }
            let line = height * 0.06, size = CGSize(width: symbol.size.width + line * 2, height: symbol.size.height + line * 2)
            return (Self.draw(size) { _ in
                let under = symbol.withTintColor(outline), over = symbol.withTintColor(color)
                for i in 0..<12 {
                    let a = CGFloat(i) * .pi / 6
                    under.draw(at: CGPoint(x: line + cos(a) * line, y: line + sin(a) * line))
                }
                over.draw(at: CGPoint(x: line, y: line))
            }, style == .hand ? CGPoint(x: 0.2, y: 0.05) : CGPoint(x: 0.5, y: 0.5))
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
                    .accessibilityLabel(style.rawValue.capitalized)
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
