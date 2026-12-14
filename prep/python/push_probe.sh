#!/bin/bash
# --python-probe's Python (host/ShackPython.m), assembled in build/heroic-probe/python: the kit's stand-ins
# (heroic-kit/python/*.py), gogdl, legendary and their packages (heroic-kit/python/fetch_tools.sh), the probe's
# SystemExit(2) tool and its AES-GCM check. It is GPL like the kit, so it reaches the device's
# Documents/HeroicProbe/python separately and never rides in the app. This only assembles it and prints the copy command.
set -euo pipefail
cd "$(dirname "$0")/../.."
heroic-kit/python/fetch_tools.sh >/dev/null
OUT=build/heroic-probe/python
rm -rf "$OUT"
mkdir -p "$OUT"
cp heroic-kit/python/*.py "$OUT/"
rsync -a --exclude __pycache__ --exclude '*.pins' --exclude '*.commit' build/heroic-kit/python/ "$OUT/"
cat > "$OUT/macshack_probe_exit.py" <<'PY'
def main():
    raise SystemExit(2)
PY
# The AES-GCM check legendary's chunks need, the one prep/python/test_pycryptodomex_ios.sh runs on the Mac. The
# pycryptodomex it imports is the app's own (prep/python/fetch_pycryptodomex.sh), not part of this folder.
cp prep/python/macshack_probe_aes.py "$OUT/"
echo "==> $OUT ($(du -sh "$OUT" | cut -f1))"
echo "copy it with: prep/devsync.py <device-id> $OUT HeroicProbe/python"
