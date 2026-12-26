#import <Foundation/Foundation.h>

// One argument as Windows' CommandLineToArgvW reads it back: quoted when it holds a space, a tab or a quote, with a
// quote escaped and the backslashes before a quote (or the closing one) doubled. MacShack builds Heroic's run request with
// it (ShackHeroic.m), MacShack Play its setup steps (play/PlaySetup.m).
static inline NSString *ShackWindowsArgument(NSString *a) {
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
