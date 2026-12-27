// Simulator check for host/TouchControls.swift: touches in, pad values out (what a game reads). Booted simulator:
// SDK=$(xcrun --sdk iphonesimulator --show-sdk-path); T=arm64-apple-ios26.0-simulator
// clang -c -fobjc-arc -target $T -isysroot $SDK host/ShackTouchPad.m -o /tmp/stp.o && swiftc -parse-as-library -target $T -sdk $SDK \
//   -import-objc-header host/ShackTouchPad.h host/TouchControls.swift host/probe/test_touch_controls.swift /tmp/stp.o \
//   -framework GameController -o /tmp/t && xcrun simctl spawn booted /tmp/t
import UIKit
import GameController
func check(_ ok: Bool, _ what: String, line: Int = #line) { if !ok { print("FAIL \(line): \(what)"); exit(1) } }
func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
func at(_ p: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }

@main enum TouchControlsCheck {
    @MainActor static func main() {
        var ours: GCController?
        _ = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: nil) { n in if ours == nil { ours = n.object as? GCController } }
        ShackTouchPadSetConnected(true)
        guard let pad = ours?.extendedGamepad else { print("FAIL: no pad"); exit(1) }
        let v = TouchControlsView(frame: CGRect(x: 0, y: 0, width: 956, height: 440))
        v.layoutIfNeeded()
        // The layout's centres for a 956 x 440 view (host/TouchControls.swift tables)
        let face = CGPoint(x: 0.84 * 956, y: 0.55 * 440)
        let A = CGPoint(x: face.x, y: face.y + 50), X = CGPoint(x: face.x - 50, y: face.y), Y = CGPoint(x: face.x, y: face.y - 50)
        let left = CGPoint(x: 0.14 * 956, y: 0.55 * 440), right = CGPoint(x: 0.71 * 956, y: 0.80 * 440), dpad = CGPoint(x: 0.29 * 956, y: 0.80 * 440)
        let RT = CGPoint(x: 0.94 * 956, y: 0.10 * 440)

        check(v.point(inside: A, with: nil) && v.point(inside: CGPoint(x: 478, y: 220), with: nil), "a finger beside the controls does not reach the game")
        v.letsTouchesBy = true
        check(v.point(inside: A, with: nil) && !v.point(inside: CGPoint(x: 478, y: 220), with: nil), "unless it is let by")
        v.begin(1, at: A); spin(); check(pad.buttonA.isPressed, "A pressed")
        v.end(1); spin(); check(!pad.buttonA.isPressed, "A released")

        v.begin(2, at: at(left, 58, 0)); spin(); check(pad.leftThumbstick.xAxis.value == 1 && pad.leftThumbstick.yAxis.value == 0, "stick at ring edge")
        v.move(2, to: at(left, 116, 0)); spin(); check(pad.leftThumbstick.xAxis.value == 1, "stick clamped past the ring")
        v.move(2, to: at(left, 0, -29)); spin(); check(pad.leftThumbstick.xAxis.value == 0 && pad.leftThumbstick.yAxis.value == 0.5, "stick up is +y")
        v.end(2); spin(); check(pad.leftThumbstick.xAxis.value == 0 && pad.leftThumbstick.yAxis.value == 0, "stick recentres")

        v.begin(3, at: at(dpad, -30, -30)); spin(); check(pad.dpad.left.isPressed && pad.dpad.up.isPressed && !pad.dpad.right.isPressed, "d-pad up-left")
        v.move(3, to: at(dpad, 0, 40)); spin(); check(pad.dpad.down.isPressed && !pad.dpad.left.isPressed && !pad.dpad.up.isPressed, "d-pad slides to down")
        v.end(3)

        v.begin(4, at: X); spin(); check(pad.buttonX.isPressed, "X pressed")
        v.move(4, to: Y); spin(); check(!pad.buttonX.isPressed && pad.buttonY.isPressed, "slide X to Y")
        v.end(4); spin(); check(!pad.buttonY.isPressed, "Y released")

        v.begin(5, at: at(left, 0, 58)); v.begin(6, at: RT); v.begin(7, at: at(right, 48, 0)); spin()
        check(pad.leftThumbstick.yAxis.value == -1 && pad.rightTrigger.value == 1 && pad.rightThumbstick.xAxis.value == 1, "three touches at once")
        v.begin(8, at: at(RT, 3, 3)); v.end(6); spin(); check(pad.rightTrigger.isPressed, "a button stays held while any touch holds it")
        v.end(5); v.end(7); v.end(8); spin()
        check(pad.leftThumbstick.yAxis.value == 0 && !pad.rightTrigger.isPressed && pad.rightThumbstick.xAxis.value == 0, "all released")
        v.begin(9, at: CGPoint(x: 478, y: 220)); spin(); check(!pad.buttonA.isPressed && pad.leftThumbstick.xAxis.value == 0, "a touch off the controls does nothing")

        let steam = CGPoint(x: 478, y: 44)
        func press(_ key: Int) -> Bool { v.layoutIfNeeded(); v.begin(key, at: steam); spin(); let on = pad.buttonHome?.isPressed ?? false; v.end(key); spin(); return on }
        check(!v.point(inside: steam, with: nil) && !press(10), "no STEAM button without Steam")
        TouchControlsView.steamIsGuide = true
        check(press(11) && pad.buttonHome?.isPressed == false, "STEAM is Guide over Steam")
        var opened = 0
        TouchControlsView.steamAction = { opened += 1 }
        check(!press(12) && opened == 1, "over a game it opens Steam's menu, once, and is no Guide")
        TouchControlsView.steamAction = nil; TouchControlsView.steamIsGuide = false; v.layoutIfNeeded()
        check(!v.point(inside: steam, with: nil), "and it goes")

        func ticks(_ what: () -> Void) -> Int { let n = TouchControlsView.ticks; what(); return TouchControlsView.ticks - n }
        check(ticks { v.begin(20, at: X); v.move(20, to: at(X, 2, 0)) } == 1 && ticks { v.move(20, to: Y) } == 1 && ticks { v.end(20) } == 0, "a tick for X, one for Y, none for letting go")
        check(ticks { v.begin(21, at: left) } == 1 && ticks { v.move(21, to: at(left, 40, 0)) } == 1 && ticks { v.move(21, to: at(left, 45, 5)) } == 0, "left stick: taken, then right")
        check(ticks { v.move(21, to: at(left, 30, -33)) } == 0 && ticks { v.move(21, to: at(left, 0, -40)) } == 1 && ticks { v.move(21, to: at(left, -40, 0)) } == 1, "a diagonal is quiet, up and left tick")
        v.end(21)
        check(ticks { v.begin(22, at: right); v.move(22, to: at(right, 40, 0)); v.move(22, to: at(right, 0, 40)) } == 1, "right stick: only when taken")
        v.end(22)

        // A phone held upright: every control on the screen, none over another
        v.frame = CGRect(x: 0, y: 0, width: 402, height: 766)
        TouchControlsView.steamIsGuide = true; v.layoutIfNeeded()
        let shown = v.subviews.filter { !$0.isHidden && $0.frame.width >= 36 }
        for (i, a) in shown.enumerated() {
            check(v.bounds.insetBy(dx: 4, dy: 4).contains(a.frame), "on the screen: \(a.frame)")
            for b in shown[(i + 1)...] where abs(a.center.x - b.center.x) + abs(a.center.y - b.center.y) > 1 {
                let gap = hypot(a.center.x - b.center.x, a.center.y - b.center.y), round = (min(a.frame.width, a.frame.height) + min(b.frame.width, b.frame.height)) / 2
                check(!a.frame.intersects(b.frame) || gap >= round - 1, "apart: \(a.frame) \(b.frame)")
            }
        }

        // The player's layout: moved, resized, kept, off the island menu's strip and on the screen
        TouchControlsView.steamIsGuide = false
        v.frame = CGRect(x: 0, y: 0, width: 956, height: 440)
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        PadLayouts.group = folder
        var mine = PadLayout(name: "Mine")
        mine.wide = ["faces": .init(x: 0.5, y: 0.5, size: 1.5), "left": .init(size: 1.4), "dpad": .init(x: 0, y: 0.5, size: 1), "RT": .init(x: 2, y: -1, size: 1)]
        PadLayouts.keep(.init(saved: [mine], picked: "Mine"))
        v.layoutIfNeeded()
        v.begin(30, at: CGPoint(x: 478, y: 220 + 75)); spin(); check(pad.buttonA.isPressed, "A where its larger group is now")
        v.move(30, to: CGPoint(x: 478 + 75, y: 220)); spin(); check(pad.buttonB.isPressed && !pad.buttonA.isPressed, "and B beside it")
        v.end(30)
        v.begin(31, at: at(left, 58 * 1.4, 0)); spin(); check(abs(pad.leftThumbstick.xAxis.value - 1) < 0.01, "a larger stick in its old place goes further")
        v.move(31, to: at(left, 58 * 0.7, 0)); spin(); check(abs(pad.leftThumbstick.xAxis.value - 0.5) < 0.01, "half way"); v.end(31)
        check(v.centre(.L3).y < left.y - 58 * 1.4, "L3 stays on top of its stick")
        check(!v.frame(of: .dpad).intersects(TouchControlsView.menuStrips(in: v.bounds)[0]) && v.bounds.contains(v.frame(of: .RT)), "nothing goes where it can't be reached")
        let spot = v.spot(.dpad, at: CGPoint(x: 400, y: 200)); check(abs(spot.x! * 956 - 400) < 0.01 && spot.size == 1, "a dragged control's place")
        PadLayouts.group = nil; PadLayouts.keep(.init()); PadLayouts.group = folder
        check(PadLayouts.all.current == mine, "kept in the file, for the other app")
        var names = PadLayouts.all
        names.rename("Mine"); check(names.picked == "Mine", "its own name again")
        names.saved.append(PadLayout(name: "Two")); names.rename("Two"); check(names.picked == "Two 2" && names.current?.wide == mine.wide, "a taken name gets a number")
        PadLayouts.keep(.init()); v.layoutIfNeeded()
        v.begin(32, at: A); spin(); check(pad.buttonA.isPressed, "MacShack's own layout again"); v.end(32); spin()
        print("touch controls ok")

    }
}
