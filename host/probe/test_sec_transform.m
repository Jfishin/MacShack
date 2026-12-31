// M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -framework Foundation -framework Security shims/Security/ShackSecTransform.m host/probe/test_sec_transform.m -o /tmp/tst && /tmp/tst   # "sec transform ok"
// ShackSecTransform.m's own functions are linked, not macOS's: a real key's signature passes, a changed one does not.
#import <Foundation/Foundation.h>
#import <Security/SecKey.h>
#import <Security/SecItem.h>
#import <CommonCrypto/CommonDigest.h>
// Under names of our own: the header marks Apple's as unavailable here.
#define OURS(name) __asm__("_" #name)
extern OSStatus Import(CFDataRef, CFStringRef, uint32_t *, uint32_t *, uint32_t, const void *, void *, CFArrayRef *) OURS(SecItemImport);
extern CFTypeRef VerifyCreate(SecKeyRef, CFDataRef, CFErrorRef *) OURS(SecVerifyTransformCreate), Execute(CFTypeRef, CFErrorRef *) OURS(SecTransformExecute);
extern Boolean Set(CFTypeRef, CFStringRef, CFTypeRef, CFErrorRef *) OURS(SecTransformSetAttribute);
extern const CFStringRef kInput OURS(kSecTransformInputAttributeName), kInputIs OURS(kSecInputIsAttributeName), kIsDigest OURS(kSecInputIsDigest),
    kType OURS(kSecDigestTypeAttribute), kLength OURS(kSecDigestLengthAttribute), kSHA2 OURS(kSecDigestSHA2), kPadding OURS(kSecPaddingKey), kPKCS1 OURS(kSecPaddingPKCS1Key);
static void Check(BOOL ok, NSString *what) { if (!ok) { NSLog(@"FAIL: %@", what); exit(1); } }
static id Verify(NSData *key, NSData *signature, NSData *input, BOOL digest) {
    CFArrayRef items = NULL; uint32_t type = 0;
    if (Import((__bridge CFDataRef)key, NULL, NULL, &type, 0, NULL, NULL, &items)) return nil;
    Check(type == 2, @"imported as a public key");
    CFTypeRef t = VerifyCreate((SecKeyRef)CFArrayGetValueAtIndex(items, 0), (__bridge CFDataRef)signature, NULL);
    Set(t, kInput, (__bridge CFTypeRef)input, NULL);
    if (digest) Set(t, kInputIs, kIsDigest, NULL);
    Set(t, kPadding, kPKCS1, NULL);
    Set(t, kType, kSHA2, NULL);
    Set(t, kLength, (__bridge CFTypeRef)@256, NULL);
    id answer = CFBridgingRelease(Execute(t, NULL));
    CFRelease(t); CFRelease(items);
    return answer;
}
int main(void) { @autoreleasepool {
    SecKeyRef secret = SecKeyCreateRandomKey((__bridge CFDictionaryRef)@{(id)kSecAttrKeyType: (id)kSecAttrKeyTypeRSA, (id)kSecAttrKeySizeInBits: @2048}, NULL);
    NSData *pkcs1 = CFBridgingRelease(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(secret), NULL));
    Check(pkcs1.length == 270, @"a 2048-bit key");
    static const uint8_t head[] = {0x30, 0x82, 0x01, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0f, 0x00};
    NSMutableData *x509 = [NSMutableData dataWithBytes:head length:sizeof head]; [x509 appendData:pkcs1];
    NSData *pem = [[NSString stringWithFormat:@"-----BEGIN PUBLIC KEY-----\n%@\n-----END PUBLIC KEY-----\n",
        [x509 base64EncodedStringWithOptions:NSDataBase64Encoding64CharacterLineLength]] dataUsingEncoding:NSUTF8StringEncoding];
    NSData *message = [@"a message" dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *digest = [NSMutableData dataWithLength:32]; CC_SHA256(message.bytes, (CC_LONG)message.length, digest.mutableBytes);
    NSData *signature = CFBridgingRelease(SecKeyCreateSignature(secret, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256, (__bridge CFDataRef)message, NULL));
    NSMutableData *wrong = [signature mutableCopy]; ((uint8_t *)wrong.mutableBytes)[9] ^= 1;
    for (NSData *key in @[pkcs1, x509, pem]) {
        Check([Verify(key, signature, message, NO) isEqual:@YES], @"right signature of a message");
        Check([Verify(key, signature, digest, YES) isEqual:@YES], @"right signature of a digest");
        Check([Verify(key, wrong, message, NO) isEqual:@NO], @"changed signature refused");
        Check([Verify(key, signature, [@"another" dataUsingEncoding:NSUTF8StringEncoding], NO) isEqual:@NO], @"changed message refused");
    }
    Check(!Verify([@"no key" dataUsingEncoding:NSUTF8StringEncoding], signature, message, NO) && !Verify([NSData dataWithBytes:head length:20], signature, message, NO), @"not a key");
    puts("sec transform ok");
} }
