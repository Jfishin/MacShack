// SPDX-License-Identifier: GPL-3.0-or-later
// The Wine rule of the child_process stand-in. Heroic is given MacShack Play's Wine as its wine binary, the literal
// path /macshack/play/wine, or /macshack/play/d3dm/wine for MacShack Play (D3DMetal), which a game can choose
// in its Wine tab; but Wine runs only in MacShack Play, a second app. So the Wine commands Heroic
// runs are answered here: what needs no Wine at all (wineboot, wineserver, winepath) at once, a game (Heroic's
// waitforexitandrun, as for a sideloaded game) starts in Play through the host (isGameStart, gameRequest), GOG's
// redistributables are answered as done (isGogRedistributable), and every other step (reg add, a game's own installer
// .exe/.bat/.msi) is queued in <prefix>/../macshack-setup.json for Play to run before the game.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const play = '/macshack/play'
// MacShack Play (D3DMetal)'s Wine: a game started with it asks Play for the D3DMetal engine.
const d3dm = `${play}/d3dm`
const wineBinaries = new Set([play, d3dm].flatMap((dir) => ['wine', 'wine64', 'wineserver'].map((name) => `${dir}/${name}`)))

export type Answer = { code: number; stdout?: string; stderr?: string }

export function isPlayWine(bin: string): boolean {
  return wineBinaries.has(path.posix.normalize(bin))
}

// Heroic's runWineCommand always sets PROTON_VERB, and only a game start uses waitforexitandrun (a sideloaded game's
// executable); setup steps use run or runinprefix. wineboot and winepath stay answered here whatever the verb.
export function isGameStart(bin: string, args: string[], env: Record<string, string>): boolean {
  if (path.posix.basename(bin) === 'wineserver' || env.PROTON_VERB !== 'waitforexitandrun' || !args[0]) return false
  return !['wineboot', 'winepath', 'cmd'].includes(args[0].toLowerCase().replace(/\.exe$/, ''))
}

// The host's game.start request for a game run through Wine, the fields macshack_subprocess.py sends for gogdl's.
// engine is 'd3dm' for MacShack Play (D3DMetal)'s Wine, else '' (Play's default engine).
export function gameRequest(bin: string, args: string[], env: Record<string, string>, cwd: string | undefined) {
  const engine: 'd3dm' | '' = path.posix.dirname(path.posix.normalize(bin)) === d3dm ? 'd3dm' : ''
  return { kind: 'windows', exe: args[0], args: args.slice(1), env, cwd: cwd ?? null, prefix: env.WINEPREFIX ?? null, engine }
}

// The variables cmd expands for Play's prefix: Heroic's Epic cloud saves send %USERPROFILE%/Documents,
// %APPDATA% and the like to `cmd /c winepath -u` and rely on cmd to expand them.
const cmdVariables: Record<string, string> = {
  USERPROFILE: 'C:\\users\\steamuser',
  APPDATA: 'C:\\users\\steamuser\\AppData\\Roaming',
  LOCALAPPDATA: 'C:\\users\\steamuser\\AppData\\Local',
  PUBLIC: 'C:\\users\\Public',
  PROGRAMDATA: 'C:\\ProgramData'
}

// C:\ is <prefix>/drive_c and Z:\ is / (Wine's default drives); any other letter is the prefix's dosdevices link.
// Play's prefix keeps Wine's user folder name, steamuser, so C:\users\steamuser maps across unchanged, case kept.
// %NAME% is expanded first (names in any case). An unknown %NAME% gives '', as winepath gives nothing for a path it
// cannot map; a lone % (a file name like "100% Orange Juice") is kept as it is.
export function windowsToUnix(prefix: string, winPath: string): string {
  let unknown = false
  const expanded = winPath.replace(/%([^%\s\\/]+)%/g, (whole, name: string) => {
    const value = cmdVariables[name.toUpperCase()]
    if (value === undefined) unknown = true
    return value ?? whole
  })
  const match = /^([a-zA-Z]):(?:[\\/](.*))?$/.exec(expanded)
  if (!match || unknown) return ''
  const drive = match[1].toLowerCase()
  const rest = (match[2] ?? '').replaceAll('\\', '/')
  if (drive === 'z') return withRealCase('/', rest)
  if (drive === 'c') return withRealCase(path.posix.join(prefix, 'drive_c'), rest)
  return withRealCase(path.posix.join(prefix, 'dosdevices', `${drive}:`), rest)
}

// root joined with rest, each part of rest that exists under its folder in whatever case it has there: a Windows path
// ignores case (C:\Users is C:\users), the iOS file system does not, and Heroic looks for what winepath names. From
// the first part that exists in no case on, the rest is kept as given.
function withRealCase(root: string, rest: string): string {
  let at = root
  const parts = rest.split('/').filter((part) => part && part !== '.')
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i]
    if (part === '..') {
      at = path.posix.dirname(at)
      continue
    }
    let real: string | undefined
    try {
      const names = fs.readdirSync(at)
      real = names.includes(part) ? part : names.find((name) => name.toLowerCase() === part.toLowerCase())
    } catch {
      // not a folder that can be listed: the rest as given
    }
    if (!real) return path.posix.join(at, ...parts.slice(i))
    at = path.posix.join(at, real)
  }
  return path.posix.normalize(at)
}

