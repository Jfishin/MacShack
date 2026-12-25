#import "PlaySetup.h"

// One argument as Windows' CommandLineToArgvW reads it back: quoted when it holds a space, a tab or a quote, with a
// quote escaped and the backslashes before a quote (or the closing one) doubled.
static NSString *WindowsArgument(NSString *a) {
    if (a.length && [a rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\""]].location == NSNotFound) return a;
    NSMutableString *o = [NSMutableString stringWithString:@"\""];
    NSUInteger slashes = 0;
    for (NSUInteger i = 0; i < a.length; i++) {
        unichar c = [a characterAtIndex:i];
        if (c == '\\') { slashes++; [o appendString:@"\\"]; continue; }
        if (c == '"') for (NSUInteger k = 0; k <= slashes; k++) [o appendString:@"\\"];
        slashes = 0;
        [o appendFormat:@"%C", c];
    }
    for (NSUInteger k = 0; k < slashes; k++) [o appendString:@"\\"];
    [o appendString:@"\""];
    return o;
}

// A path in one form: standardized, and without the /private that /var/... paths carry. Foundation strips /private only
// from a path that exists, so one for a folder not made yet (nile's SDK folder) would otherwise not match its link.
static NSString *PlainPath(NSString *path) {
    path = path.stringByStandardizingPath;
    return [path hasPrefix:@"/private/var/"] ? [path substringFromIndex:8] : path;
}

// A unix path as the Windows path it is reached by through `links`, or nil.
static NSString *WindowsPath(NSString *path, NSArray<NSArray<NSString *> *> *links) {
    path = PlainPath(path);
    for (NSArray<NSString *> *link in links) {
        if (link.count != 2) continue;
        NSString *folder = PlainPath(link[0]);
        if ([path isEqualToString:folder]) return link[1];
        if ([path hasPrefix:[folder stringByAppendingString:@"/"]])
            return [NSString stringWithFormat:@"%@\\%@", link[1], [[path substringFromIndex:folder.length + 1] stringByReplacingOccurrencesOfString:@"/" withString:@"\\"]];
    }
    return nil;
}

NSString *PlayAmazonFuelParent(NSString *path, NSString *home) {
    NSData *data = path.length ? [NSData dataWithContentsOfFile:path] : nil;
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id fuel = [json isKindOfClass:NSDictionary.class] ? json[@"FUEL_DIR"] : nil;
    if (![fuel isKindOfClass:NSString.class] || !home.length) return nil;
    NSString *parent = PlainPath([fuel stringByDeletingLastPathComponent]);
    return [parent hasPrefix:[PlainPath(home) stringByAppendingString:@"/"]] ? parent : nil;
}

NSArray<NSString *> *PlayAmazonKeys(void) {
    return @[@"FUEL_DIR", @"AMAZON_GAMES_SDK_PATH", @"AMAZON_GAMES_FUEL_ENTITLEMENT_ID",
             @"AMAZON_GAMES_FUEL_PRODUCT_SKU", @"AMAZON_GAMES_FUEL_DISPLAY_NAME"];
}

NSDictionary<NSString *, NSString *> *PlayAmazonEnvironment(NSString *path, NSArray<NSArray<NSString *> *> *links, NSUInteger *leftOut) {
    if (leftOut) *leftOut = 0;
    NSData *data = path.length ? [NSData dataWithContentsOfFile:path] : nil;
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![parsed isKindOfClass:NSDictionary.class]) return @{};
    NSMutableDictionary<NSString *, NSString *> *env = [NSMutableDictionary dictionary];
    for (NSString *key in PlayAmazonKeys()) {
        NSString *value = parsed[key];
        if (![value isKindOfClass:NSString.class]) continue;
        if ([key isEqualToString:@"FUEL_DIR"] || [key isEqualToString:@"AMAZON_GAMES_SDK_PATH"]) {
            value = WindowsPath(value, links);
            if (!value) { if (leftOut) (*leftOut)++; continue; }
        }
        env[key] = value;
    }
    return env;
}

