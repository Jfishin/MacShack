// Mac check for when a Mac game shows the touch controls (play/ControlsWish.swift):
// swiftc -parse-as-library play/ControlsWish.swift host/probe/test_controls_wish.swift -o /tmp/t && /tmp/t
// Expect `controls wish ok`.
@main struct T {
    static func check(_ ok: Bool, _ what: String) { if !ok { fatalError("FAIL " + what) } }
    static func main() {
        var w = ControlsWish(setting: true)
        check(w.on, "shown without a pad")
        w.pads(real: true); check(!w.on, "a pad puts them away")
        w.set(!w.on); check(w.on && w.setting, "Controls shows them beside the pad")   // did nothing but flip the setting (iPad, 12-30)
        w.pads(real: true); check(w.on, "news of the same pad changes nothing")
        w.set(!w.on); check(!w.on && w.setting, "hidden again, the setting as it was")
        w.set(true); w.pads(real: false); check(w.on, "the pad is off: the setting")
        w.pads(real: true); check(!w.on, "a pad that comes back puts them away again")
        w.pads(real: false); w.set(false); check(!w.on && !w.setting, "hidden without a pad is the setting")
        w.pads(real: true); w.set(true); w.pads(real: false); check(!w.on && !w.setting, "and stays that after a pad")
        print("controls wish ok")
    }
}
