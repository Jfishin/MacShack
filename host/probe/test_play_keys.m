// Mac check: a hardware keyboard's keys as Windows virtual keys (play/PlayKeys.c).
//   clang play/PlayKeys.c host/probe/test_play_keys.m -framework Foundation -o /tmp/t && /tmp/t
// Expect `play keys ok`.
#import <Foundation/Foundation.h>
int ShackPlayVirtualKey(long hidUsage);

int main(void) {
    // USB HID keyboard usage -> Windows virtual key (winuser.h)
    static const struct { long usage; int vk; const char *name; } keys[] = {
        {0x04, 'A', "a"}, {0x1D, 'Z', "z"}, {0x1A, 'W', "w"}, {0x1E, '1', "1"}, {0x26, '9', "9"}, {0x27, '0', "0"},
        {0x28, 0x0D, "Return"}, {0x29, 0x1B, "Escape"}, {0x2C, 0x20, "Space"}, {0x2B, 0x09, "Tab"}, {0x2A, 0x08, "Backspace"},
        {0x4F, 0x27, "Right"}, {0x50, 0x25, "Left"}, {0x51, 0x28, "Down"}, {0x52, 0x26, "Up"},
        {0x3A, 0x70, "F1"}, {0x45, 0x7B, "F12"}, {0x68, 0x7C, "F13"},
        {0xE0, 0xA2, "left Control"}, {0xE1, 0xA0, "left Shift"}, {0xE2, 0xA4, "left Alt"},
        {0xE4, 0xA3, "right Control"}, {0xE5, 0xA1, "right Shift"}, {0xE6, 0xA5, "right Alt"},
        {0x59, 0x61, "keypad 1"}, {0x62, 0x60, "keypad 0"}, {0x4C, 0x2E, "Delete"},
        {0x00, 0, "none"}, {0x03, 0, "error"}, {0x32, 0, "ISO #"}, {0x1000, 0, "out of range"},
    };
    int failed = 0;
    for (size_t i = 0; i < sizeof keys / sizeof *keys; i++)
        if (ShackPlayVirtualKey(keys[i].usage) != keys[i].vk) {
            printf("FAILED %s: usage 0x%lx gave 0x%x, expected 0x%x\n", keys[i].name, keys[i].usage, ShackPlayVirtualKey(keys[i].usage), keys[i].vk);
            failed = 1;
        }
    if (!failed) printf("play keys ok\n");
    return failed;
}
