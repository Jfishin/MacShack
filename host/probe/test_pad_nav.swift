// Mac check: swiftc -parse-as-library host/PadNav.swift host/probe/test_pad_nav.swift -o /tmp/t && /tmp/t
// expect `pad nav ok`.
import Foundation

@main struct TestPadNav {
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); exit(1) } }
    @MainActor static func main() {
        let pad = PadNav()
        var gotA: [PadNav.Press] = [], gotB: [PadNav.Press] = []
        let a = UUID(), b = UUID()
        pad.push(a) { gotA.append($0); return true }                       // takes everything
        pad.push(b) { p in guard p == .b else { return false }; gotB.append(p); return true }

        pad.dispatch(.a)
        check(gotA.isEmpty && gotB.isEmpty, "the first press only shows the focus")
        check(pad.active, "and turns it on")

        pad.dispatch(.a)
        check(gotA == [.a], "A reaches the older handler when the newer one passes")
        pad.dispatch(.b)
        check(gotB == [.b] && gotA == [.a], "the newest handler gets B first and keeps it")

        pad.remove(b)
        pad.dispatch(.b)
        check(gotA == [.a, .b], "a removed handler hears nothing")

        pad.dispatch(.menu)
        check(gotA.last == .menu, "the Menu button is a press")
        print("pad nav ok")
    }
}
