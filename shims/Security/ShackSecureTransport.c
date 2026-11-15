// SecureTransport's macOS-only calls; iOS's Security has the rest (SSLCreateContext, SSLHandshake, ...). No Security
// header here: iOS's declares some of these as unavailable.
// ponytail: each reports "unimplemented", so a game that links them loads and only its own TLS through the old calls
// fails (Dungeon Munchies 2 stopped at load on SSLSetCertificateAuthorities). Forward to iOS's SSLCreateContext family
// if a game's networking turns out to need them.
#include <stddef.h>

enum { kUnimplemented = -4 };   // errSecUnimplemented

#define SSL_NONE(name) int name(void) { return kUnimplemented; }
#define SSL_OUT(name) int name(void *context, void **out) { if (out) *out = NULL; return kUnimplemented; }   // an object out

SSL_OUT(SSLNewContext)
SSL_OUT(SSLNewDatagramContext)
SSL_OUT(SSLCopyCertificateAuthorities)
SSL_OUT(SSLCopyPeerCertificates)
SSL_OUT(SSLCopyTrustedLeafCertificates)
SSL_OUT(SSLCopyTrustedRoots)
SSL_OUT(SSLGetPeerCertificates)
SSL_NONE(SSLDisposeContext)
SSL_NONE(SSLGetAllowsAnyRoot)
SSL_NONE(SSLGetAllowsExpiredCerts)
SSL_NONE(SSLGetAllowsExpiredRoots)
SSL_NONE(SSLGetDiffieHellmanParams)
SSL_NONE(SSLGetEnableCertVerify)
SSL_NONE(SSLGetProtocolVersion)
SSL_NONE(SSLGetProtocolVersionEnabled)
SSL_NONE(SSLGetRsaBlinding)
SSL_NONE(SSLSetAllowsAnyRoot)
SSL_NONE(SSLSetAllowsExpiredCerts)
SSL_NONE(SSLSetAllowsExpiredRoots)
SSL_NONE(SSLSetCertificateAuthorities)
SSL_NONE(SSLSetDiffieHellmanParams)
SSL_NONE(SSLSetEnableCertVerify)
SSL_NONE(SSLSetProtocolVersion)
SSL_NONE(SSLSetProtocolVersionEnabled)
SSL_NONE(SSLSetRsaBlinding)
SSL_NONE(SSLSetTrustedLeafCertificates)
SSL_NONE(SSLSetTrustedRoots)
