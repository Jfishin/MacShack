import Foundation
import ImageIO
import UniformTypeIdentifiers

// Your own desktop pictures: each shrunk while it is decoded (a 48 MP photo would otherwise cost 190 MB) and saved once
// as a JPEG in one folder. The desktop reads the chosen file only while it is on screen; nothing keeps a picture in
// memory (no model, no static). Names are the time they were added, so newest sorts first.
enum DesktopPicture {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DesktopPictures", isDirectory: true)
    }

    // The new picture's name, or nil if it isn't a picture or couldn't be written.
    static func add(_ data: Data, in folder: URL = folder) -> String? {
        let name = "\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
        return save(data, to: folder.appendingPathComponent(name)) ? name : nil
    }

    // Newest first.
    static func all(in folder: URL = folder) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".jpg") && !$0.hasPrefix(".") }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0 > $1 }
    }

    static func remove(_ name: String, in folder: URL = folder) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }

    // false: not a picture, or it couldn't be written (nothing is left behind).
    static func save(_ data: Data, to url: URL, maxPixel: Int = 2200) -> Bool {
        let shrink: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceShouldCacheImmediately: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, shrink as CFDictionary) else { return false }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).new")
        guard let out = CGImageDestinationCreateWithURL(temp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { try? FileManager.default.removeItem(at: temp); return false }
        _ = try? FileManager.default.removeItem(at: url)
        do { try FileManager.default.moveItem(at: temp, to: url) } catch { try? FileManager.default.removeItem(at: temp); return false }
        return true
    }
}

// Your own dock icons, one per dock app, at most 256 px (an 84 pt icon at 3×), saved as PNG. Two kinds:
// - a photo: cut square from the middle; the dock puts it in MacShack's rounded square.
// - an icon with its own shape (a macOS .icns from macosicons.com, or any see-through PNG): its largest size, trimmed
//   to where it is solid (the macOS margin and soft shadow go) and kept see-through; the dock draws it as it is.
// Read while the dock is drawn, never kept elsewhere.
enum DockIcon {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DockIcons", isDirectory: true)
    }

    private static func file(_ app: DeskApp, shaped: Bool, in folder: URL) -> URL {
        folder.appendingPathComponent(shaped ? "\(app.rawValue).shaped.png" : "\(app.rawValue).png")
    }
    static func shaped(_ app: DeskApp, in folder: URL = folder) -> Bool {
        FileManager.default.fileExists(atPath: file(app, shaped: true, in: folder).path)
    }
    static func url(_ app: DeskApp, in folder: URL = folder) -> URL { file(app, shaped: shaped(app, in: folder), in: folder) }
    static func exists(_ app: DeskApp, in folder: URL = folder) -> Bool { FileManager.default.fileExists(atPath: url(app, in: folder).path) }
    static func remove(_ app: DeskApp, in folder: URL = folder) {
        for kind in [false, true] { try? FileManager.default.removeItem(at: file(app, shaped: kind, in: folder)) }
    }

    // false: not a picture, or it couldn't be written (the icon you had stays).
    static func save(_ data: Data, for app: DeskApp, in folder: URL = folder, side: Int = 256) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return false }
        // An .icns holds several sizes: the largest.
        let index = (0..<CGImageSourceGetCount(source)).max { pixels(source, $0) < pixels(source, $1) } ?? 0
        // Decoded at most 1024 on its long edge (a 48 MP photo would cost 190 MB), into RGBA to see where it is solid.
        let shrink: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 1024]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, index, shrink as CFDictionary) else { return false }
        let w = decoded.width, h = decoded.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.draw(decoded, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let full = ctx.makeImage() else { return false }

        // Where it is solid (alpha ≥ half; a soft shadow isn't). Rows count from the top in `px`.
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] >= 128 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= 0 else { return false }   // nothing solid at all
        let corners = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)].map { px[($0.1 * w + $0.0) * 4 + 3] }
        let ownShape = corners.contains { $0 < 128 }   // see-through somewhere outside: an icon with its own shape

        let crop: CGRect, out: Int
        if ownShape {
            // The solid part, made square around its middle (the short way gets see-through room).
            let bw = maxX - minX + 1, bh = maxY - minY + 1, s = max(bw, bh)
            crop = CGRect(x: minX - (s - bw) / 2, y: minY - (s - bh) / 2, width: s, height: s)
            out = min(side, s)
        } else {
            let s = min(w, h)
            crop = CGRect(x: (w - s) / 2, y: (h - s) / 2, width: s, height: s)
            out = min(side, s)
        }
        guard let square = CGContext(data: nil, width: out, height: out, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        square.interpolationQuality = .high
        // Draw the whole picture so `crop` (top-left rows) lands on the square; CG's origin is bottom-left.
        let k = CGFloat(out) / crop.width
        square.draw(full, in: CGRect(x: -crop.minX * k, y: -(CGFloat(h) - crop.maxY) * k, width: CGFloat(w) * k, height: CGFloat(h) * k))
        guard let icon = square.makeImage() else { return false }

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = file(app, shaped: ownShape, in: folder), temp = folder.appendingPathComponent(".\(app.rawValue).new.png")
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, icon, nil)
        guard CGImageDestinationFinalize(dest) else { try? FileManager.default.removeItem(at: temp); return false }
        remove(app, in: folder)   // either kind: one icon per app
        do { try FileManager.default.moveItem(at: temp, to: target) } catch { try? FileManager.default.removeItem(at: temp); return false }
        return true
    }

    private static func pixels(_ source: CGImageSource, _ i: Int) -> Int {
        let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
        return (p?[kCGImagePropertyPixelWidth] as? Int ?? 0) * (p?[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }
}