// An argument's unix path: the whole argument when it names something that exists, or a Z:\ path at its start or after
// its first = (Heroic's GOG setup hands the installer /DIR=Z:\...). Unmapped ones stay as they were.
static NSString *MappedArgument(NSString *a, NSArray<NSArray<NSString *> *> *links) {
    if ([a hasPrefix:@"/"] && [NSFileManager.defaultManager fileExistsAtPath:a]) return WindowsPath(a, links) ?: a;
    NSRange eq = [a rangeOfString:@"="];
    NSUInteger at = eq.location == NSNotFound ? 0 : NSMaxRange(eq);
    if (a.length >= at + 3 && [[a substringWithRange:NSMakeRange(at, 3)] caseInsensitiveCompare:@"Z:\\"] == NSOrderedSame) {
        NSString *unix = [[a substringFromIndex:at + 2] stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
        NSString *mapped = WindowsPath(unix, links);
        if (mapped) return [[a substringToIndex:at] stringByAppendingString:mapped];
    }
    return a;
}

static NSString *RegString(NSString *s) {
    return [[s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
}

static NSString *RegHex(NSString *kind, NSData *bytes) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    const uint8_t *b = bytes.bytes;
    for (NSUInteger i = 0; i < bytes.length; i++) [parts addObject:[NSString stringWithFormat:@"%02x", b[i]]];
    return [NSString stringWithFormat:@"%@:%@", kind, [parts componentsJoinedByString:@","]];
}

static NSData *UTF16Z(NSArray<NSString *> *strings) {
    NSMutableData *d = [NSMutableData data];
    uint16_t zero = 0;
    for (NSString *s in strings) {
        [d appendData:[s dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
        [d appendBytes:&zero length:2];
    }
    return d;
}

static BOOL ParseNumber(NSString *text, unsigned long long *value) {
    NSScanner *scanner = [NSScanner scannerWithString:text ?: @"0"];
    BOOL ok = [text.lowercaseString hasPrefix:@"0x"] ? [scanner scanHexLongLong:value] : [scanner scanUnsignedLongLong:value];
    return ok && scanner.isAtEnd;
}

// `reg add` as .reg text, or nil with *error. Roots as reg.exe spells them; /reg:32 puts HKLM\Software's keys in the
// 32-bit view (Wow6432Node), as reg.exe does in a 64-bit prefix.
static NSString *RegText(NSArray<NSString *> *argv, NSString **error) {
    if (argv.count < 3) { *error = @"reg add without a key"; return nil; }
    NSString *key = argv[2];
    NSDictionary *roots = @{@"HKLM": @"HKEY_LOCAL_MACHINE", @"HKCU": @"HKEY_CURRENT_USER", @"HKCR": @"HKEY_CLASSES_ROOT",
                            @"HKU": @"HKEY_USERS", @"HKCC": @"HKEY_CURRENT_CONFIG"};
    NSRange slash = [key rangeOfString:@"\\"];
    NSString *root = (slash.location == NSNotFound ? key : [key substringToIndex:slash.location]).uppercaseString;
    NSString *rest = slash.location == NSNotFound ? @"" : [key substringFromIndex:slash.location];
    if (roots[root]) root = roots[root];
    if (![roots.allValues containsObject:root]) { *error = [@"reg add: unknown root in " stringByAppendingString:key]; return nil; }
    NSString *name = nil, *type = nil, *data = nil, *separator = @"\\0";
    BOOL view32 = NO;
    for (NSUInteger i = 3; i < argv.count; i++) {
        NSString *o = argv[i].lowercaseString;
        BOOL more = i + 1 < argv.count;
        if ([o isEqualToString:@"/v"] && more) name = argv[++i];
        else if ([o isEqualToString:@"/ve"]) name = @"";
        else if ([o isEqualToString:@"/t"] && more) type = argv[++i].uppercaseString;
        else if ([o isEqualToString:@"/d"] && more) data = argv[++i];
        else if ([o isEqualToString:@"/s"] && more) separator = argv[++i];
        else if ([o isEqualToString:@"/reg:32"]) view32 = YES;
        else if (!([o isEqualToString:@"/f"] || [o isEqualToString:@"/reg:64"])) { *error = [@"reg add: unknown option " stringByAppendingString:argv[i]]; return nil; }
    }
    if (view32 && [root isEqualToString:@"HKEY_LOCAL_MACHINE"] && [rest.lowercaseString hasPrefix:@"\\software\\"] &&
        ![rest.lowercaseString hasPrefix:@"\\software\\wow6432node"])
        rest = [@"\\Software\\Wow6432Node" stringByAppendingString:[rest substringFromIndex:9]];
    NSMutableString *text = [NSMutableString stringWithFormat:@"Windows Registry Editor Version 5.00\r\n\r\n[%@%@]\r\n", root, rest];
    if (!name && (type || data)) name = @"";   // reg add <key> /d x sets the key's default value
    if (name) {
        NSString *value;
        if (!type || [type isEqualToString:@"REG_SZ"]) value = [NSString stringWithFormat:@"\"%@\"", RegString(data ?: @"")];
        else if ([type isEqualToString:@"REG_EXPAND_SZ"]) value = RegHex(@"hex(2)", UTF16Z(@[data ?: @""]));
        else if ([type isEqualToString:@"REG_MULTI_SZ"]) {
            NSArray *parts = data.length ? [data componentsSeparatedByString:separator] : @[];
            NSMutableData *d = [UTF16Z(parts) mutableCopy];
            uint16_t zero = 0;
            [d appendBytes:&zero length:2];
            value = RegHex(@"hex(7)", d);
        } else if ([type isEqualToString:@"REG_DWORD"] || [type isEqualToString:@"REG_QWORD"]) {
            unsigned long long n = 0;
            if (!ParseNumber(data, &n)) { *error = [@"reg add: not a number: " stringByAppendingString:data]; return nil; }
            if ([type isEqualToString:@"REG_DWORD"]) value = [NSString stringWithFormat:@"dword:%08x", (unsigned)n];
            else value = RegHex(@"hex(b)", [NSData dataWithBytes:&n length:8]);   // little-endian, as the CPU keeps it
        } else if ([type isEqualToString:@"REG_BINARY"] || [type isEqualToString:@"REG_NONE"]) {
            NSMutableData *d = [NSMutableData data];
            for (NSUInteger i = 0; i + 1 < data.length; i += 2) {
                unsigned byte = 0;
                if (![[NSScanner scannerWithString:[data substringWithRange:NSMakeRange(i, 2)]] scanHexInt:&byte]) { *error = @"reg add: not hex"; return nil; }
                uint8_t b = (uint8_t)byte;
                [d appendBytes:&b length:1];
            }
            value = RegHex([type isEqualToString:@"REG_NONE"] ? @"hex(0)" : @"hex", d);
        } else { *error = [@"reg add: unknown type " stringByAppendingString:type]; return nil; }
        [text appendFormat:@"%@=%@\r\n", name.length ? [NSString stringWithFormat:@"\"%@\"", RegString(name)] : @"@", value];
    }
    [text appendString:@"\r\n"];
    return text;
}

static NSArray *ReadSteps(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    id steps = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [steps isKindOfClass:NSArray.class] ? steps : @[];
}

NSArray<NSDictionary *> *PlaySetupRequests(NSString *setupPath, NSString *prefix, NSArray<NSArray<NSString *> *> *links) {
    NSMutableArray<NSDictionary *> *requests = [NSMutableArray array];
    NSArray *steps = ReadSteps(setupPath);
    for (NSUInteger i = 0; i < steps.count; i++) {
        NSDictionary *step = steps[i];
        if (![step isKindOfClass:NSDictionary.class] || step[@"done"]) continue;
        NSMutableArray<NSString *> *argv = [NSMutableArray array];
        for (id a in [step[@"argv"] isKindOfClass:NSArray.class] ? step[@"argv"] : @[]) if ([a isKindOfClass:NSString.class]) [argv addObject:a];
        NSMutableDictionary *request = [@{@"prefix": prefix, @"entry": @(i)} mutableCopy];
        [requests addObject:request];
        if (!argv.count) { request[@"error"] = @"no command"; continue; }
        // The kit no longer queues GOG's redistributables (heroic-kit/shell/wine.ts); a queue written before it did still
        // holds them, and ISI's script interpreter is one: they are dropped here the same way.
        for (NSString *a in argv)
            if ([a rangeOfString:@"/Library/Application Support/heroic/tools/redist/gog/"].location != NSNotFound) {
                request[@"skip"] = @"one of GOG's redistributables, which MacShack does not run";
                break;
            }
        if (request[@"skip"]) continue;
        NSString *program = argv[0].lastPathComponent.lowercaseString;
        if (([program isEqualToString:@"reg"] || [program isEqualToString:@"reg.exe"]) && argv.count > 1 &&
            [argv[1].lowercaseString isEqualToString:@"add"]) {
            NSString *error = nil, *text = RegText(argv, &error);
            if (text) { request[@"reg"] = text; request[@"run"] = @"regedit"; }
            else request[@"error"] = error;
            continue;
        }
        NSString *run = argv[0];
        if ([run hasPrefix:@"/"] && !(run = WindowsPath(run, links))) {
            request[@"error"] = [argv[0] stringByAppendingString:@" is not reachable from the game's prefix"];
            continue;
        }
        request[@"run"] = run;
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        for (NSUInteger k = 1; k < argv.count; k++) [args addObject:WindowsArgument(MappedArgument(argv[k], links))];
        if (args.count) request[@"args"] = [args componentsJoinedByString:@" "];
        NSString *dir = [step[@"cwd"] isKindOfClass:NSString.class] ? WindowsPath(step[@"cwd"], links) : nil;
        if (dir) request[@"dir"] = dir;
    }
    return requests;
}

NSString *const PlaySetupLogName = @"setup-log.txt";

NSString *PlaySetupScript(NSArray<NSDictionary *> *requests, NSString *statusDir, NSString *gameDir, NSString *gameCommand,
                          void (^writeFile)(NSString *windowsName, NSData *bytes)) {
    // Every echo into a file is in parentheses: `echo exit 0>>log` would read 0> as a redirection of handle 0.
    NSString *log = [NSString stringWithFormat:@"\"%@\\%@\"", statusDir, PlaySetupLogName];
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObjects:@"@echo off", [NSString stringWithFormat:@"(echo cmd runs the setup script)>>%@", log], nil];
    NSMutableString *header = [NSMutableString string];
    for (NSDictionary *r in requests) {
        if (r[@"error"] || r[@"skip"]) continue;
        NSString *command;
        if (r[@"reg"]) {
            NSString *name = [NSString stringWithFormat:@"setup-%@.reg", r[@"entry"]];
            NSMutableData *bytes = [NSMutableData dataWithBytes:"\xff\xfe" length:2];   // regedit reads UTF-16LE text by its mark
            [bytes appendData:[r[@"reg"] dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
            writeFile(name, bytes);
            command = [NSString stringWithFormat:@"regedit /s \"%@\\%@\"", statusDir, name];
        } else {
            NSString *args = r[@"args"];
            command = [NSString stringWithFormat:@"\"%@\"%@", r[@"run"], args.length ? [@" " stringByAppendingString:args] : @""];
        }
        [header appendFormat:@"step %@: %@%@\r\n", r[@"entry"], r[@"dir"] ? [NSString stringWithFormat:@"(in %@) ", r[@"dir"]] : @"", command];
        [lines addObject:[NSString stringWithFormat:@"(echo begun)>\"%@\\begun-%@.txt\"", statusDir, r[@"entry"]]];
        if (r[@"dir"]) [lines addObject:[NSString stringWithFormat:@"cd /d \"%@\" >>%@ 2>&1", r[@"dir"], log]];
        [lines addObject:[NSString stringWithFormat:@"%@ >>%@ 2>&1", command, log]];
        // Read once, at the line's parse: the lines after it are commands of their own that may set ERRORLEVEL.
        [lines addObject:@"set MACSHACK_STATUS=%ERRORLEVEL%"];
        [lines addObject:[NSString stringWithFormat:@"(echo %%MACSHACK_STATUS%%)>\"%@\\status-%@.txt\"", statusDir, r[@"entry"]]];
        [lines addObject:[NSString stringWithFormat:@"(echo step %@ exit %%MACSHACK_STATUS%%)>>%@", r[@"entry"], log]];
    }
    writeFile(PlaySetupLogName, [header dataUsingEncoding:NSUTF8StringEncoding]);
    [lines addObject:[NSString stringWithFormat:@"(echo started)>\"%@\\started.txt\"", statusDir]];
    [lines addObject:[NSString stringWithFormat:@"(echo the game starts)>>%@", log]];
    [lines addObject:[NSString stringWithFormat:@"cd /d \"%@\" >>%@ 2>&1", gameDir, log]];
    [lines addObject:gameCommand];   // its own output stays its own
    [lines addObject:[NSString stringWithFormat:@"(echo the game exited %%ERRORLEVEL%%)>>%@", log]];
    return [[lines componentsJoinedByString:@"\r\n"] stringByAppendingString:@"\r\n"];
}

static NSString *StepName(NSDictionary *step) {
    NSArray *argv = [step[@"argv"] isKindOfClass:NSArray.class] ? step[@"argv"] : @[];
    if (argv.count > 2 && [argv[1] isEqual:@"add"]) return [@"reg add " stringByAppendingString:argv[2]];
    return argv.count ? [argv[0] lastPathComponent] : @"(empty)";
}

NSString *PlaySetupRecord(NSString *setupPath, NSArray<NSDictionary *> *requests, NSNumber *_Nullable (^statusFor)(NSDictionary *request),
                          BOOL (^_Nullable began)(NSDictionary *request)) {
    NSArray *steps = ReadSteps(setupPath);
    NSMutableDictionary<NSNumber *, NSDictionary *> *byEntry = [NSMutableDictionary dictionary];
    for (NSDictionary *r in requests) byEntry[r[@"entry"]] = r;
    NSMutableArray *left = [NSMutableArray array];
    NSMutableString *notes = [NSMutableString string];
    for (NSUInteger i = 0; i < steps.count; i++) {
        NSDictionary *step = steps[i];
        if (![step isKindOfClass:NSDictionary.class] || [step[@"done"] isEqual:@YES]) continue;
        NSDictionary *r = byEntry[@(i)];
        if (!r) { [left addObject:step]; continue; }
        if (r[@"skip"]) { [notes appendFormat:@"setup step %lu (%@): skipped: %@\n", (unsigned long)i, StepName(step), r[@"skip"]]; continue; }
        NSNumber *status = r[@"error"] ? nil : statusFor(r);
        BOOL endedDuring = !r[@"error"] && !status && began && began(r);
        if (status && status.intValue == 0 && !r[@"error"]) { [notes appendFormat:@"setup step %lu (%@): ok\n", (unsigned long)i, StepName(step)]; continue; }
        // A step that never began is not tried again either: whatever kept the script from it (cmd not starting, an
        // earlier step ending the session, Stop) would keep the game from starting at every launch.
        [notes appendFormat:@"setup step %lu (%@): %@\n", (unsigned long)i, StepName(step),
                            r[@"error"] ? [@"failed: " stringByAppendingString:r[@"error"]]
                            : endedDuring ? @"began, and the session ended before it did: failed, not tried again"
                            : !status ? @"not reached: failed, not tried again (the game starts without it)"
                            : [NSString stringWithFormat:@"exit %d", status.intValue]];
        NSMutableDictionary *failed = [step mutableCopy];
        failed[@"done"] = @NO;
        [left addObject:failed];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:left options:NSJSONWritingWithoutEscapingSlashes error:nil];
    if (![data writeToFile:setupPath atomically:YES]) [notes appendFormat:@"setup: %@ not written\n", setupPath];
    return notes;
}

BOOL PlayFirstFrameOverdue(CFAbsoluteTime now, CFAbsoluteTime *clock, NSString *waitFor) {
    if (waitFor && ![NSFileManager.defaultManager fileExistsAtPath:waitFor]) *clock = now;
    return now - *clock > 120;
}

CGPoint PlayScreenPoint(double x, double y, CGRect shown, CGSize screen) {
    double left = shown.origin.x + (int)MIN(MAX(x, 0) * shown.size.width, shown.size.width - 1);
    double top = shown.origin.y + (int)MIN(MAX(y, 0) * shown.size.height, shown.size.height - 1);
    return (CGPoint){MIN(MAX(left, 0), screen.width - 1), MIN(MAX(top, 0), screen.height - 1)};
}

unsigned long long PlayLookAtWindows(struct PlayWindows *known, const struct PlayWindow *windows, int count,
                                     BOOL swapchain, BOOL drew, CGSize picture, CFAbsoluteTime now) {
    const struct PlayWindow *shown[64], *game = NULL;   // on screen, in the order they came
    int n = 0;
    for (int i = 0; i < known->count; i++)
        for (int j = 0; j < count; j++) if (windows[j].visible && windows[j].hwnd == known->shown[i]) shown[n++] = &windows[j];
    int seen = n;   // the others were not there at the last look
    BOOL exists = NO;   // the game's window, if only hidden
    for (int j = 0; j < count; j++) {
        exists |= windows[j].metal || windows[j].hwnd == known->game;
        BOOL new = windows[j].visible;
        for (int i = 0; i < seen; i++) new &= shown[i] != &windows[j];
        if (new) shown[n++] = &windows[j];
    }
    if (known->game && !exists) { known->game = 0; known->since = 0; drew = NO; }   // over, or its window is made anew: these frames were the old one's
    if (drew && !known->since) known->since = now;
    BOOL settled = known->since && now - known->since >= 3;

    for (int i = 0; i < n; i++) if (shown[i]->metal || shown[i]->hwnd == known->game) game = shown[i];
    // OpenGL, or a swapchain in a child window: nobody says which window has the picture. The picture has the size of the
    // window's inside; one of another size gets the largest window, but not at once: a game may draw before it shows its
    // window, and a launcher taken for it is off the screen for good. An error box that comes as the game's window goes was
    // not there at the last look.
    if (drew && !game) {
        for (int i = 0; i < seen; i++)
            if (shown[i]->w >= picture.width && shown[i]->w < picture.width + 64 &&   // borders, title bar, menu
                shown[i]->h >= picture.height && shown[i]->h < picture.height + 128) game = shown[i];
        if (!game && !exists && settled)
            for (int i = 0; i < seen; i++)
                if (!game || (double)shown[i]->w * shown[i]->h > (double)game->w * game->h) game = shown[i];
    }

    BOOL others = NO, newer = NO;   // plain windows; those that came after the game's and have something to show
    for (int i = 0; i < n; i++) {
        if (shown[i] == game) newer = NO;
        else if (!shown[i]->metal) { others = YES; newer |= shown[i]->painted > 0; }
    }
    known->away = game && settled && others && !newer;
    known->flat = !game && !known->since && !swapchain;   // D3DMetal's frames are not counted
    if (game) known->game = game->hwnd;
    known->count = n;
    for (int i = 0; i < n; i++) known->shown[i] = shown[i]->hwnd;
    return game && !game->metal ? game->hwnd : 0;
}

// As the engine measures it: of a window larger than the screen the part on the screen, then out to multiples of 128.
static BOOL CoversScreen(struct PlayWindow w, int width, int height) {
    int left = 0, top = 0, right = w.w, bottom = w.h;
    if (w.w > width || w.h > height) {
        left = MAX(0, -w.x); top = MAX(0, -w.y);
        right = MIN(w.w, width - w.x); bottom = MIN(w.h, height - w.y);
    }
    return ((right + 127) & ~127) - (left & ~127) >= width && ((bottom + 127) & ~127) - (top & ~127) >= height;
}

BOOL PlayUnshownWindow(struct PlayWindows *known, const struct PlayWindow *windows, int count, CGSize screen) {
    BOOL large = NO;
    unsigned painted = 0, before = known->painted;
    for (int i = 0; i < count; i++) {
        if (!windows[i].visible || windows[i].metal || !CoversScreen(windows[i], screen.width, screen.height)) continue;
        large = YES;
        painted += windows[i].painted;
    }
    known->painted = painted;
    return large && painted == before;
}

// A value in the form Wine saves it: \ and " escaped, every UTF-16 unit below 0x20 or above 0x7e as \x plus 4 hex digits.
// That leaves the file pure ASCII, so it reads the same whatever encoding the loader assumes (Madeira's parse_strW
// decodes UTF-8; the file is written back as Latin-1 here), and it matches what Wine writes when it saves the key.
static NSString *RegEscaped(NSString *s) {
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\\' || c == '"') [o appendFormat:@"\\%C", c];
        else if (c < 0x20 || c > 0x7e) [o appendFormat:@"\\x%04x", c];
        else [o appendFormat:@"%C", c];
    }
    return o;
}

NSString *PlayRegistryEnvironment(NSString *prefix, NSArray<NSString *> *names, NSDictionary<NSString *, NSString *> *values) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *path = [prefix stringByAppendingPathComponent:@"user.reg"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data && !values.count) return nil;
    // Latin-1 maps every byte to one character and back, so the lines we keep stay byte for byte.
    NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding]
                          : @"WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n";
    if (!text) return @"user.reg unreadable";
    NSMutableSet<NSString *> *upper = [NSMutableSet set];   // Wine's value names are case-insensitive
    for (NSString *name in names) [upper addObject:name.uppercaseString];
    NSMutableArray<NSString *> *kept = [NSMutableArray array];   // joined back with \n, so the file round-trips exactly
    BOOL inEnvironment = NO, removed = NO, wrapped = NO;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (wrapped) {   // a removed hex value Wine wrapped: its continuation lines start with whitespace
            wrapped = [line hasSuffix:@"\\"];
            if (line.length && [NSCharacterSet.whitespaceCharacterSet characterIsMember:[line characterAtIndex:0]]) continue;
            wrapped = NO;
        }
        if ([line hasPrefix:@"["]) {
            NSRange close = [line rangeOfString:@"]"];
            inEnvironment = close.location != NSNotFound
                && [[line substringWithRange:NSMakeRange(1, close.location - 1)] caseInsensitiveCompare:@"Environment"] == NSOrderedSame;
        } else if (inEnvironment && [line hasPrefix:@"\""] && line.length > 1) {
            NSRange end = [line rangeOfString:@"\"" options:0 range:NSMakeRange(1, line.length - 1)];
            if (end.location != NSNotFound && [upper containsObject:[line substringWithRange:NSMakeRange(1, end.location - 1)].uppercaseString]) {
                removed = YES;
                wrapped = [line hasSuffix:@"\\"];
                continue;
            }
        }
        [kept addObject:line];
    }
    if (!removed && !values.count) return nil;   // nothing would change: leave the file (and its date) alone
    NSMutableString *out = [NSMutableString stringWithString:[kept componentsJoinedByString:@"\n"]];
    if (values.count) {
        if (out.length && ![out hasSuffix:@"\n"]) [out appendString:@"\n"];
        [out appendString:@"\n[Environment]\n"];
        for (NSString *name in names) {
            NSString *value = values[name];
            if (value) [out appendFormat:@"\"%@\"=\"%@\"\n", name, RegEscaped(value)];
        }
    }
    NSData *bytes = [out dataUsingEncoding:NSISOLatin1StringEncoding];
    if (!bytes) return @"user.reg not writable as text";
    NSNumber *mode = data ? [fm attributesOfItemAtPath:path error:NULL][NSFilePosixPermissions] : nil;
    if (![bytes writeToFile:path options:NSDataWritingAtomic error:NULL]) return @"user.reg write failed";
    if (mode) [fm setAttributes:@{NSFilePosixPermissions: mode} ofItemAtPath:path error:NULL];
    return nil;
}

NSUInteger PlayRemoveDeadEngineLinks(NSString *prefix) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSUInteger removed = 0;
    for (NSString *folder in @[@"system32", @"system32/wbem", @"sysx64", @"sysx64/wbem", @"sysaa64", @"syswow64", @"syswow64/wbem"]) {
        NSString *dir = [[prefix stringByAppendingPathComponent:@"drive_c/windows"] stringByAppendingPathComponent:folder];
        for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            NSString *link = [dir stringByAppendingPathComponent:name], *target = [fm destinationOfSymbolicLinkAtPath:link error:NULL];
            if (![target containsString:@"/Windows/engine"] || [fm fileExistsAtPath:target]) continue;
            removed += [fm removeItemAtPath:link error:NULL];
        }
    }
    return removed;
}
