#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <sys/stat.h>
// Files macOS keeps compressed (decmpfs: App Store games, `ditto --hfsCompression`). A Mac reads them like any other; iPadOS
// lists them on an external drive, gives their first bytes, then fails at some blocks (Palworld, 2026-12-27).
#ifdef __cplusplus
extern "C" {
#endif
// Is this file one of them, going by what its drive tells? Reads three small pieces when only its size on disk speaks for it.
bool ShackCompressedIs(const char *path, const struct stat *info);
// Writes its unpacked bytes to `out` (an empty file, at 0). 0, or an errno; `how` gets a line for the log. `whole`: an ordinary
// read got everything, so no copy is needed.
int ShackCompressedUnpack(const char *path, int out, bool *whole, char *how, size_t room);
// Only the second way: from the compressed data itself.
int ShackCompressedDecode(const char *path, int out, char *how, size_t room);
#ifdef __cplusplus
}
#endif
