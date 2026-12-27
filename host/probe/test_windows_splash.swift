// A Windows game's start screen (play/PlayOverlay.swift, SplashView.swift) in the iOS simulator (a booted one, 25 s): it fills
// the device, moves to a TV and back, takes no touches, stays 6 s from its start at least, then goes; a launcher
// ends it at once; with a TV coming it is never on the device first.
//
// S=$(xcrun --sdk iphonesimulator --show-sdk-path); T="-target arm64-apple-ios26.0-simulator"; A=/tmp/WindowsSplash.app; mkdir -p $A
// clang -fobjc-arc -Ihost -Iplay $=T -isysroot $S -c host/ShackTouchPad.m -o /tmp/ShackTouchPad.o
// clang -fobjc-arc -Ihost -Iplay $=T -isysroot $S -c host/probe/test_windows_splash.m -o /tmp/splash-stubs.o
// swiftc -parse-as-library $=T -sdk $S -Xcc -Ihost -Xcc -Iplay -import-objc-header host/probe/test_windows_splash.h \
//   play/{PlayOverlay,SplashView,ScreenControls,ScreenPointer,ControlsEditor}.swift host/{TouchControls,Artwork}.swift \
//   host/probe/test_windows_splash.swift /tmp/ShackTouchPad.o /tmp/splash-stubs.o -o $A/WindowsSplash
// sed 's/screen-controls/windows-splash/;s/ScreenControls/WindowsSplash/' host/probe/test_screen_controls.plist > $A/Info.plist
// codesign -fs - $A; xcrun simctl install booted $A
// xcrun simctl launch --console-pty booted com.example.windows-splash    (expect `windows splash ok`; pictures in its Documents)
import SwiftUI
import UIKit

@main struct TestApp: App {
    var body: some Scene { WindowGroup { Color.gray.ignoresSafeArea().task { await run() } } }
}

@MainActor private var failed = false
@MainActor private func check(_ ok: Bool, _ what: String) { if !ok { failed = true; print("FAILED: \(what)") } }

@MainActor private func picture(_ view: UIView, _ name: String) {
    let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in view.drawHierarchy(in: view.bounds, afterScreenUpdates: true) }
    try? image.pngData()?.write(to: URL.documentsDirectory.appendingPathComponent(name + ".png"))
}

@MainActor private func run() async {
    guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return check(false, "a window") }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    let device = UIView(frame: window.bounds), tv = UIView(frame: CGRect(x: 0, y: 0, width: 1280, height: 720))
    let art = URL.documentsDirectory.appendingPathComponent("icon.png")
    try? UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { c in
        UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
    }.pngData()?.write(to: art)
    window.addSubview(device)
    window.addSubview(tv)
    tv.isHidden = true

    WindowsSplash.show(name: "The Messenger", picture: art.path, on: device, screenComing: false)
    check(device.subviews.count == 1 && device.subviews[0].frame == device.bounds, "it fills the device")
    check(device.hitTest(CGPoint(x: 50, y: 50), with: nil) === device, "touches go through")
    await wait(1)
    picture(device, "device")

    TestScreen(tv)   // the TV comes
    tv.isHidden = false
    WindowsSplash.move(to: tv)
    check(device.subviews.isEmpty && tv.subviews.count == 1, "it moves to the TV")
    let f = tv.subviews.first?.frame ?? .zero
    check(abs(f.width - 1280) < 1 && abs(f.height - 720) < 1 && abs(f.minX) < 1 && abs(f.minY) < 1, "it fills the TV: \(f)")
    WindowsSplash.setMessage(nil)
    await wait(1)
    picture(tv, "tv")
    TestScreen(nil)
    WindowsSplash.move(to: device)
    check(tv.subviews.isEmpty && device.subviews.first?.frame == device.bounds, "and back: \(String(describing: device.subviews.first?.frame))")

    WindowsSplash.firstFrame()   // 2 s after its start: 4 s to go
    await wait(2.5)
    check(device.subviews.count == 1, "6 s in all at least")
    await wait(3)
    check(device.subviews.isEmpty, "gone after the first picture")
    WindowsSplash.end(after: 0)   // the 60 s are over, or another picture: nothing left to do
    WindowsSplash.move(to: device)
    check(device.subviews.isEmpty, "it stays gone")

    WindowsSplash.show(name: "A launcher", picture: nil, on: device, screenComing: false)
    await wait(0.5)
    check(device.subviews.count == 1, "a second one")
    WindowsSplash.end(after: 0)
    await wait(1.5)
    check(device.subviews.isEmpty, "a launcher ends it at once")

    WindowsSplash.show(name: "On a TV", picture: nil, on: device, screenComing: true)
    await wait(1)
    check(device.subviews.isEmpty, "nothing on the device while a TV is coming")
    TestScreen(tv)
    WindowsSplash.move(to: tv)
    await wait(2.5)
    check(device.subviews.isEmpty && tv.subviews.count == 1, "on the TV only")
    WindowsSplash.end(after: 0)
    await wait(1)
    TestScreen(nil)
    WindowsSplash.show(name: "No TV after all", picture: nil, on: device, screenComing: true)
    await wait(3.5)
    check(device.subviews.count == 1, "on the device after 3 s without one")
    print(failed ? "windows splash FAILED" : "windows splash ok")
}
