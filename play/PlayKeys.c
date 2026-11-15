// A USB HID keyboard usage (GameController's GCKeyCode is that number) as the Windows virtual key (winuser.h) of the
// same physical key on a US layout; 0: none. Wine derives scan codes from the virtual key. Declared in PlayInput.h;
// check: host/probe/test_play_keys.m.
int ShackPlayVirtualKey(long u) {
    if (u >= 0x04 && u <= 0x1D) return 'A' + (int)(u - 0x04);            // a...z
    if (u >= 0x1E && u <= 0x26) return '1' + (int)(u - 0x1E);            // 1...9
    if (u >= 0x3A && u <= 0x45) return 0x70 + (int)(u - 0x3A);           // F1...F12
    if (u >= 0x68 && u <= 0x73) return 0x7C + (int)(u - 0x68);           // F13...F24
    if (u >= 0x59 && u <= 0x61) return 0x61 + (int)(u - 0x59);           // keypad 1...9
    switch (u) {
        case 0x27: return '0';   case 0x28: return 0x0D;  /* Return */    case 0x29: return 0x1B;  /* Escape */
        case 0x2A: return 0x08;  /* Backspace */          case 0x2B: return 0x09;  /* Tab */       case 0x2C: return 0x20;  /* Space */
        case 0x2D: return 0xBD;  /* - */   case 0x2E: return 0xBB;  /* = */   case 0x2F: return 0xDB;  /* [ */   case 0x30: return 0xDD;  /* ] */
        case 0x31: return 0xDC;  /* \ */   case 0x33: return 0xBA;  /* ; */   case 0x34: return 0xDE;  /* ' */   case 0x35: return 0xC0;  /* ` */
        case 0x36: return 0xBC;  /* , */   case 0x37: return 0xBE;  /* . */   case 0x38: return 0xBF;  /* / */   case 0x64: return 0xE2;  /* ISO \ */
        case 0x39: return 0x14;  /* Caps Lock */          case 0x46: return 0x2C;  /* Print Screen */
        case 0x47: return 0x91;  /* Scroll Lock */        case 0x48: return 0x13;  /* Pause */
        case 0x49: return 0x2D;  /* Insert */  case 0x4A: return 0x24;  /* Home */  case 0x4B: return 0x21;  /* Page Up */
        case 0x4C: return 0x2E;  /* Delete */  case 0x4D: return 0x23;  /* End */   case 0x4E: return 0x22;  /* Page Down */
        case 0x4F: return 0x27;  /* Right */   case 0x50: return 0x25;  /* Left */  case 0x51: return 0x28;  /* Down */  case 0x52: return 0x26;  /* Up */
        case 0x53: return 0x90;  /* Num Lock */  case 0x54: return 0x6F;  /* keypad / */  case 0x55: return 0x6A;  /* keypad * */
        case 0x56: return 0x6D;  /* keypad - */  case 0x57: return 0x6B;  /* keypad + */  case 0x58: return 0x0D;  /* keypad Enter */
        case 0x62: return 0x60;  /* keypad 0 */  case 0x63: return 0x6E;  /* keypad . */  case 0x65: return 0x5D;  /* Menu */
        // Left and right modifiers as themselves: Wine makes the plain Shift, Control and Alt from them.
        case 0xE0: return 0xA2;  case 0xE1: return 0xA0;  case 0xE2: return 0xA4;  case 0xE3: return 0x5B;   // left Control, Shift, Alt, Command (Windows key)
        case 0xE4: return 0xA3;  case 0xE5: return 0xA1;  case 0xE6: return 0xA5;  case 0xE7: return 0x5C;   // right
    }
    return 0;
}

