#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Secrets a store tool can print or be given, kept out of every log: gogdl auth prints its tokens as JSON for Heroic,
// CDN links carry tokens and signatures (Epic's Akamai links: __token__, its hmac, ak_token), and legendary's launch
// passes Epic's exchange code as -AUTH_PASSWORD (or ?AUTH_PASSWORD= in a link) and the account as -epicuserid (its
// permanent id) and -epicusername (its display name, which can hold spaces). The logs are files anyone with the device
// can copy off, and users attach them to bug reports. These values end at a space or '&' (a link's next item); a
// display name quoted whole ("-epicusername=Some Name" in Play's run query and link, \"...\" in a dictionary's
// description, '...' in legendary's shell-quoted launch command) is masked up to its closing quote, after its first
// word is (the rule before). Quoted first in a longer quoted value, it takes the rest of that value with it. A header
// of its own, so MacShack (the tools' log, host/ShackHeroic.m; its Play report, host/ShackPlay.m; the game logs it
// copies to Documents/Logs, host/ShackHome.m) and MacShack Play (its report, play/MacShackPlay.m; a Mac game's
// arguments, host/ShackGameLaunch.m) mask with the same rules. The Mac's Epic check prints the same tools' output
// through a copy of these rules, MASK_RULES in heroic-kit/epic_mac_check.py: a rule added here is added there (its test
// compares the two lists).
// nile's sign-in (Amazon) prints its code_verifier, device serial and client_id as JSON (the client_id is also in the
// sign-in link) and, on register, Amazon's token response as a Python dict (adp_token, device_private_key, the tokens);
// nile's register log line carries the client id as "Registerring a device. ID: <hex>"; a bare serial in other JSON is masked too, which does no harm.
// The account's name and entitlement id, which nile sets for an Amazon game (AMAZON_GAMES_FUEL_DISPLAY_NAME and
// _ENTITLEMENT_ID), are masked as a backstop: Play never logs them. An unquoted KEY=value is masked to the end of
// the line, since a name may hold spaces; a quoted one may hold escaped quotes. The registry's "KEY"="value" (Play
// writes them to the prefix's user.reg) is masked the same way.
// A code= of eight hex digits is kept: it is an NT status in Wine's +seh lines (code=c0000005), which every Play report
// carries in the engine log's tail as a crash's diagnosis, and no store's code has that form.
static inline NSString *ShackMaskSecrets(NSString *text) {
    static NSArray<NSRegularExpression *> *rules;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSRegularExpression *(^rule)(NSString *) = ^(NSString *pattern) {
            return [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
        };
        rules = @[
            rule(@"([\"'](?:access_token|refresh_token|id_token|session_id|token|password|client_secret|code|code_verifier|serial|client_id|adp_token|device_private_key)[\"']\\s*:\\s*[\"'])[^\"']*"),
            rule(@"\\b((?:\\w*token\\w*|wsSecret|password|hmac|Signature|client_id)=|code=(?!(?:0x)?[0-9a-fA-F]{8}\\b))[^~&/?\\s\"'<>]+"),
            rule(@"([-?&](?:AUTH_PASSWORD|epicuserid|epicusername)=)[^\\s\"'&]+"),
            rule(@"(([\"'])[-?&]epicusername=)(?:(?!\\\\?\\2).)+"),
            rule(@"(Exchange code:\\s*)[^\\s\"']+"),
            rule(@"(Registerring a device\\. ID:\\s*)[^\\s\"']+"),
            rule(@"(AMAZON_GAMES_FUEL_(?:DISPLAY_NAME|ENTITLEMENT_ID)\"?(?:=|[\"']\\s*:\\s*)([\"']))(?:(?!\\2)(?:\\\\.|[^\\\\\\n]))*"),
            rule(@"(AMAZON_GAMES_FUEL_(?:DISPLAY_NAME|ENTITLEMENT_ID)\"?=)(?![\"'])[^\\n]*"),
        ];
    });
    NSMutableString *s = text.mutableCopy;
    for (NSRegularExpression *r in rules)
        [r replaceMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"$1<masked>"];
    return s;
}

// A link for a log, its query decoded so the rules above see the arguments it carries: NSURLComponents encodes the
// '=' and the spaces of a query value (-AUTH_PASSWORD%3D...%20), which no rule would match. A link that does not decode
// is shown as its scheme and host only.
static inline NSString *ShackMaskedURL(NSURL *url) {
    NSString *decoded = url.absoluteString.stringByRemovingPercentEncoding;
    return decoded ? ShackMaskSecrets(decoded) : [NSString stringWithFormat:@"%@://%@ (query not shown)", url.scheme, url.host];
}
NS_ASSUME_NONNULL_END
