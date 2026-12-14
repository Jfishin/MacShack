// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's stand-in for the Node modules `process`, `os` and `graceful-fs` in Heroic's preload (vite.preload.ts
// routes the names here). The preload imports Heroic's backend/constants/environment for its Steam Deck and Flatpak
// flags, which read these in an Electron renderer; in the web view there is no Node, and the answers are those of a
// Mac that is neither: no environment variables, an Apple chip, no /.flatpak-info. The bare `process` the same file
// reads is the one vite.preload.ts wraps the bundle in.

export const env: Record<string, string | undefined> = {}

export function cpus() {
  return [{ model: 'Apple', speed: 0 }]
}

export function readFileSync(path: string): never {
  const error = new Error(`ENOENT: no such file or directory, open '${path}'`) as Error & { code: string }
  error.code = 'ENOENT'
  throw error
}

export default { env, cpus, readFileSync }
