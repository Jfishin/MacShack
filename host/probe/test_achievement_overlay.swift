// The achievement card over a game (play/AchievementOverlay.swift) in the iOS simulator (a booted one, 35 s): a file that MacShack
// would leave comes up on the device or the TV, takes no touches or keyboard, opens no window, leaves the game's picture where it is,
// and goes. Then the launch option's two. Steam and the network are not used.
//
// S=$(xcrun --sdk iphonesimulator --show-sdk-path); T="-target arm64-apple-ios26.0-simulator"; A=/tmp/AchievementOverlay.app; mkdir -p $A
// clang -fobjc-arc -Ihost -Iplay $=T -isysroot $S -c host/ShackTouchPad.m -o /tmp/ShackTouchPad.o
// clang -fobjc-arc -Ihost -Iplay $=T -isysroot $S -c host/probe/test_windows_splash.m -o /tmp/splash-stubs.o
// swiftc -parse-as-library $=T -sdk $S -Xcc -Ihost -Xcc -Iplay -import-objc-header host/probe/test_windows_splash.h \
//   play/{PlayOverlay,SplashView,ScreenControls,ScreenPointer,ControlsEditor,AchievementCards,AchievementOverlay}.swift \
//   host/{TouchControls,Artwork}.swift host/probe/test_achievement_overlay.swift /tmp/ShackTouchPad.o /tmp/splash-stubs.o -o $A/AchievementOverlay
// sed 's/screen-controls/achievement-overlay/;s/ScreenControls/AchievementOverlay/' host/probe/test_screen_controls.plist > $A/Info.plist
// codesign -fs - $A; xcrun simctl install booted $A
// xcrun simctl launch --console-pty booted com.example.achievement-overlay    (expect `achievement overlay ok`; pictures in its Documents)
import SwiftUI
import UIKit
import notify

@main struct TestApp: App {
    var body: some Scene { WindowGroup { Color.gray.ignoresSafeArea().task { await run() } } }
}

@MainActor private var failed = false
@MainActor private func check(_ ok: Bool, _ what: String) { if !ok { failed = true; print("FAILED: \(what)") } }

@MainActor private func picture(_ view: UIView, _ name: String) {
    let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in view.drawHierarchy(in: view.bounds, afterScreenUpdates: true) }
    try? image.pngData()?.write(to: URL.documentsDirectory.appendingPathComponent(name + ".png"))
}

private final class Said: @unchecked Sendable { var lines: [String] = [] }   // written on the main thread

@MainActor private func run() async {
    guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return check(false, "a window") }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    let game = UITextField(frame: window.bounds)   // has the keyboard, as the game's view does
    game.inputView = UIView()
    game.backgroundColor = UIColor(red: 0.2, green: 0.42, blue: 0.55, alpha: 1)
    window.addSubview(game)
    check(game.becomeFirstResponder(), "the game has the keyboard")
    let tv = UIView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    tv.backgroundColor = .darkGray
    let windows = window.windowScene?.windows.count, before = window.subviews.count, frame = game.frame

    let folder = URL.temporaryDirectory.appendingPathComponent("Achievements"), notice = "com.example.achievement-overlay.notice", said = Said()
    try? FileManager.default.removeItem(at: folder)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func leave(_ card: [String: Any], at: Date = .now) {
        let name = String(format: "%013lld-000000.json", Int64(at.timeIntervalSince1970 * 1000))
        try? JSONSerialization.data(withJSONObject: card).write(to: folder.appendingPathComponent(name), options: .atomic)
        notify_post(notice)
    }
    func waiting() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count ?? 0 }
    leave(["achievement_id": "OLD", "appid": 480, "name": "An earlier game's", "achieved": true], at: .now - 5)
    AchievementOverlay.start(folder: folder, notice: notice, app: 480, over: game) { said.lines.append($0) }
    await wait(1)
    check(window.subviews.count == before && waiting() == 0 && said.lines.isEmpty, "an earlier game's is dropped")

    leave(["achievement_id": "WIN", "appid": 480, "name": "Über den Wolken 雲の上", "description": "Reach the top of the tower without a single fall, then stay there for one whole minute.", "achieved": true])
    await wait(1)
    check(window.subviews.count == before + 1 && said.lines.count == 1, "a card on the device: \(said.lines)")
    let card = window.subviews.last
    check(card?.frame == window.bounds, "laid out over the device: \(String(describing: card?.frame))")
    check(window.hitTest(CGPoint(x: window.bounds.width - 100, y: window.safeAreaInsets.top + 50), with: nil) === game, "touches on it go to the game")
    check(game.isFirstResponder && window.isKeyWindow && window.windowScene?.windows.count == windows, "keyboard and windows are as before")
    check(game.frame == frame, "the game's picture did not move")
    picture(window, "device")
    await wait(5.5)
    check(window.subviews.count == before && game.isFirstResponder, "gone after its five seconds")

    TestScreen(tv)   // a TV has the picture
    AchievementOverlay.test()
    await wait(1.2)
    check(tv.subviews.count == 1 && window.subviews.count == before, "the launch option's unlock, on the TV only")
    let f = tv.subviews.first?.frame ?? .zero
    check(abs(f.width - 1920) < 1 && abs(f.height - 1080) < 1 && abs(f.minX) < 1 && abs(f.minY) < 1, "it fits the TV: \(f)")
    picture(tv, "tv")
    await wait(5.5)
    check(tv.subviews.count == 1 && said.lines.count == 3 && said.lines.last?.contains("3/10") == true, "then its step: \(said.lines)")
    picture(tv, "tv-step")
    await wait(5.5)
    check(tv.subviews.isEmpty && waiting() == 0, "nothing left")
    print(failed ? "achievement overlay FAILED" : "achievement overlay ok")
}
