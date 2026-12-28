// The device's controls while a TV or monitor has the picture (play/ScreenControls.swift, ScreenPointer.swift): what the trackpad and the
// keyboard send, and pictures of both, in the iOS simulator (any booted one).
//
// S=$(xcrun --sdk iphonesimulator --show-sdk-path); A=/tmp/ScreenControls.app; mkdir -p $A
// for f in play/PlayDisplay host/ShackTouchPad; do clang -fobjc-arc -target arm64-apple-ios26.0-simulator -isysroot $S -c $f.m -o /tmp/$(basename $f).o; done
// swiftc -parse-as-library -target arm64-apple-ios26.0-simulator -sdk $S -import-objc-header host/probe/test_screen_controls.h \
//   play/ScreenControls.swift play/ScreenPointer.swift play/ControlsEditor.swift host/TouchControls.swift host/probe/test_screen_controls.swift /tmp/PlayDisplay.o /tmp/ShackTouchPad.o -o $A/ScreenControls
// cp host/probe/test_screen_controls.plist $A/Info.plist; codesign -fs - $A; xcrun simctl install booted $A
// xcrun simctl launch --console-pty booted com.example.screen-controls    (expect `screen controls ok`; pictures in its Documents; -editor: the layout editor by hand)
import SwiftUI
import UIKit

@MainActor private var said: [String] = []
private struct Listener: ScreenInput {
    func move(_ dx: CGFloat, _ dy: CGFloat) { said.append(dx > 0 ? "right" : dx < 0 ? "left" : dy > 0 ? "down" : "up") }
    func button(_ n: Int, _ down: Bool) { said.append("\(n)\(down ? "+" : "-")") }
    func scroll(_ dx: CGFloat, _ dy: CGFloat) { said.append("scroll") }
    func key(_ hid: Int, _ character: String, _ down: Bool) { said.append("\(String(hid, radix: 16))\(down ? "+" : "-")\(character)") }
}

final class FakeMouse: NSObject { @objc dynamic var handler: ScreenMouse.Moved? }

