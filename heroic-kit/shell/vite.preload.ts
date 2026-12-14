// SPDX-License-Identifier: GPL-3.0-or-later
// Heroic's preload for MacShack's web view. In Electron, Heroic's preload (src/preload) runs before its
// page and exposes window.api and a few flags through contextBridge; Heroic's frontend reads nothing else of Electron.
// MacShack's host injects this build of that same preload as a script at document start, after the IPC bridge
// (bridge/heroic-bridge.js), so Heroic's frontend runs unmodified. A Vite plugin for the preload build of Heroic's
// electron.vite.config.ts (patches/heroic/0003-preload-and-webview.patch); build.sh copies this folder into Heroic's
// tree as macshack/ and the output, build/preload/preload.js, into the kit as macshack/preload.js.
//
// What changes from Heroic's own preload build:
//   - the entry is renderer/preload.ts: the <webview> stand-in (webview/webview-element.ts) first, then Heroic's
//     src/preload/index.ts (as the name heroic-preload). Heroic's webview preload is not built: the store pages are
//     native web views in MacShack.
//   - electron, electron-store, process, os and graceful-fs resolve to the stand-ins in renderer/ and are bundled, so
//     the output requires nothing: a web page has no require.
//   - the output is wrapped in a function, so its top-level names stay out of the page's global scope, whose argument
//     is the bare `process` the preload reads (process.platform, process.env): the Mac's, with no environment.
import path from 'path'

const standIns: Record<string, string> = {
  electron: 'renderer/electron.ts',
  'electron-store': 'renderer/store.ts',
  process: 'renderer/node.ts',
  'node:process': 'renderer/node.ts',
  os: 'renderer/node.ts',
  'node:os': 'renderer/node.ts',
  'graceful-fs': 'renderer/node.ts'
}

// What the backend's process reports on the device: Node built for macOS runs there.
const processValue = JSON.stringify({ platform: 'darwin', arch: 'arm64', env: {}, argv: [], versions: {} })

interface ViteConfig {
  build?: { rollupOptions?: { input?: unknown; external?: unknown } }
}

export function macshackPreload() {
  return {
    name: 'macshack-preload',
    // After electron-vite's preset, which lists electron and every Node built-in as external and names the input:
    // Rollup checks the external list before it resolves a name, so an alias alone would never be reached.
    enforce: 'post' as const,
    config(config: ViteConfig) {
      const rollup = config.build?.rollupOptions
      if (rollup) {
        rollup.input = { preload: path.join(__dirname, 'renderer/preload.ts') }
        if (Array.isArray(rollup.external)) rollup.external = rollup.external.filter((e) => typeof e !== 'string' || !(e in standIns))
      }
      return {
        resolve: {
          alias: [
            { find: /^heroic-preload$/, replacement: path.join(__dirname, '..', 'src/preload/index.ts') },
            ...Object.entries(standIns).map(([name, file]) => ({ find: new RegExp(`^${name}$`), replacement: path.join(__dirname, file) }))
          ]
        }
      }
    },
    renderChunk(code: string) {
      return `(function (process) {\n${code}\n})(${processValue});\n`
    }
  }
}
