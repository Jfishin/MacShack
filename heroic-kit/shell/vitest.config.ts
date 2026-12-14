// SPDX-License-Identifier: GPL-3.0-or-later
// The stand-ins' unit tests (heroic-kit/test_shell.sh). In the kit, vite.alias.ts defines __HEROIC_VERSION__ from
// Heroic's package.json; here it is a fixed test value.
import { defineConfig } from 'vitest/config'

export default defineConfig({
  define: { __HEROIC_VERSION__: JSON.stringify('9.9.9-test') },
  test: { include: ['test/**/*.test.ts'] }
})
