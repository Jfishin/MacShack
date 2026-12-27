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
        check(PadLayouts.current == mine, "kept in the file, for the other app")
        var names = PadLayouts.all
        names.games = ["Hades": "Mine", "Celeste": "Keyboard Default"]
        names.rename("Mine", "Mine"); check(names.picked == "Mine", "its own name again")
        names.saved.append(PadLayout(name: "Two")); names.rename("Mine", "Two"); check(names.picked == "Two 2" && names.layout(for: nil).wide == mine.wide, "a taken name gets a number")
        names.rename("Two", "Keyboard Default"); check(names.saved[1].name == "Keyboard Default 2", "MacShack's own names are taken")
        check(names.layout(for: "Hades").name == "Two 2" && names.layout(for: "Celeste").keys != nil && names.layout(for: "Other").name == "Two 2", "a game keeps its own through a new name")
        names.delete("Two 2"); check(names.picked == nil && names.layout(for: "Hades") == .pad && names.games == ["Celeste": "Keyboard Default"], "a deleted one is nowhere picked")
        let old = try! JSONDecoder().decode(PadLayouts.All.self, from: Data(#"{"saved":[{"name":"Old","wide":{},"tall":{}}],"picked":"Old"}"#.utf8))
        var renamed = PadLayouts.All(); renamed.games = ["Hades": "MacShack Keys"]; renamed.picked = "MacShack Controller"
        check(renamed.layout(for: "Hades") == .keyboard && renamed.layout(for: nil) == .pad, "the defaults' first names")
        check(old.layout(for: "Hades").name == "Old" && old.saved[0].keys == nil, "a file from before keys")
        PadLayouts.keep(.init()); v.layoutIfNeeded()
        v.begin(32, at: A); spin(); check(pad.buttonA.isPressed, "MacShack's own layout again"); v.end(32); spin()

        // Keys: only with something to type into; held together, slid over, and nothing of the pad
        PadLayouts.game = "Hades"
        PadLayouts.pick("Keyboard Default")
        check(PadLayouts.current == .pad && !TouchControlsView.isKeys && !PadLayouts.choices.contains("Keyboard Default"), "over Steam it stays a controller")
        var said: [String] = []
        TouchControlsView.input = KeyInput(key: { said.append(String($0, radix: 16) + $1 + ($2 ? "+" : "-")) }, button: { said.append("b\($0)" + ($1 ? "+" : "-")) }, move: { said.append("m\(Int($0)) \(Int($1))") })
        func heard(_ want: [String], _ what: String, line: Int = #line) { check(said == want, "\(what): \(said)", line: line); said = [] }
        func key(_ id: Int) -> CGPoint { v.centre(.init(key: id)) }
        PadLayouts.game = "Other"; check(!TouchControlsView.isKeys, "another game has its own")
        PadLayouts.game = "Hades"; check(TouchControlsView.isKeys, "this one has keys")
        v.letsTouchesBy = false; v.layoutIfNeeded()
        check(!v.point(inside: CGPoint(x: 478, y: 60), with: nil) && v.point(inside: key(Keys.wasd), with: nil), "a finger beside the keys is the game's")
        let cross = key(Keys.wasd)
        v.begin(40, at: CGPoint(x: cross.x, y: cross.y - 50)); heard(["1aw+"], "W")
        v.move(40, to: CGPoint(x: cross.x + 40, y: cross.y - 40)); heard(["7d+"], "and D")
        v.begin(41, at: key(0xE1)); v.begin(42, at: key(0x08)); heard(["e1+", "8E+"], "Shift and e")
        v.end(41); heard(["e1-"], "Shift up"); v.isHidden = true; check(said.count == 3 && Set(said) == ["1aw-", "7d-", "8e-"], "hidden, all are let go: \(said)"); said = []; v.isHidden = false
        v.begin(43, at: key(Keys.left)); v.end(43); v.begin(43, at: key(Keys.right)); v.end(43); heard(["b0+", "b0-", "b1+", "b1-"], "both clicks")
        let mouse = key(Keys.mouse)
        v.begin(44, at: mouse, 1); v.move(44, to: CGPoint(x: mouse.x + 12, y: mouse.y)); v.end(44, 1.1); heard(["m22 0"], "the mouse pad moves, and that is no click")
        v.begin(45, at: mouse, 2); v.end(45, 2.1); RunLoop.main.run(until: Date().addingTimeInterval(0.2)); heard(["b0+", "b0-"], "its tap is one")
        check(!pad.buttonA.isPressed && pad.leftThumbstick.yAxis.value == 0, "the pad is at rest")
        v.begin(46, at: key(0x2C)); PadLayouts.pick("Controller Default"); v.layoutIfNeeded(); heard(["2c +", "2c -"], "another layout lets go of the old one's")
        v.begin(47, at: A); spin(); check(pad.buttonA.isPressed, "and is a controller again"); v.end(47)
        PadLayouts.pick("Keyboard Default")
        for size in [CGSize(width: 956, height: 440), CGSize(width: 1376, height: 980), CGSize(width: 402, height: 766)] {   // Keyboard Default: on the screen, apart, clear of the menu
            v.frame = CGRect(origin: .zero, size: size); v.layoutIfNeeded()
            let all = Keys.starter.map { ($0, v.frame(of: .init(key: $0))) }
            for (i, a) in all.enumerated() {
                check(v.bounds.contains(a.1), "\(size): \(Keys.name(a.0)) on the screen \(a.1)")
                if size.width > size.height { check(!TouchControlsView.menuStrips(in: v.bounds).contains { $0.intersects(a.1) }, "\(size): \(Keys.name(a.0)) over the menu \(a.1)") }
                for b in all[(i + 1)...] { check(!a.1.intersects(b.1), "\(size): \(Keys.name(a.0)) \(a.1) over \(Keys.name(b.0)) \(b.1)") }
            }
        }
        // W A S D as a joystick: the same keys, held as long as the finger is, however far it goes
        v.frame = CGRect(x: 0, y: 0, width: 956, height: 440)
        var stick = PadLayouts.All(); stick.saved = [PadLayout(name: "Stick", keys: Keys.starter, sticks: [Keys.wasd])]; stick.pick("Stick", for: "Hades")
        PadLayouts.keep(stick); v.layoutIfNeeded(); said = []
        let lever = key(Keys.wasd)
        v.begin(50, at: lever); heard([], "at rest in the middle"); v.move(50, to: CGPoint(x: lever.x + 30, y: lever.y)); heard(["7d+"], "D")
        v.move(50, to: CGPoint(x: lever.x + 200, y: lever.y - 200)); heard(["1aw+"], "up and right, past the ring"); v.end(50); check(Set(said) == ["7d-", "1aw-"], "let go: \(said)"); said = []
        v.begin(51, at: CGPoint(x: lever.x, y: lever.y + 50)); heard(["16s+"], "S"); TouchControlsView.isEditing = true; heard(["16s-"], "the editor opens"); check(v.alpha == 0, "and shows its own")
        TouchControlsView.isEditing = false; check(v.alpha == 1, "and they are back"); v.end(51)
        // A key that is deleted takes its place, size and joystick with it
        var cut = PadLayout(name: "Cut", keys: Keys.starter, sticks: [Keys.wasd], wide: ["key\(Keys.wasd)": .init(x: 0.5, y: 0.5), "key8": .init(size: 1.5)], tall: ["key\(Keys.wasd)": .init(size: 0.7)])
        cut.remove(key: Keys.wasd)
        check(cut.keys == Keys.starter.filter { $0 != Keys.wasd } && cut.sticks == [] && cut.wide == ["key8": .init(size: 1.5)] && cut.tall.isEmpty, "a deleted key: \(cut)")
        // What the other app wrote meanwhile stays when one is picked here; a file that can't be read is not an empty one
        var others = PadLayouts.all; others.saved.append(PadLayout(name: "Made in a game")); others.pick("Made in a game", for: "Celeste")
        let place = folder.appendingPathComponent("Controls/layouts.json")
        try! JSONEncoder().encode(others).write(to: place)
        PadLayouts.pick("Keyboard Default")
        check(PadLayouts.all.saved.contains { $0.name == "Made in a game" } && PadLayouts.all.layout(for: "Celeste").name == "Made in a game" && PadLayouts.all.layout(for: "Hades") == .keyboard, "the other app's layouts stay")
        try! Data("{".utf8).write(to: place); PadLayouts.reload(); check(PadLayouts.all.saved.count == others.saved.count, "an unreadable file")
        print("touch controls ok")

    }
}
