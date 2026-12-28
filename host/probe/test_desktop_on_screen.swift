// Simulator check of MacShack's desktop on a TV or monitor (host/DesktopOnScreen.swift): the real desktop on a view that stands for a
// 1920x883 screen, clicked, dragged, scrolled and typed into the way the device's controls do, then lent to a program and taken back.
// Expect "desktop on screen ok"; pictures of that screen in the app's Documents. Booted simulator:
// S=$(xcrun --sdk iphonesimulator --show-sdk-path); T=arm64-apple-ios26.0-simulator; A=/tmp/DeskOnScreen.app; mkdir -p $A
// for f in play/PlayDisplay host/ShackTouchPad host/ShackRemoteTouch; do clang -fobjc-arc -DPLAY_DISPLAY_TEST -target $T -isysroot $S -c $f.m -o /tmp/$(basename $f).o; done
// swiftc -parse-as-library -target $T -sdk $S -import-objc-header host/probe/test_desktop_on_screen.h host/Launcher.swift host/PadNav.swift \
//   host/Desktop{Model,Screen,Dock,Window,SettingsLayout,Picture,Pins,Icons,OnScreen}.swift host/Files{Model,Window}.swift host/VDFParser.swift \
//   host/TouchControls.swift play/ScreenControls.swift play/ScreenPointer.swift play/ControlsEditor.swift \
//   host/probe/test_desktop_on_screen.swift /tmp/{PlayDisplay,ShackTouchPad,ShackRemoteTouch}.o -o $A/Desktop && cp host/probe/test_desktop.plist $A/Info.plist \
//   && cp host/Assets.xcassets/ShackLogo.imageset/ShackLogo.png $A/ && codesign -fs - $A
// xcrun simctl install booted $A && xcrun simctl launch --console-pty booted com.example.desktop-preview
import SwiftUI

final class PointerTouch: UITouch {
    override var type: UITouch.TouchType { .indirectPointer }
    override func location(in view: UIView?) -> CGPoint { CGPoint(x: 5, y: 200) }
}

@main
struct DeskOnScreenCheck: App {
    @State private var pad = PadNav()
    @State private var shell = ShellSettings()
    @State private var desk = DesktopState()
    @State private var notice: String?
    @State private var text = ""
    @State private var asked = false
    private let display = DeskDisplay.shared

