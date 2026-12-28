// The legacy keychain and Authorization Services calls a macOS game makes for saved logins and admin rights. iOS has
// neither API (a free developer account has no keychain access group to hand a guest anyway): the keychain is always
// empty and authorization never succeeds, as for a sandboxed app on a Mac.
#import <Foundation/Foundation.h>
enum { kShackErrSecItemNotFound = -25300, kShackErrSecUnimplemented = -4, kShackAuthInternal = -60008 };
int32_t SecKeychainFindGenericPassword(void *keychain, UInt32 svcLen, const char *svc, UInt32 accLen, const char *acc,
                                       UInt32 *pwLen, void **pw, void **item) {
    if (pwLen) *pwLen = 0; if (pw) *pw = NULL; if (item) *item = NULL; return kShackErrSecItemNotFound;
}
int32_t SecKeychainAddGenericPassword(void *keychain, UInt32 svcLen, const char *svc, UInt32 accLen, const char *acc,
                                      UInt32 pwLen, const void *pw, void **item) { if (item) *item = NULL; return kShackErrSecUnimplemented; }
int32_t SecKeychainItemCopyAttributesAndData(void *item, void *info, void *itemClass, void **attrList, UInt32 *length, void **outData) {
    return kShackErrSecItemNotFound;
}
int32_t SecKeychainItemFreeAttributesAndData(void *attrList, void *data) { return 0; }
int32_t SecKeychainItemModifyContent(void *item, const void *attrList, UInt32 length, const void *data) { return kShackErrSecItemNotFound; }
int32_t SecKeychainItemDelete(void *item) { return kShackErrSecItemNotFound; }
int32_t SecCertificateAddToKeychain(void *cert, void *keychain) { return kShackErrSecUnimplemented; }
int32_t AuthorizationCreate(const void *rights, const void *env, UInt32 flags, void **auth) { if (auth) *auth = NULL; return kShackAuthInternal; }
int32_t AuthorizationCopyRights(void *auth, const void *rights, const void *env, UInt32 flags, void **authorized) { return kShackAuthInternal; }
int32_t AuthorizationFree(void *auth, UInt32 flags) { return 0; }

// The rest of the public keychain-file API, so a game that links it loads (Dungeon Munchies 2: SecKeychainCopyDefault).
// ponytail: one answer for all, "unimplemented", with the object a call hands back set to NULL where its place is known;
// give a call its own answer above when a game is seen to need one.
#define KC_NONE(name) int32_t name(void) { return kShackErrSecUnimplemented; }
#define KC_OUT1(name) int32_t name(void **out) { if (out) *out = NULL; return kShackErrSecUnimplemented; }
#define KC_OUT2(name) int32_t name(void *first, void **out) { if (out) *out = NULL; return kShackErrSecUnimplemented; }
KC_OUT1(SecKeychainCopyDefault) KC_OUT1(SecKeychainCopySearchList)
KC_OUT2(SecKeychainCopyDomainDefault) KC_OUT2(SecKeychainCopyDomainSearchList) KC_OUT2(SecKeychainCopyAccess)
KC_OUT2(SecKeychainItemCopyAccess) KC_OUT2(SecKeychainItemCopyKeychain) KC_OUT2(SecKeychainItemCreatePersistentReference)
KC_OUT2(SecKeychainItemCopyFromPersistentReference)
int32_t SecKeychainFindInternetPassword(void) { return kShackErrSecItemNotFound; }
KC_NONE(SecKeychainAddCallback) KC_NONE(SecKeychainAddInternetPassword) KC_NONE(SecKeychainAttributeInfoForItemID)
KC_NONE(SecKeychainCopySettings) KC_NONE(SecKeychainCreate) KC_NONE(SecKeychainDelete) KC_NONE(SecKeychainFreeAttributeInfo)
KC_NONE(SecKeychainGetCSPHandle) KC_NONE(SecKeychainGetDLDBHandle) KC_NONE(SecKeychainGetPath)
KC_NONE(SecKeychainGetPreferenceDomain) KC_NONE(SecKeychainGetStatus) KC_NONE(SecKeychainGetUserInteractionAllowed)
KC_NONE(SecKeychainGetVersion) KC_NONE(SecKeychainItemCreateCopy) KC_NONE(SecKeychainItemCreateFromContent)
KC_NONE(SecKeychainItemGetDLDBHandle) KC_NONE(SecKeychainItemGetUniqueRecordID) KC_NONE(SecKeychainItemModifyAttributesAndData)
KC_NONE(SecKeychainItemSetAccess) KC_NONE(SecKeychainItemExport) KC_NONE(SecKeychainItemImport) KC_NONE(SecKeychainLock)
KC_NONE(SecKeychainLockAll) KC_NONE(SecKeychainRemoveCallback) KC_NONE(SecKeychainSetAccess) KC_NONE(SecKeychainSetDefault)
KC_NONE(SecKeychainSetDomainDefault) KC_NONE(SecKeychainSetDomainSearchList) KC_NONE(SecKeychainSetPreferenceDomain)
KC_NONE(SecKeychainSetSearchList) KC_NONE(SecKeychainSetSettings) KC_NONE(SecKeychainSetUserInteractionAllowed)
KC_NONE(SecKeychainUnlock)
unsigned long SecKeychainGetTypeID(void) { return 0; }
unsigned long SecKeychainItemGetTypeID(void) { return 0; }
unsigned long SecKeychainSearchGetTypeID(void) { return 0; }

// CDSA's calls and the rest of the keychain's access lists, as Apple's old WebCore links them for its <keygen> tag: Control's
// menus are drawn by Coherent GT, a WebKit. Nobody makes a key there; it only has to load.
KC_NONE(CSSM_CSP_CreateSignatureContext) KC_NONE(CSSM_CSP_CreateSymmetricContext) KC_NONE(CSSM_DeleteContext) KC_NONE(CSSM_FreeKey)
KC_NONE(CSSM_GetAPIMemoryFunctions) KC_NONE(CSSM_SignData) KC_NONE(CSSM_UpdateContextAttributes) KC_NONE(CSSM_WrapKey)
KC_NONE(SecAccessCopySelectedACLList) KC_NONE(SecKeyCreatePair) KC_NONE(SecKeyGetCredentials)
KC_OUT2(SecKeyGetCSPHandle) KC_OUT2(SecKeyGetCSSMKey) KC_OUT2(SecTrustedApplicationCreateFromPath)
// Templates for SecAsn1Coder, which iOS does not have either: zeros, a template's end (SecAsn1Template_struct is 24 bytes).
const uint64_t kSecAsn1AlgorithmIDTemplate[3] = {0}, kSecAsn1SubjectPublicKeyInfoTemplate[3] = {0};
