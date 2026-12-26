// SHACK_MAC_CODESIGN=1 (Crimson Desert, host/AutoConfig.swift): iOS refuses a Mac's Developer ID signature by policy. A
// game that checks its own gets the answer a Mac gives, after ShackMacCodeTrust.m's checks; every other failure stays.
#include "ShackMacCodeTrust.h"
#import <TargetConditionals.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !TARGET_OS_OSX
// Exported by iOS Security, but omitted from its public headers. Match the macOS opaque types and 32-bit flags.
typedef struct __SecCode const *SecStaticCodeRef;
typedef struct __SecRequirement const *SecRequirementRef;
typedef uint32_t SecCSFlags;
#endif

OSStatus SecStaticCodeCheckValidity(SecStaticCodeRef code, SecCSFlags flags, SecRequirementRef requirement) {
    typedef OSStatus (*Function)(SecStaticCodeRef, SecCSFlags, SecRequirementRef);
    void *handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY | RTLD_LOCAL);
    Function real = handle ? (Function)dlsym(handle, "SecStaticCodeCheckValidity") : NULL;
    OSStatus result = real ? real(code, flags, requirement) : errSecUnimplemented;
    const char *macSigning = getenv("SHACK_MAC_CODESIGN");
    // flags=1 checks every architecture. Do not weaken an explicit requirement or replace any other failure.
    if (result == -66996 && flags == 1 && !requirement && macSigning && strcmp(macSigning, "1") == 0) {
        if (ShackMacCodeTrustValidate((CFTypeRef)code) == errSecSuccess) result = errSecSuccess;
        fprintf(stderr, "[ShackSecurity] macOS Developer ID validation native=-66996 status=%d\n", (int)result);
    }
    return result;
}