    var body: some Scene {
        WindowGroup {
            Group {
                if let view = display.view {
                    DeskOnMonitor(screen: view, press: { pad.dispatch($0) }, useHere: {}, content: desktop.environment(pad).environment(shell)).ignoresSafeArea()
                } else { Color.gray }
            }
            .environment(pad).environment(shell)
            .task { try? await Task.sleep(for: .seconds(1)); await check(); exit(0) }
        }
    }
    private var desktop: some View {
        DesktopScreen(state: desk, status: MenuStatus(controller: true, battery: 0.8), notice: $notice, launch: { print("launch", $0) }) { app in
            if app == .settings {
                SettingsLayout(pane: Binding { desk.pane } set: { desk.pane = $0 }, shown: { _ in true }, cardStatus: "Ready") { PaneForm { DesktopDockPane() } }
            } else {
                VStack { TextField("Search", text: $text).textFieldStyle(.roundedBorder).frame(width: 240); Button("Ask") { asked = true } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .alert("Sure?", isPresented: $asked) { Button("OK") {} }
            }
        }
    }

    @MainActor private func check() async {
        var ok = true
        func expect(_ v: Bool, _ what: String) { print(v ? "ok   \(what)" : "FAILED \(what)"); if !v { ok = false } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        let scene = ShackDeviceScene()!, main = scene.windows[0]
        let fake = PlayDisplayTestWindow(scene); fake.windowLevel = .normal - 1;   // under the device's: touches must come by window, not by place
         fake.rootViewController = UIViewController(); fake.isHidden = false
        let tv = UIView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1920 * fake.bounds.height / fake.bounds.width))
        tv.backgroundColor = .black; tv.clipsToBounds = true
        let k = fake.bounds.width / 1920
        tv.transform = CGAffineTransform(scaleX: k, y: k); tv.center = CGPoint(x: fake.bounds.midX, y: fake.bounds.midY)
        fake.rootViewController!.view.addSubview(tv)
        func shot(_ n: String) {
            let p = UIGraphicsImageRenderer(bounds: tv.bounds).pngData { _ in tv.drawHierarchy(in: tv.bounds, afterScreenUpdates: true) }
            try? p.write(to: URL.documentsDirectory.appending(path: "desk-\(n).png"))
        }
        display.keep(true)
        PlayDisplayTest(tv)
        await wait(1)
        shot("1-start")
        func find<T: UIView>(_ v: UIView, _: T.Type) -> T? { v as? T ?? v.subviews.lazy.compactMap { find($0, T.self) }.first }
        guard let controls = find(main, DeskControls.self) else { print("FAILED no controls"); return }
        let stage = controls.stage
        expect(find(controls, ScreenControls.self) != nil && !tv.subviews.isEmpty, "the desktop is there, the controls are here")
        let z = max(1, tv.bounds.height / 900)   // the desktop's points are larger there (DeskStage)
        func place(_ p: CGPoint) { stage.put(CGPoint(x: p.x * z, y: p.y * z)) }
        func click(_ p: CGPoint) async { place(p); stage.button(0, true); await wait(0.06); stage.button(0, false); await wait(0.5) }
        func drag(_ p: CGPoint, _ dx: CGFloat, _ dy: CGFloat) async {
            place(p); stage.button(0, true)
            for _ in 0..<10 { await wait(0.016); stage.move(dx * z / 10, dy * z / 10) }
            await wait(0.05); stage.button(0, false); await wait(0.4)
        }
        // A real mouse's click, as UIKit sends it: at its place when free, nothing at all while the mouse is locked for the screen.
        let mouse: Set<UITouch> = [PointerTouch()], real = ScreenMouse.locked
        stage.put(CGPoint(x: 700, y: 400))
        ScreenMouse.wanted = true; ScreenMouse.locked = { true }
        controls.touchesBegan(mouse, with: nil); controls.touchesMoved(mouse, with: nil)
        let stayed = stage.at == CGPoint(x: 700, y: 400) && !stage.leftDown
        controls.touchesEnded(mouse, with: nil)
        ScreenMouse.wanted = false; ScreenMouse.locked = real
        controls.touchesBegan(mouse, with: nil)
        let went = stage.at != CGPoint(x: 700, y: 400) && stage.leftDown
        controls.touchesCancelled(mouse, with: nil)
        expect(stayed && went && !stage.leftDown, "a locked mouse's click leaves the arrow where it is \(stayed) \(went)")
        await wait(0.5)
        desk.open(.games)
        await wait(0.6)
        guard let w = desk.stack.frontWindow else { print("FAILED no window"); return }
        func title() -> CGPoint { let f = desk.stack.frontWindow!.frame; return CGPoint(x: f.midX, y: f.minY + 14) }
        let before = w.frame
        let dx: CGFloat = before.minX > 600 ? -90 : 90, dy: CGFloat = before.minY > 180 ? -40 : 40   // it opens where the last run left it
        await drag(title(), dx, dy)
        let after = desk.stack.frontWindow!.frame
        expect(abs(after.minX - before.minX - dx) < 12 && abs(after.minY - before.minY - dy) < 12, "a drag moves a window \(before.origin) \(after.origin)")
        let body = CGRect(x: after.minX, y: after.minY + 34, width: after.width, height: after.height - 34)
        await click(CGPoint(x: body.midX, y: body.midY - 18))
        for c in ["h", "i", "x", "\u{7F}"] { stage.key(0, c, true) }
        await wait(0.3)
        expect(text == "hi", "typing reaches the field: \(text)")
        expect(main.isKeyWindow, "and the device keeps the hardware keyboard")
        shot("2-window")
        stage.key(0, "\r", true)
        await wait(0.3)
        await click(CGPoint(x: body.midX, y: body.midY + 20))
        await wait(0.6)
        expect(asked && main.rootViewController?.presentedViewController != nil, "a question opens on the device")
        main.rootViewController?.dismiss(animated: false); asked = false
        await wait(0.6)
        desk.open(.settings); desk.pane = .desktop
        await wait(0.8)
        let s = desk.stack.frontWindow!.frame
        func scroller(_ v: UIView) -> [UIScrollView] { (v as? UIScrollView).map { [$0] } ?? v.subviews.flatMap(scroller) }
        place(CGPoint(x: s.maxX - s.width * 0.3, y: s.midY))
        let y0 = scroller(tv).map(\.contentOffset.y)
        for _ in 0..<12 { stage.scroll(0, -12); await wait(0.016) }
        await wait(0.6)
        let y1 = scroller(tv).map(\.contentOffset.y)
        expect(zip(y0, y1).contains { $1 > $0 + 60 }, "scrolling \(y0) \(y1)")
        shot("3-settings")
        stage.put(CGPoint(x: tv.bounds.width * 0.9, y: tv.bounds.height * 0.5)); stage.button(1, true); stage.button(1, false)
        await wait(1.2); shot("4-menu")
        stage.key(0, "\u{1B}", true); await wait(0.4)

        var lent: UIView?, calls = 0
        let holder = main.rootViewController!
        PlayDisplayStart(holder) { lent = $0; calls += 1 }
        expect(lent === tv && display.view == nil && tv.subviews.allSatisfy { $0 is UIImageView || $0.subviews.isEmpty }, "a program borrows the screen at once, and the desktop is off it")
        await wait(0.5)
        let open = desk.stack.windows.map(\.frame)
        PlayDisplayStop()
        await wait(0.8)
        expect(lent == nil && calls == 2 && display.view === tv && !tv.subviews.isEmpty && desk.stack.windows.map(\.frame) == open, "and gives it back, windows as they were \(open) \(desk.stack.windows.map(\.frame))")
        PlayDisplayStop()
        expect(display.view === tv, "a second stop takes nothing")
        shot("5-back")
        PlayDisplayStart(holder) { lent = $0 }
        display.keep(false)
        expect(lent === tv, "switched off meanwhile: the program keeps it")
        PlayDisplayStop()
        expect(display.view == nil, "and then it is iOS's")

        lent = nil; calls = 0
        PlayDisplayStart(holder) { lent = $0; calls += 1 }
        PlayDisplayTest(tv)
        PlayDisplayTestLost()
        await wait(1.6)
        expect(lent == nil && calls == 2 && PlayDisplayView() == nil, "unplugged while the app is in front, whatever iOS calls it: the picture comes back to the device \(calls)")
        PlayDisplayStop()
        print(ok ? "desktop on screen ok" : "desktop on screen FAILED")
    }
}