export function unixToWindows(prefix: string, unixPath: string): string {
  if (!path.posix.isAbsolute(unixPath)) return ''
  const unix = path.posix.normalize(unixPath).replace(/(.)\/+$/, '$1')
  const driveC = path.posix.join(prefix, 'drive_c')
  if (unix === driveC) return 'C:\\'
  if (unix.startsWith(driveC + '/')) return 'C:\\' + unix.slice(driveC.length + 1).replaceAll('/', '\\')
  return 'Z:' + unix.replaceAll('/', '\\')
}

// Answers one run of MacShack Play's wine, wine64 or wineserver. Heroic's args are Wine's: the Windows program first.
export function answerWine(bin: string, args: string[], env: Record<string, string>, cwd: string | undefined): Answer {
  // No wineserver runs in this app, so there is nothing to kill or wait for (wineserver -k, --wait).
  if (path.posix.basename(bin) === 'wineserver') return { code: 0 }
  const program = (args[0] ?? '').toLowerCase().replace(/\.exe$/, '')
  // Play makes and updates the prefix itself when it first runs Wine (wineboot --init, -u, and -k for shutdown).
  if (program === 'wineboot') return { code: 0 }
  // Heroic asks through cmd: cmd /c winepath -u|-w <path>.
  if (program === 'winepath') return winepath(env.WINEPREFIX, args.slice(1))
  if (program === 'cmd' && args[1]?.toLowerCase() === '/c' && args[2]?.toLowerCase().replace(/\.exe$/, '') === 'winepath') {
    return winepath(env.WINEPREFIX, args.slice(3))
  }
  const redist = args.find(isGogRedistributable)
  if (redist) {
    return {
      code: 0,
      stdout: `MacShack: ${path.posix.basename(redist)} is one of GOG's redistributables; MacShack Play has its own VC++ runtime and no equivalent of the others, so it is not run\n`
    }
  }
  return queueForPlay(args, env, cwd)
}

// Heroic's "Install redistributables" for GOG (gogdl redist into Heroic's tools/redist/gog, then gog/setup.ts runs them
// under Wine: the ISI script interpreter, VC++, DirectX, PhysX through msiexec) maps to Play where Play has an
// equivalent, otherwise is hidden (the design's rule). Play sets up the VC++ runtime itself (its VC++ runtime entries)
// and draws with its own DXMT; the others have none. So none is queued: they would run before the game at every
// launch until they worked. The path is the one Heroic builds: Electron's appData (electron/app.ts: HOME's
// Application Support), heroic/tools/redist/gog.
function isGogRedistributable(arg: string): boolean {
  const folder = path.posix.join(os.homedir(), 'Library', 'Application Support', 'heroic', 'tools', 'redist', 'gog')
  return path.posix.isAbsolute(arg) && path.posix.normalize(arg).startsWith(folder + '/')
}

function winepath(prefix: string | undefined, args: string[]): Answer {
  if (!prefix) return { code: 1, stderr: 'winepath: WINEPREFIX is not set\n' }
  // winepath's default is --unix.
  const toWindows = args[0] === '-w' || args[0] === '--windows'
  const paths = args[0]?.startsWith('-') ? args.slice(1) : args
  const mapped = paths.map((p) => (toWindows ? unixToWindows(prefix, p) : windowsToUnix(prefix, p))).filter(Boolean)
  if (!mapped.length) return { code: 1 }
  return { code: 0, stdout: mapped.map((p) => p + '\n').join('') }
}

// Appends {argv, env, cwd} to <prefix>/../macshack-setup.json. env is only what Heroic set beyond this process's own
// environment (WINEPREFIX, DLL overrides, DXVK settings), which is what Play needs to repeat the step. The file is
// written whole to a temporary file and renamed over the old one, so Play never reads half a file; the read, append
// and write are synchronous, so Heroic's concurrent Wine commands (it registers DLL overrides in a forEach) are
// appended one after another and none is lost.
function queueForPlay(argv: string[], env: Record<string, string>, cwd: string | undefined): Answer {
  const prefix = env.WINEPREFIX
  if (!prefix) return { code: 1, stderr: 'MacShack: WINEPREFIX is not set, so this Wine step cannot be queued for Play\n' }
  const file = path.resolve(prefix, '..', 'macshack-setup.json')
  let queued: unknown[] = []
  try {
    // Empty is an empty list: Play may leave the file so once it has run the steps.
    const text = fs.readFileSync(file, 'utf8')
    queued = text.trim() ? JSON.parse(text) : []
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') {
      // Overwriting a file that cannot be read would lose the steps already in it.
      return { code: 1, stderr: `MacShack: ${file} cannot be read: ${(error as Error).message}\n` }
    }
  }
  if (!Array.isArray(queued)) return { code: 1, stderr: `MacShack: ${file} does not hold a list\n` }
  const changed = Object.fromEntries(Object.entries(env).filter(([key, value]) => process.env[key] !== value))
  queued.push({ argv, env: { ...changed, WINEPREFIX: prefix }, cwd: cwd ?? null })
  const temporary = `${file}.${process.pid}.tmp`
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    fs.writeFileSync(temporary, JSON.stringify(queued, null, 2) + '\n')
    fs.renameSync(temporary, file)
  } catch (error) {
    fs.rmSync(temporary, { force: true })
    return { code: 1, stderr: `MacShack: ${file} cannot be written: ${(error as Error).message}\n` }
  }
  return { code: 0 }
}
