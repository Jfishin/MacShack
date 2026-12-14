#!/usr/bin/env python3
"""Node's iOS link gaps: what nodejs.org's darwin-arm64 node binds that neither the iOS SDK nor MacShack's shims
provide, with ShackPrep's usual link map (ShackNodePrepare prepares node like a game's main executable). Want: hard 0.
  prep/node/fetch_node.sh && python3 prep/node/check_node_gaps.py build/node/node build/Build/Products/Release-iphoneos/MacShack.app/Frameworks
--add-import LIB/SYMBOL (repeatable) adds a bind node does not have, to see the check catch it (one per import: hard 1).
`dyld_info -fixups` traps partway through node's fixups, so its binds come from `dyld_info -imports` (no weak-import
marks there: a weak import missing on iOS counts as hard).
"""
import argparse, os, re, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import shackprep

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("node"); ap.add_argument("frameworks")
    ap.add_argument("--add-import", action="append", default=[], metavar="LIB/SYMBOL")
    a = ap.parse_args()
    node = os.path.abspath(a.node)
    def bind_targets(path):
        out = {}
        for ln in shackprep.run("xcrun", "dyld_info", "-arch", "arm64", "-imports", path).splitlines():
            m = re.match(r"\s+(\S+)\s+\(from (\S+)\)", ln)
            if m: out.setdefault(m.group(2), {})[m.group(1)] = False
        for extra in a.add_import:
            lib, sym = extra.split("/", 1)
            out.setdefault(lib, {})[sym] = False
        return out
    shackprep.bind_targets = bind_targets
    sdk = shackprep.run("xcrun", "--sdk", "iphoneos", "--show-sdk-path").strip()
    # gap_report2 walks a folder: node's own (build/node holds only node and text files).
    gaps = shackprep.gap_report2(os.path.dirname(node), sdk, a.frameworks)[node]["hard"]
    for g in gaps: print(g)
    print(f"hard {len(gaps)}")
    return 1 if gaps else 0

if __name__ == "__main__":
    sys.exit(main())
