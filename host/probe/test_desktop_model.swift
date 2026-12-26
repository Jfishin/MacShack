// Mac check: swiftc -parse-as-library host/DesktopModel.swift host/DesktopPicture.swift host/probe/test_desktop_model.swift -o /tmp/t && /tmp/t
// expect `desktop model ok`.
import Foundation
import CoreGraphics
import ImageIO

@main struct TestDesktopModel {
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); exit(1) } }
    static func inside(_ r: CGRect, _ work: CGRect) -> Bool { work.insetBy(dx: -0.01, dy: -0.01).contains(r) }

    static func png(width: Int, height: Int) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return data as Data
    }
    // As macosicons.com's: a 1024 canvas, an opaque rounded square of 824 with a soft shadow; iconutil makes the .icns.
    static func icns(sides: [Int]) -> Data {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("t\(getpid()).iconset", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let names = [16: "icon_16x16.png", 32: "icon_16x16@2x.png", 512: "icon_512x512.png", 1024: "icon_512x512@2x.png"]
        for side in sides {
            let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let s = CGFloat(side), inset = s * 100 / 1024, r = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.3))
            ctx.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: r.width * 0.22, cornerHeight: r.width * 0.22, transform: nil)); ctx.fillPath()
            let dest = CGImageDestinationCreateWithURL(dir.appendingPathComponent(names[side]!) as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        }
        let out = dir.deletingPathExtension().appendingPathExtension("icns")
        let run = Process(); run.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        run.arguments = ["-c", "icns", dir.path, "-o", out.path]; try? run.run(); run.waitUntilExit()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: out) }
        return (try? Data(contentsOf: out)) ?? Data()
    }
    // Alpha 0…255 at (x, y), y from the top.
    static func alpha(of url: URL) -> (Int, Int) -> Int {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let im = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return { _, _ in -1 } }
        let w = im.width, h = im.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
        return { x, y in Int(px[(y * w + x) * 4 + 3]) }
    }
    static func size(of url: URL) -> CGSize {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return .zero }
        return CGSize(width: p[kCGImagePropertyPixelWidth] as? Int ?? 0, height: p[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    @MainActor static func main() {
        // Windows: open, raise, minimize, zoom.
        let work = CGRect(x: 0, y: 30, width: 1200, height: 800)
        var stack = WindowStack()
        stack.setWork(work)
        stack.open(.settings)
        check(stack.windows.count == 1 && stack.windows[0].frame.size == CGSize(width: 760, height: 540), "Settings opens at 760×540")
        check(stack.front == .settings, "and is in front")
        let first = stack.windows[0].frame
        check(first.origin == CGPoint(x: 220, y: 160), "a first window is centered in the work area")
        stack.open(.games)
        check(stack.front == .games, "a new window comes to the front")
        let games = stack.windows[1].frame
        check(games.origin == CGPoint(x: 250 + 28, y: 190 + 28), "each open window moves the next one 28 pt")
        stack.raise(.settings)
        check(stack.front == .settings, "raise brings a window forward")
        let before = stack
        stack.open(.steam)
        check(stack == before, "Steam has no window")

        stack.minimize(.settings); stack.minimize(.games)
        check(stack.front == nil, "with every window minimized nothing is in front")
        stack.open(.games)
        check(stack.front == .games && !stack.windows.first { $0.app == .games }!.minimized, "the dock restores a minimized window, in front")

        let g = stack.windows.first { $0.app == .games }!
        stack.toggleZoom(.games)
        check(stack.frame(of: stack.windows.first { $0.app == .games }!) == work, "zoom fills the work area")
        stack.toggleZoom(.games)
        check(stack.frame(of: stack.windows.first { $0.app == .games }!) == g.frame, "zoom again restores the frame")
        stack.compact = true
        check(stack.windows.allSatisfy { stack.frame(of: $0) == work }, "compact: every window fills the work area")
        stack.compact = false

        // Clamp: never larger than a small work area, never above the menu bar.
        var small = WindowStack()
        small.setWork(CGRect(x: 0, y: 30, width: 400, height: 280))
        check(inside(small.clamp(CGRect(x: 0, y: 0, width: 900, height: 900)), small.work), "a big window fits a small work area")
        small.open(.settings)
        small.move(.settings, to: CGRect(x: 0, y: -500, width: 500, height: 500))
        check(small.windows[0].frame.minY == 30, "a window can't go above the work area")
        check(inside(small.windows[0].frame, small.work), "and stays inside a small one")

        // The work area shrinks (dock moved or resized): windows follow.
        stack.move(.games, to: CGRect(x: 1000, y: 100, width: 700, height: 480))
        check(stack.windows.first { $0.app == .games }!.frame.minX == 1000, "a window may hang off the right edge")
        stack.setWork(CGRect(x: 0, y: 30, width: 800, height: 800))
        check(stack.windows.first { $0.app == .games }!.frame.minX <= 680, "a smaller work area pulls it back")

        // While MacShack starts, the screen can be laid out small first: windows wait for room.
        var early = WindowStack()
        early.setWork(CGRect(x: 0, y: 30, width: 365, height: 260))
        check(!early.roomy, "a work area smaller than a window has no room")
        early.setWork(CGRect(x: 0, y: 30, width: 1200, height: 800))
        check(early.roomy, "a full one has")

        // Full screen: the front window has the whole screen; behind another it fills the work area.
        let whole = CGRect(x: 0, y: 0, width: 1200, height: 900)
        var full = WindowStack()
        full.setWork(CGRect(x: 0, y: 30, width: 1200, height: 800), screen: whole)
        full.open(.files)
        check(!full.full, "a window opens in its own size")
        full.toggleZoom(.files)
        check(full.full && full.frame(of: full.frontWindow!) == whole, "full screen covers the menu bar and the dock")
        full.open(.games)
        check(!full.full && full.frame(of: full.windows[0]) == full.work, "another window in front: the menu bar is back")
        full.minimize(.games)
        check(full.full, "and full screen again without it")
        full.compact = true
        check(full.frame(of: full.windows.first { $0.app == .files }!) == whole, "on an iPhone too")

        // A window opens where you last put one of its app, fitted to the screen.
        var kept = WindowStack()
        kept.setWork(CGRect(x: 0, y: 30, width: 1200, height: 800))
        kept.open(.files)
        check(kept.remembered.isEmpty, "opening alone saves nothing")
        let mine = CGRect(x: 100, y: 90, width: 900, height: 600)
        kept.move(.files, to: mine)
        kept.remember(id: kept.windows[0].id)
        kept.close(.files)
        kept.open(.files)
        check(kept.windows[0].frame == mine, "reopened as you left it")
        kept.openNew(.files)
        check(kept.windows[1].frame == mine.offsetBy(dx: 28, dy: 28), "a second one beside it, the same size")
        kept.open(.games)
        check(kept.frontWindow!.frame.size == CGSize(width: 700, height: 480), "each app has its own")
        kept.close(.files); kept.close(.files)
        kept.setWork(CGRect(x: 0, y: 30, width: 800, height: 500))
        kept.open(.files)
        check(kept.frontWindow!.frame.width == 800 && kept.frontWindow!.frame.height == 500, "a smaller screen: it still fits")
        check(kept.remembered[.files] == mine, "and your size is kept for the bigger one")

        // Window > Bigger / Smaller (iPad): steps of 80 × 60 pt about the center, inside the work area, zoom off.
        var sized = WindowStack()
        sized.setWork(CGRect(x: 0, y: 30, width: 1200, height: 800))
        sized.open(.settings)   // 760×540 at (220, 160)
        sized.resize(.settings, steps: 1)
        check(sized.windows[0].frame == CGRect(x: 180, y: 130, width: 840, height: 600), "Bigger grows 80 × 60 about the center")
        sized.resize(.settings, steps: -2)
        check(sized.windows[0].frame == CGRect(x: 260, y: 190, width: 680, height: 480), "Smaller shrinks the same way")
        for _ in 0..<20 { sized.resize(.settings, steps: 1) }
        check(sized.windows[0].frame == sized.work, "Bigger stops at the work area, inside it")
        for _ in 0..<20 { sized.resize(.settings, steps: -1) }
        check(sized.windows[0].frame.size == WindowStack.minSize, "Smaller stops at the minimum size")
        sized.toggleZoom(.settings)
        sized.resize(.settings, steps: 1)
        check(!sized.windows[0].zoomed, "a size step leaves zoom")
        sized.move(.settings, to: CGRect(x: 1100, y: 700, width: 500, height: 400))
        sized.resize(.settings, steps: 1)
        check(inside(sized.windows[0].frame, sized.work), "a window hanging off the edge comes inside when it grows")

        // ⌘`: the backmost visible window comes forward.
        stack.open(.settings)   // both visible, Settings in front
        stack.cycle()
        check(stack.front == .games, "cycle brings the backmost window forward")
        stack.minimize(.settings)
        stack.cycle()
        check(stack.front == .games, "a minimized window is skipped")

        // Files: several windows, each with its own id; the dock brings back the frontmost one.
        var files = WindowStack()
        files.setWork(work)
        files.open(.settings)
        let one = files.openNew(.files), two = files.openNew(.files)
        check(one != two && files.windows.filter { $0.app == .files }.count == 2, "two Files windows, each its own id")
        check(files.frontWindow?.id == two && files.front == .files, "the new one is in front")
        check(files.windows[1].frame != files.windows[2].frame, "offset from the one before")
        files.raise(.settings)
        files.open(.files)
        check(files.frontWindow?.id == two && files.windows.count == 3, "the dock raises the frontmost Files window, opens none")
        files.raise(id: one)
        files.minimize(id: one)
        files.open(.files)
        check(files.frontWindow?.id == one && !files.windows.first { $0.id == one }!.minimized,
              "a minimized Files window comes back when it was the frontmost")
        files.close(id: one)
        check(files.windows.map(\.id).contains(two) && !files.windows.map(\.id).contains(one), "closing one leaves the other")
        files.close(.settings)
        check(files.windows.count == 1 && files.front == .files, "closing Settings leaves Files")
        check(files.openNew(.settings) == files.frontWindow!.id && files.windows.filter { $0.app == .settings }.count == 1,
              "Settings stays one window")
        check(dockAction(.files, LaunchState(steamLaunched: false, steamEnded: false, steamCurrent: true, heroicInstalled: false,
                                              heroicEverStarted: false)) == .window(.files), "the Files icon opens a window")
        check(DeskApp.allCases == [.steam, .heroic, .games, .files, .settings, .classic], "Files sits after Local Games")

        // Layout.
        check(DeskLayout.isCompact(CGSize(width: 956, height: 440)), "iPhone 17 Pro Max landscape is compact")
        check(!DeskLayout.isCompact(CGSize(width: 1376, height: 1032)), "iPad Pro 13 is not")
        let thick = DeskLayout.dockThickness(iconSize: 60)
        let area = DeskLayout.workArea(size: CGSize(width: 1376, height: 1032), leading: 0, trailing: 0, bottom: 0,
                                       menuHeight: 32, dockThickness: thick, edge: .bottom)
        check(area == CGRect(x: 6, y: 38, width: 1364, height: 1032 - 38 - thick - 6), "bottom dock work area")
        let bare = DeskLayout.workArea(size: CGSize(width: 1376, height: 1032), leading: 0, trailing: 0, bottom: 0,
                                       menuHeight: 32, dockThickness: 0, edge: .bottom)
        check(bare == CGRect(x: 6, y: 38, width: 1364, height: 1032 - 38 - 6), "a hidden dock leaves only its handle's margin")
        let left = DeskLayout.workArea(size: CGSize(width: 956, height: 440), leading: 62, trailing: 62, bottom: 21,
                                       menuHeight: 26, dockThickness: thick, edge: .left)
        check(left.minX == 58 + thick && left.maxY == 434 && left.maxX == 956 - 62 - 6, "left dock work area")
        // iPhone landscape: the safe area is the same on both sides, but only the island's side needs it.
        check(DeskLayout.islandInsets(leading: 62, trailing: 62, island: .left) == (62, 0), "island on the left: the right side is free")
        check(DeskLayout.islandInsets(leading: 62, trailing: 62, island: .right) == (0, 62), "island on the right: the left side is free")
        check(DeskLayout.islandInsets(leading: 0, trailing: 0, island: nil) == (0, 0), "no island (iPad): unchanged")
        let hug = DeskLayout.workArea(size: CGSize(width: 956, height: 440), leading: 62, trailing: 0, bottom: 21,
                                      menuHeight: 26, dockThickness: thick, edge: .right)
        check(hug.maxX == 956 - thick - 6, "a right dock with the island on the left sits at the screen's edge")
        check(DeskLayout.dockStep(nil, dx: 1, dy: 0, edge: .bottom, count: 5) == 0, "the first dock press lands on the first icon")
        check(DeskLayout.dockStep(4, dx: 1, dy: 0, edge: .bottom, count: 5) == 4, "the last icon stays last")
        check(DeskLayout.dockStep(1, dx: 1, dy: 0, edge: .left, count: 5) == 1, "a side dock ignores left/right")
        check(DeskLayout.dockStep(1, dx: 0, dy: 1, edge: .left, count: 5) == 2, "and moves on up/down")

        // Preferences.
        let suite = "test.desktop.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let shell = ShellSettings(defaults: defaults)
        check(shell.startMode == .desktop && shell.mode == .desktop, "nothing saved: the desktop")
        check(shell.dockEdge == .bottom && shell.dockClear && !shell.dockHides && !shell.menuBackground, "dock at the bottom, clear glass, no menu bar")
        check(shell.iconSize(compact: true) == 36 && shell.iconSize(compact: false) == 60, "default dock sizes: iPhone the smallest")
        check(shell.picture == .midnight, "the first desktop picture")
        check(shell.menuFont(compact: true) == 13 && shell.menuFont(compact: false) == 15, "default menu text sizes")
        shell.mode = .classic
        check(ShellSettings(defaults: defaults).startMode == .classic, "the last mode is remembered")
        shell.startIn = .desktop
        check(ShellSettings(defaults: defaults).startMode == .desktop, "unless Desktop is chosen")
        shell.menuScale = 3
        check(shell.menuScale == 1.5, "menu bar scale stops at 1.5")
        shell.dockSize = 70
        check(ShellSettings(defaults: defaults).iconSize(compact: true) == 70, "a chosen dock size wins and persists")
        shell.dockHides = true
        check(ShellSettings(defaults: defaults).dockHides, "hiding the dock persists")
        shell.picture = .sunset
        check(ShellSettings(defaults: defaults).picture == .sunset, "the desktop picture persists")
        defaults.removePersistentDomain(forName: suite)
        // Opening counts as using: "Last used" brings back the mode MacShack last opened in, chosen or not.
        defaults.set("classic", forKey: "shell.mode")
        defaults.set("desktop", forKey: "shell.startIn")
        _ = ShellSettings(defaults: defaults)
        defaults.set("last", forKey: "shell.startIn")
        check(ShellSettings(defaults: defaults).startMode == .desktop, "the mode MacShack opened in is the last used")
        // Sizes saved out of range come back inside the sliders' ranges.
        defaults.set(500.0, forKey: "dock.size"); defaults.set(9.0, forKey: "menuBar.scale")
        let wild = ShellSettings(defaults: defaults)
        check(wild.iconSize(compact: false) == 84 && wild.menuScale == 1.5, "too big: the largest")
        defaults.set(2.0, forKey: "dock.size"); defaults.set(0.1, forKey: "menuBar.scale")
        let tiny = ShellSettings(defaults: defaults)
        check(tiny.iconSize(compact: false) == 36 && tiny.menuScale == 0.8, "too small: the smallest")
        defaults.removePersistentDomain(forName: suite)
        let phone = ShellSettings(defaults: UserDefaults(suiteName: suite)!, phone: true)
        check(phone.dockEdge == .right, "iPhone: the dock starts on the right")
        defaults.removePersistentDomain(forName: suite)
        check(DeskPicture.allCases.count >= 5, "several stock pictures")

        // Your own picture: shrunk once while decoding, saved as a JPEG; the setting persists.
        let pictureSuite = "test.desktop.own"
        let ownDefaults = UserDefaults(suiteName: pictureSuite)!
        ownDefaults.removePersistentDomain(forName: pictureSuite)
        check(ShellSettings(defaults: ownDefaults).ownPicture == nil, "stock picture by default")
        ShellSettings(defaults: ownDefaults).ownPicture = "a.jpg"
        check(ShellSettings(defaults: ownDefaults).ownPicture == "a.jpg", "your picture persists")
        ownDefaults.removePersistentDomain(forName: pictureSuite)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("desk-own-\(getpid()).jpg")
        check(DesktopPicture.save(Self.png(width: 4000, height: 3000), to: out), "a big picture saves")
        let saved = Self.size(of: out)
        check(saved.width == 2200 && saved.height == 1650, "shrunk to 2200 on its long edge, same shape: \(saved)")
        check(DesktopPicture.save(Self.png(width: 800, height: 600), to: out) && Self.size(of: out) == CGSize(width: 800, height: 600),
              "a small one stays its size")
        try? FileManager.default.removeItem(at: out)
        check(!DesktopPicture.save(Data("not a picture".utf8), to: out), "words aren't a picture")
        check(!FileManager.default.fileExists(atPath: out.path), "and nothing is saved")
        // Several of yours, in a folder: newest first; removing one leaves the rest.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("desk-own-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        check(DesktopPicture.all(in: folder).isEmpty, "none at older (no folder yet)")
        let older = DesktopPicture.add(Self.png(width: 400, height: 300), in: folder)
        Thread.sleep(forTimeInterval: 0.01)
        let newer = DesktopPicture.add(Self.png(width: 300, height: 400), in: folder)
        check(older != nil && newer != nil && older != newer, "each picture gets its own name")
        check(DesktopPicture.all(in: folder) == [newer!, older!], "newest first")
        check(DesktopPicture.add(Data("nope".utf8), in: folder) == nil && DesktopPicture.all(in: folder).count == 2, "a bad one adds nothing")
        DesktopPicture.remove(older!, in: folder)
        check(DesktopPicture.all(in: folder) == [newer!], "removing one leaves the other")
        try? FileManager.default.removeItem(at: folder)

        // Your own dock icons: cropped square from the middle, at most 256 px (an 84 pt icon at 3×), one per dock app.
        let icons = FileManager.default.temporaryDirectory.appendingPathComponent("dock-icons-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: icons)
        check(!DockIcon.exists(.steam, in: icons), "no icon of yours at first")
        check(DockIcon.save(Self.png(width: 400, height: 300), for: .steam, in: icons), "a picture saves as an icon")
        check(Self.size(of: DockIcon.url(.steam, in: icons)) == CGSize(width: 256, height: 256), "square, 256 px: \(Self.size(of: DockIcon.url(.steam, in: icons)))")
        check(DockIcon.save(Self.png(width: 100, height: 80), for: .heroic, in: icons)
              && Self.size(of: DockIcon.url(.heroic, in: icons)) == CGSize(width: 80, height: 80), "a small one: its short side, square")
        check(!DockIcon.save(Data("nope".utf8), for: .games, in: icons) && !DockIcon.exists(.games, in: icons), "words aren't an icon")
        check(!DockIcon.shaped(.steam, in: icons), "a photo goes in MacShack's rounded square")
        DockIcon.remove(.steam, in: icons)
        check(!DockIcon.exists(.steam, in: icons) && DockIcon.exists(.heroic, in: icons), "back to MacShack's for one, not the others")

        // A macOS icon (.icns, several sizes, see-through margin and shadow): it keeps its own shape, trimmed to fill the
        // square, made from its largest size.
        let icns = Self.icns(sides: [16, 1024])
        check(DockIcon.save(icns, for: .games, in: icons), "an .icns saves")
        check(DockIcon.shaped(.games, in: icons), "and keeps its own shape")
        check(Self.size(of: DockIcon.url(.games, in: icons)) == CGSize(width: 256, height: 256), "from its largest size: \(Self.size(of: DockIcon.url(.games, in: icons)))")
        let a = Self.alpha(of: DockIcon.url(.games, in: icons))
        check(a(4, 128) > 200 && a(128, 4) > 200, "the margin is trimmed: the icon reaches the edges")
        check(a(1, 1) < 60, "its own rounded corners stay see-through")
        check(DockIcon.save(Self.png(width: 400, height: 300), for: .games, in: icons) && !DockIcon.shaped(.games, in: icons),
              "a photo over it replaces it")
        try? FileManager.default.removeItem(at: icons)

        // What a dock icon does.
        let fresh = LaunchState(steamLaunched: false, steamEnded: false, steamCurrent: true, heroicInstalled: true, heroicEverStarted: false)
        check(dockAction(.steam, fresh) == .bigPicture, "Steam set up: Big Picture")
        var s = fresh; s.steamCurrent = false
        check(dockAction(.steam, s) == .steamSetup, "Steam missing or old: setup")
        s = fresh; s.heroicEverStarted = true
        check(dockAction(.steam, s) == .restart(.heroicOpen), "Heroic ran: restart for Steam")
        check(dockAction(.heroic, s) == .restart(.heroicOnce), "Heroic runs once per start")
        s = fresh; s.steamLaunched = true; s.steamEnded = true
        check(dockAction(.steam, s) == .restart(.steamEnded), "Steam quit: say so, not nothing")
        check(dockAction(.heroic, s) == .restart(.steamOpen), "Steam ran: restart for Heroic")
        check(pinAction(s) == .restart(.steamEnded), "Steam quit: a pinned game says so")
        s = fresh; s.steamLaunched = true; s.steamSilent = true
        check(dockAction(.steam, s) == .restart(.steamSilent), "silent Steam: Big Picture needs a restart")
        check(pinAction(s) == .play, "silent Steam: another pinned game starts")
        check(pinAction(fresh) == .play, "Steam set up: a pinned game starts it")
        s = fresh; s.steamCurrent = false
        check(pinAction(s) == .steamSetup, "no Steam: setup")
        s = fresh; s.heroicEverStarted = true
        check(pinAction(s) == .restart(.heroicOpen), "Heroic ran: restart for a pinned game")
        check(pinWait("Racer", .adding) == "A game is being added. Start “Racer” when it is done.", "a copy goes on: a pinned game says so")
        check(pinWait("Racer", .preparing) == "A game is being prepared. Start “Racer” when it is done.", "a Mac game is being prepared")
        check(pinWait("Racer", .signing) == "Signing is being tested. Start “Racer” when it is done.", "Settings' Test Signing")
        check(pinWait("Racer", .starting("Dash")) == "“Dash” is being started. Start “Racer” when it is done.", "another game is on its way")
        check(pinWait("Racer", .starting("Racer")) == "“Racer” is being started.", "the same pin again: it is on its way")
        s = fresh; s.heroicInstalled = false
        check(dockAction(.heroic, s) == .heroicSetup, "Heroic missing: setup")
        check(dockAction(.heroic, fresh) == .heroic, "Heroic set up: Heroic")
        check(dockAction(.games, fresh) == .window(.games) && dockAction(.settings, fresh) == .window(.settings), "windows")
        check(dockAction(.classic, fresh) == .classic, "Classic")

        // Settings' panes.
        check(!SettingsPane.allCases.map(\.title).contains("Appearance"), "no Appearance pane on the desktop")
        check(SettingsPane.groups.flatMap { $0 }.count == SettingsPane.allCases.count, "every pane is in a group")

        check(cardStatus(identity: true, pairing: true) == "Signing and JIT ready", "card: ready")
        check(cardStatus(identity: true, pairing: false) == "Signing ready · JIT through StikDebug", "card: no pairing file")
        check(cardStatus(identity: false, pairing: true) == "Signing identity needed", "card: no identity")
        print("desktop model ok")
    }
}

// Short forms for the checks above: that app's frontmost window.
extension WindowStack {
    private func frontmost(_ app: DeskApp) -> Int? { windows.last { $0.app == app }?.id }
    mutating func raise(_ app: DeskApp) { if let id = frontmost(app) { raise(id: id) } }
    mutating func close(_ app: DeskApp) { if let id = frontmost(app) { close(id: id) } }
    mutating func minimize(_ app: DeskApp) { if let id = frontmost(app) { minimize(id: id) } }
    mutating func toggleZoom(_ app: DeskApp) { if let id = frontmost(app) { toggleZoom(id: id) } }
    mutating func resize(_ app: DeskApp, steps: Int) { if let id = frontmost(app) { resize(id: id, steps: steps) } }
    mutating func move(_ app: DeskApp, to r: CGRect) { if let id = frontmost(app) { move(id: id, to: r) } }
}
