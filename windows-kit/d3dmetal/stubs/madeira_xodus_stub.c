// Stands in for Madeira's libmadeira_xodus.a (its Xbox account and downloads, a Rust library) in the patched Madeira
// that d3dmetal/build.sh packs: MacShack Play runs the engine only and never opens Madeira's Xbox pages. Every call
// says it is not available. To use it, before Madeira's own app build:
//   xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=17.0 -Os -I app/Madeira -c madeira_xodus_stub.c -o x.o
//   xcrun libtool -static -o app/Madeira/libmadeira_xodus.a x.o
#include "MadeiraXodus.h"
#include <stdlib.h>
#include <string.h>

static int32_t unavailable(char **error)
{
    if (error) *error = strdup("Xbox is not part of this build");
    return -1;
}
int32_t madeira_xodus_init(const char *home, const char *runtime, char **error) { return unavailable(error); }
int32_t madeira_xodus_is_signed_in(void) { return 0; }
uint16_t madeira_xodus_tcp_port(void) { return 0; }
char *madeira_xodus_ipc_key(void) { return NULL; }
char *madeira_xodus_account_json(void) { return NULL; }
void madeira_xodus_sign_out(void) {}
char *madeira_xodus_login_url(const char *market) { return NULL; }
int32_t madeira_xodus_exchange_da_token(const char *json, int32_t finish, char **url, char **error) { return unavailable(error); }
int32_t madeira_xodus_fetch_library(const char *market, char **json, char **error) { return unavailable(error); }
int32_t madeira_xodus_install_game(const char *product, const char *destination, const char *market,
                                   MadeiraXodusProgressCallback progress, void *context, const volatile int32_t *cancel,
                                   char **manifest, char **error) { return unavailable(error); }
int32_t madeira_xodus_prepare_launch(const char *dir, const char *market, char **error) { return unavailable(error); }
int32_t madeira_xodus_finish_launch(const char *dir, char **error) { return unavailable(error); }
void madeira_xodus_string_free(char *s) { free(s); }
