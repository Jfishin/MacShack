# SPDX-License-Identifier: GPL-3.0-or-later
# nile reads Amazon's patches through the zstandard package, which is native; CPython's own compression.zstd reads the
# same format, and nile only uses ZstdDecompressor().stream_reader(file).
from compression.zstd import ZstdFile


class ZstdDecompressor:
    def stream_reader(self, source):
        return ZstdFile(source, "rb")