@main final class Test: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var failed = false
    private func expect(_ want: [String], _ line: Int = #line) {
        if said != want { failed = true; print("FAILED line \(line): \(said), not \(want)") }
        said = []
    }
    private func shot(_ v: UIView, _ name: String) {
        let png = UIGraphicsImageRenderer(bounds: v.bounds).pngData { UIColor.black.setFill(); $0.fill(v.bounds); v.drawHierarchy(in: v.bounds, afterScreenUpdates: true) }
        try? png.write(to: URL.documentsDirectory.appending(path: "\(name).png"))
    }
    private func wait(_ s: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }

    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        if CommandLine.arguments.contains("-editor") {   // the layout editor over a "game", to try by hand
            var keys = PadLayouts.All(); keys.pick("Keyboard Default", for: nil); PadLayouts.keep(keys)
            window = UIWindow(frame: UIScreen.main.bounds)
            window?.rootViewController = UIHostingController(rootView: ControlsEditor {}.background(.teal))
            window?.makeKeyAndVisible()
            return true
        }
        // not from the main queue: its nested waits would hold what the controls put there
        RunLoop.main.perform { MainActor.assumeIsolated { self.check(); exit(self.failed ? 1 : 0) } }
        return true
    }
    private func check() {
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 1376, height: 1032))
        w.rootViewController = UIViewController()
        w.isHidden = false
        window = w

        let t = TrackpadSurface(Listener())
        t.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        w.addSubview(t); t.layoutIfNeeded()
        let p = CGPoint(x: 300, y: 200), q = CGPoint(x: 340, y: 200), left = CGPoint(x: 100, y: 570)
        t.begin(1, at: p, 10); t.slide([1: q]); t.end(1, 10.1); wait(0.1); expect(["right"])                     // a slide is no click
        t.begin(1, at: p, 20); t.end(1, 20.1); wait(0.1); expect(["0+", "0-"])                                 // a tap
        t.begin(1, at: p, 20.2); t.slide([1: q]); t.end(1, 21); wait(0.1); expect(["0+", "right", "0-"])         // and at once another: a drag
        t.begin(1, at: p, 30); t.end(1, 30.8); wait(0.1); expect([])                                           // a rest is no click
        t.begin(1, at: p, 40); t.begin(2, at: q, 40); t.end(1, 40.1); t.end(2, 40.1); wait(0.1); expect(["1+", "1-"])   // two fingers' tap
        t.begin(1, at: p, 50); t.begin(2, at: q, 50); t.slide([1: CGPoint(x: 300, y: 230), 2: CGPoint(x: 340, y: 230)]); t.end(1, 50.1); t.end(2, 50.1)
        wait(0.1); expect(["scroll"])
        t.begin(1, at: left, 60); t.begin(2, at: p, 60); t.slide([2: q]); t.end(2, 61); t.end(1, 61); wait(0.1); expect(["0+", "right", "0-"])   // a held button
        t.begin(1, at: left, 70); t.isHidden = true; expect(["0+", "0-"])                                      // hidden: nothing stays down

        let k = KeyboardSurface(Listener())
        k.frame = CGRect(x: 0, y: 0, width: 1300, height: 400)
        w.addSubview(k); k.layoutIfNeeded()
        func down(_ n: Int, _ hid: Int) { k.begin(n, at: k.centre(of: hid)!) }
        down(1, 0x1A); down(2, 0x04); k.end(1); k.end(2); expect(["1a+w", "4+a", "1a-w", "4-a"])                // W and A held together
        down(1, 0xE1); down(2, 0x04); k.end(2); k.end(1); expect(["e1+", "4+A", "4-A", "e1-"])                 // Shift held
        down(1, 0xE1); k.end(1); down(1, 0x1E); k.end(1); down(1, 0x1E); k.end(1)
        expect(["e1+", "1e+!", "1e-!", "e1-", "1e+1", "1e-1"])                                                 // Shift tapped: for one key
        down(1, 0xE0); k.end(1); down(1, 0xE0); k.end(1); down(1, 0x06); k.end(1); expect(["e0+", "e0-", "6+c", "6-c"])   // tapped twice: off
        down(1, 0x2A); wait(0.6); k.end(1); let many = said.count; wait(0.2)
        if many < 6 || said.count != many { failed = true; print("FAILED: Backspace repeats while held: \(many), then \(said.count)") }
        said = []
        down(1, 0x1A); k.isHidden = true; expect(["1a+w", "1a-w"])

        for v in [t, k] as [UIView] { v.removeFromSuperview() }
        let old = Data(#"{"style":"star","size":2,"red":1,"green":0,"blue":0,"speed":1.5,"stays":true}"#.utf8)
        if (try? JSONDecoder().decode(PointerLook.self, from: old)) != PointerLook(style: .arrow, size: 2, green: 0, blue: 0, stays: true) { failed = true; print("FAILED: a style that is gone keeps the rest") }
        ScreenPointer.group = URL.temporaryDirectory.appending(path: UUID().uuidString)   // a player's first time
        let unseen = ScreenControls(input: Listener())
        if unseen.mode != .controller || ScreenControls.padPlugged { failed = true; print("FAILED: controls that don't show plug no pad in") }
        w.addSubview(unseen)
        if !ScreenControls.padPlugged { failed = true; print("FAILED: the controller plugs its pad in once it shows") }
        ScreenPointer.controls = "keyboard"   // as the other app does
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        if unseen.mode != .keyboard { failed = true; print("FAILED: back in front, the mode picked in the other app") }
        unseen.removeFromSuperview()
        for size in [CGSize(width: 1376, height: 1032), CGSize(width: 874, height: 402), CGSize(width: 402, height: 874)] {
            let c = ScreenControls(input: Listener())
            c.frame = CGRect(origin: .zero, size: size)
            w.addSubview(c)
            for m in ScreenControls.Mode.allCases { c.show(m); c.layoutIfNeeded(); wait(0.05); shot(c, "\(m.rawValue)-\(Int(size.width))") }
            c.removeFromSuperview()
        }
        // The mouse for the screen: every window's controller asks iOS to lock the pointer, and only then.
        for c in [UIViewController(), UIHostingController(rootView: EmptyView())] as [UIViewController] {
            ScreenMouse.patch(type(of: c)); ScreenMouse.patch(type(of: c))
            let before = c.prefersPointerLocked
            ScreenMouse.wanted = true
            let on = c.prefersPointerLocked && c.childViewControllerForPointerLock == nil
            ScreenMouse.wanted = false
            if before || !on || c.prefersPointerLocked { failed = true; print("FAILED: the pointer's lock, \(type(of: c))") }
        }
        if abs(ScreenMouse.gain(0, across: 2) - 1.4) > 0.001 || abs(ScreenMouse.gain(100, across: 2) - 4.4) > 0.001 { failed = true; print("FAILED: the mouse's speed") }
        // A program that sets its own mouse handler keeps it, and ours is put back around it, once; the end leaves the program's.
        let mouse = FakeMouse(); var heard: [String] = []
        func around() { ScreenMouse.hook(mouse, "handler") { old in
            let old = old.map { unsafeBitCast($0, to: ScreenMouse.Moved.self) }
            return { a, x, y in old?(a, x, y); heard.append("ours") } as ScreenMouse.Moved
        } }
        func move() -> [String] { heard = []; mouse.handler?(mouse, 1, 2); return heard }
        around(); around(); let first = move()
        mouse.handler = { _, x, y in heard.append("theirs \(x) \(y)") }
        let lost = move(); around(); around(); let both = move()
        ScreenMouse.stop(); let after = move()
        if first != ["ours"] || lost != ["theirs 1.0 2.0"] || both != ["theirs 1.0 2.0", "ours"] || after != lost { failed = true; print("FAILED: the mouse's handlers \(first) \(both) \(after)") }
        // Without a TV or monitor: locked while the Mac game has the mouse off its cursor, and only then.
        var detached = false, told = 0
        let real = (ScreenMouse.locked, ScreenMouse.mice)
        ScreenMouse.locked = { false }; ScreenMouse.mice = { true }; ScreenMouse.refused = { told += 1 }
        ScreenMouse.watch(w, Listener(), takes: { detached })
        let idle = ScreenMouse.wanted
        detached = true; wait(0.6); let asked = ScreenMouse.wanted; ScreenMouse.moved(1, 0); let unlocked = said
        ScreenMouse.locked = { true }; said = []; ScreenMouse.moved(1, 0); let moved = said
        ScreenMouse.locked = { false }; wait(1.6); let once = told
        detached = false; ScreenMouse.look()
        if idle || !asked || !unlocked.isEmpty || moved != ["right"] || once != 1 || ScreenMouse.wanted { failed = true; print("FAILED: a Mac game's camera look \(idle) \(asked) \(unlocked) \(moved) \(once)") }
        (ScreenMouse.locked, ScreenMouse.mice) = real; said = []
        // A tap on the controls' window must not take the hardware keyboard from Steam's.
        w.makeKeyAndVisible()
        let over = ControlsWindow(frame: w.bounds)
        over.rootViewController = UIViewController(); over.isHidden = false; over.makeKey()
        if !w.isKeyWindow || over.isKeyWindow { failed = true; print("FAILED: the controls' window takes no keyboard") }
        over.isHidden = true
        for (hid, typed, want) in [(0x04, "a", "a"), (0x28, "\r", "\r"), (0x2A, "\u{8}", "\u{7F}"), (0x52, "UIKeyInputUpArrow", "\u{F700}"), (0x3A, "UIKeyInputF1", "")] where HardwareKey.character(hid, typed) != want {
            failed = true; print("FAILED: hardware key \(hid)")
        }
        // The layout editor: a drag makes a layout of the player's own.
        for size in [CGSize(width: 1376, height: 1032), CGSize(width: 874, height: 402), CGSize(width: 402, height: 874)] {
            PadLayouts.keep(.init())
            let host = UIHostingController(rootView: ControlsEditor())
            host.view.frame = CGRect(origin: .zero, size: size)
            w.addSubview(host.view); host.view.layoutIfNeeded(); wait(0.2)
            func find(_ v: UIView) -> ControlsCanvasView? { v as? ControlsCanvasView ?? v.subviews.lazy.compactMap(find).first }
            guard let canvas = find(host.view) else { failed = true; print("FAILED: no editor"); continue }
            let from = canvas.pad.centre(.faces), tall = size.height > size.width
            _ = canvas.pick(from); canvas.move(to: CGPoint(x: canvas.pad.bounds.midX, y: canvas.pad.bounds.height * 0.3)); wait(0.2)
            let made = PadLayouts.all.saved.first, spot = (tall ? made?.tall : made?.wide)?["faces"]
            if made?.name != "My Layout" || abs((spot?.x ?? 0) - 0.5) > 0.01 { failed = true; print("FAILED: a dragged control, \(String(describing: made))") }
            shot(host.view, "editor-\(Int(size.width))")
            host.view.removeFromSuperview()
            // And keys: MacShack's own as it is, a dragged one makes "My Keys".
            var keys = PadLayouts.All(); keys.pick("Keyboard Default", for: nil); PadLayouts.keep(keys)
            let second = UIHostingController(rootView: ControlsEditor())
            if tall { second.safeAreaRegions = [] }     // the simulator's own screen may lie sideways, with the camera at a side
            second.view.frame = host.view.frame
            w.addSubview(second.view); second.view.layoutIfNeeded(); wait(0.2)
            if let canvas = find(second.view) {
                _ = canvas.pick(canvas.pad.centre(.init(key: 0x08))); canvas.move(to: CGPoint(x: canvas.pad.bounds.midX, y: canvas.pad.bounds.height * 0.2)); wait(0.2)
                let made = PadLayouts.all.layout(for: nil), spot = (tall ? made.tall : made.wide)["key8"]
                if made.name != "My Keys" || made.keys != Keys.starter || abs((spot?.x ?? 0) - 0.5) > 0.01 { failed = true; print("FAILED: a dragged key, \(made)") }
            }
            shot(second.view, "editorkeys-\(Int(size.width))")
            second.view.removeFromSuperview()
            // Over a game, with W A S D as a joystick
            var stick = PadLayouts.all; stick.saved[0].sticks = [Keys.wasd]; PadLayouts.keep(stick)
            let third = UIHostingController(rootView: ControlsEditor {}), game = UIView(frame: CGRect(origin: .zero, size: size))
            if tall { third.safeAreaRegions = [] }
            game.backgroundColor = .systemTeal; third.view.backgroundColor = .clear
            third.view.frame = game.bounds
            game.addSubview(third.view); w.addSubview(game); third.view.layoutIfNeeded(); wait(0.2)
            if let canvas = find(third.view) {
                if canvas.pad.bounds.size != size { failed = true; print("FAILED: over a game the controls are where they are in it: \(canvas.pad.bounds)") }
                _ = canvas.pick(canvas.pad.centre(.init(key: Keys.wasd))); wait(0.3)
            }
            shot(game, "editorover-\(Int(size.width))")
            game.removeFromSuperview()
        }
        PadLayouts.keep(.init())
        // Every pointer at its hot spot (the red dot), light and dark.
        let sheet = UIView(frame: CGRect(x: 0, y: 0, width: 960, height: 240))
        for (i, s) in PointerLook.Style.allCases.enumerated() {
            for (j, white) in [1.0, 0.1].enumerated() {
                let made = PointerLook(style: s, red: white, green: white, blue: white).image(height: 64, picture: nil)
                let at = CGPoint(x: 30 + CGFloat(i) * 104, y: 30 + CGFloat(j) * 110), v = UIImageView(image: made.image), dot = UIView(frame: CGRect(x: at.x - 2, y: at.y - 2, width: 4, height: 4))
                v.frame.origin = CGPoint(x: at.x - made.tip.x * v.bounds.width, y: at.y - made.tip.y * v.bounds.height)
                dot.backgroundColor = .red
                sheet.addSubview(v); sheet.addSubview(dot)
            }
        }
        sheet.backgroundColor = .gray
        w.addSubview(sheet)
        shot(sheet, "pointers")
        if !failed { print("screen controls ok") }
    }
}
