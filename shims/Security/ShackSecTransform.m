// Checking an RSA signature the macOS-only way: SecItemImport of the public key, then a verify transform. iOS's own
// SecKey does the check, so a wrong signature or key is refused here as on a Mac (Coherent's Gameface: Maniac).
// ponytail: RSA public keys and PKCS #1 padding only; signing transforms and other imports still fail (ShackSecurity.m).
#import <Foundation/Foundation.h>
#import <Security/SecKey.h>
#import <Security/SecItem.h>
#pragma clang diagnostic ignored "-Wnonnull"   // NULL is the answer for a transform that failed, whatever the header says

const CFStringRef kSecTransformInputAttributeName = CFSTR("INPUT");
const CFStringRef kSecInputIsAttributeName = CFSTR("InputIs");
const CFStringRef kSecInputIsDigest = CFSTR("Digest");
const CFStringRef kSecDigestTypeAttribute = CFSTR("Digest Type");
const CFStringRef kSecDigestLengthAttribute = CFSTR("Digest Length");
const CFStringRef kSecDigestSHA2 = CFSTR("SHA2 Digest Family");
const CFStringRef kSecPaddingKey = CFSTR("SecPaddingKey");
const CFStringRef kSecPaddingPKCS1Key = CFSTR("SecPaddingPKCS1Key");

// PEM or DER; an X.509 public key is unwrapped to the PKCS #1 one inside, the form SecKeyCreateWithData documents.
static NSData *rsaPublicKey(NSData *data) {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if ([text containsString:@"-----BEGIN"]) {
        NSMutableString *base64 = [NSMutableString string];
        for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
            if (![line hasPrefix:@"-----"]) [base64 appendString:line];
        data = [[NSData alloc] initWithBase64EncodedString:base64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    }
    static const uint8_t rsa[] = {0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03};   // rsaEncryption, NULL, BIT STRING
    NSUInteger head = MIN(data.length, (NSUInteger)40);
    NSRange at = [data rangeOfData:[NSData dataWithBytes:rsa length:sizeof rsa] options:0 range:NSMakeRange(0, head)];
    if (at.location == NSNotFound) return data;
    const uint8_t *p = data.bytes; NSUInteger i = NSMaxRange(at);
    if (i >= data.length) return nil;
    i += 1 + (p[i] & 0x80 ? p[i] & 0x7f : 0) + 1;   // the string's length, then its count of unused bits
    return i < data.length ? [data subdataWithRange:NSMakeRange(i, data.length - i)] : nil;
}

OSStatus SecItemImport(CFDataRef data, CFStringRef ext, uint32_t *format, uint32_t *type, uint32_t flags, const void *params, void *keychain, CFArrayRef *items) {
    if (items) *items = NULL;
    NSData *key = data ? rsaPublicKey((__bridge NSData *)data) : nil;
    SecKeyRef made = key.length ? SecKeyCreateWithData((__bridge CFDataRef)key, (__bridge CFDictionaryRef)@{
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeRSA, (id)kSecAttrKeyClass: (id)kSecAttrKeyClassPublic}, NULL) : NULL;
    if (!made) return errSecUnimplemented;
    if (format) *format = 1;   // kSecFormatOpenSSL
    if (type) *type = 2;       // kSecItemTypePublicKey
    if (items) *items = CFBridgingRetain(@[(__bridge id)made]);
    CFRelease(made);
    return errSecSuccess;
}

CFTypeRef SecSignTransformCreate(SecKeyRef key, CFErrorRef *error) { if (error) *error = NULL; return NULL; }
// The transform is a dictionary of what it was given.
CFTypeRef SecVerifyTransformCreate(SecKeyRef key, CFDataRef signature, CFErrorRef *error) {
    if (error) *error = NULL;
    return key && signature ? CFBridgingRetain([@{@"key": (__bridge id)key, @"signature": (__bridge id)signature} mutableCopy]) : NULL;
}
Boolean SecTransformSetAttribute(CFTypeRef transform, CFStringRef key, CFTypeRef value, CFErrorRef *error) {
    if (error) *error = NULL;
    if (!transform || !key || !value) return false;
    ((__bridge NSMutableDictionary *)transform)[(__bridge NSString *)key] = (__bridge id)value;
    return true;
}
CFTypeRef SecTransformExecute(CFTypeRef transform, CFErrorRef *error) {
    if (error) *error = NULL;
    NSDictionary *t = (__bridge NSDictionary *)transform;
    NSData *input = t[(__bridge id)kSecTransformInputAttributeName], *signature = t[@"signature"];
    if (![input isKindOfClass:NSData.class] || ![signature isKindOfClass:NSData.class]) return NULL;
    NSString *padding = t[(__bridge id)kSecPaddingKey], *family = t[(__bridge id)kSecDigestTypeAttribute];
    if ((padding && ![padding isEqual:(__bridge id)kSecPaddingPKCS1Key]) || ![family isEqual:(__bridge id)kSecDigestSHA2]) return NULL;
    BOOL digest = [t[(__bridge id)kSecInputIsAttributeName] isEqual:(__bridge id)kSecInputIsDigest];
    SecKeyAlgorithm how;
    switch ([t[(__bridge id)kSecDigestLengthAttribute] intValue]) {
        case 256: how = digest ? kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256 : kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256; break;
        case 384: how = digest ? kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384 : kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA384; break;
        case 512: how = digest ? kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512 : kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA512; break;
        default: return NULL;
    }
    return CFRetain(SecKeyVerifySignature((__bridge SecKeyRef)t[@"key"], how, (__bridge CFDataRef)input, (__bridge CFDataRef)signature, NULL) ? kCFBooleanTrue : kCFBooleanFalse);
}
