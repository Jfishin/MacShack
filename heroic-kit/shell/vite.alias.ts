// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's stand-ins in Heroic's backend build: `electron`, `electron-updater`, `child_process` and
// `node:child_process` resolve to the files beside this one and are bundled into backend/main.js, instead of staying
// require() calls for modules MacShack does not have (electron-updater's real updater would look for an Electron app's
// update files). The electron stand-in's app.getVersion() is Heroic's package.json version, defined here because no
// package.json ships beside the bundle. A Vite plugin for the main build of Heroic's electron.vite.config.ts
// (patches/heroic/0001-macshack-build-aliases.patch); build.sh copies this folder into Heroic's tree as macshack/.
import fs from 'fs'
import path from 'path'

const standIns: Record<string, string> = {
  electron: 'electron/index.ts',
  'electron-updater': 'electron/updater.ts',
  child_process: 'child_process/index.ts',
  'node:child_process': 'child_process/index.ts'
}

interface ViteConfig {
  build?: { rollupOptions?: { external?: unknown } }
}

export function macshackStandIns() {
  return {
    name: 'macshack-stand-ins',
    // After electron-vite's preset, which lists electron and every Node built-in as external: Rollup checks that list
    // before it resolves a name, so an alias alone would never be reached.
    enforce: 'post' as const,
    config(config: ViteConfig) {
      const rollup = config.build?.rollupOptions
      if (rollup && Array.isArray(rollup.external)) {
        rollup.external = rollup.external.filter((e) => typeof e !== 'string' || !(e in standIns))
      }
      const heroic = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'package.json'), 'utf8'))
      return {
        define: { __HEROIC_VERSION__: JSON.stringify(heroic.version) },
        resolve: {
          alias: Object.entries(standIns).map(([name, file]) => ({
            find: new RegExp(`^${name}$`),
            replacement: path.join(__dirname, file)
          }))
        }
      }
    }
  }
}
