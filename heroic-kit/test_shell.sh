#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The stand-ins' checks (shell/): installs shell/'s test tools from its lockfile, type-checks shell/ strictly, then runs
# its vitest tests. Like build.sh it uses the pinned Node (prep/node/fetch_node.sh) and corepack's pnpm, never the
# Mac's own node. Arguments go to vitest, e.g. heroic-kit/test_shell.sh channel.
# Run: heroic-kit/test_shell.sh (expect every test to pass).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
work=$root/build/heroic-kit
"$root/prep/node/fetch_node.sh"
mkdir -p "$work/bin"
ln -sf "$root/build/node/node" "$work/bin/node"
ln -sf "$root/build/node-corepack/dist/pnpm.js" "$work/bin/pnpm"
export PATH=$work/bin:$PATH COREPACK_HOME=$work/corepack COREPACK_ENABLE_DOWNLOAD_PROMPT=0 npm_config_update_notifier=false
cd "$here/shell"
pnpm install --frozen-lockfile --ignore-scripts
pnpm exec tsc --noEmit -p .
pnpm exec vitest run "$@"
