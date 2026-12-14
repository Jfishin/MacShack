// SPDX-License-Identifier: GPL-3.0-or-later
// Lists the files from node_modules that one of Heroic's builds bundles, one path per line, in modules-<name>.txt beside
// this file, so build.sh can ship the license of every package in the kit (npm_licenses.js). A Vite plugin for the
// main and renderer builds (patches/heroic/0002-macshack-module-lists.patch). Every module Rollup put in a chunk counts,
// even one that renders empty, and so does every file the build read for them (its watch files), such as a CSS
// @import of a font package, which never becomes a module.
import fs from 'fs'
import path from 'path'

interface OutputItem {
  modules?: Record<string, unknown>
}

export function macshackModuleList(name: string) {
  return {
    name: 'macshack-module-list',
    generateBundle(this: { getWatchFiles(): string[] }, _options: unknown, bundle: Record<string, OutputItem>) {
      const ids = [...Object.values(bundle).flatMap((item) => Object.keys(item.modules ?? {})), ...this.getWatchFiles()]
      const files = new Set<string>()
      for (const id of ids) {
        const file = id.replace(/^\0/, '').split('?')[0]   // \0 and ?query mark Vite's wrappers of a file
        if (file.includes('/node_modules/')) files.add(file)
      }
      fs.writeFileSync(path.join(__dirname, `modules-${name}.txt`), [...files].sort().join('\n') + '\n')
    }
  }
}
