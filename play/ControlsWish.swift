// Whether a Mac game shows the touch controls. Without a real pad: the player's setting. With one they are away, until the
// island menu asks for them; that holds until it hides them or a pad comes or goes, and leaves the setting alone.
struct ControlsWish {
    private(set) var setting: Bool   // kept over launches (touchControlsHidden)
    private(set) var realPad = false
    private var besidePad = false
    init(setting: Bool) { self.setting = setting }
    var on: Bool { realPad ? besidePad : setting }
    mutating func set(_ on: Bool) { if realPad { besidePad = on } else { setting = on } }
    mutating func pads(real: Bool) {
        if real != realPad { besidePad = false }
        realPad = real
    }
}
