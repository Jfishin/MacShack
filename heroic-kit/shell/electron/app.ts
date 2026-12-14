// SPDX-License-Identifier: GPL-3.0-or-later
// electron.app for Heroic on MacShack: macOS's paths under the HOME MacShack gives Node, the version of the Heroic the
// kit was built from, ready once the host is attached, and quitting handed to the host.
import { EventEmitter } from 'node:events'
import os from 'node:os'
import path from 'node:path'
import { callOr } from './host'
import { partial } from './standIn'

// Heroic's package.json version, written in at build time by vite.alias.ts: no package.json ships beside the bundle.
declare const __HEROIC_VERSION__: string

// The paths Electron gives a macOS app named heroic. os.homedir() and os.tmpdir() read HOME and TMPDIR, which MacShack
// sets for Node, and drop a trailing slash.
const home = () => os.homedir()
const appSupport = () => path.join(home(), 'Library', 'Application Support')
const paths: Record<string, () => string> = {
  home,
  appData: appSupport,
  userData: () => path.join(appSupport(), 'heroic'),
  temp: () => os.tmpdir(),
  logs: () => path.join(home(), 'Library', 'Logs', 'heroic'),
  desktop: () => path.join(home(), 'Desktop'),
  documents: () => path.join(home(), 'Documents'),
  downloads: () => path.join(home(), 'Downloads'),
  exe: () => process.execPath
}
const setPaths = new Map<string, string>()

let markReady: () => void
const ready = new Promise<void>((resolve) => (markReady = resolve))
let isReady = false

class App extends EventEmitter {
  readonly isPackaged = true
  // No dock menu: Electron has app.dock only on macOS, and Heroic's tray code checks for it.
  readonly dock = undefined
  readonly commandLine = {
    appendSwitch() {},
    appendArgument() {},
    hasSwitch: () => false,
    getSwitchValue: () => ''
  }

  getPath(name: string): string {
    const known = setPaths.get(name) ?? paths[name]?.()
    if (known === undefined) throw new Error(`Failed to get '${name}' path: not known in MacShack`)
    return known
  }
  setPath(name: string, value: string) {
    setPaths.set(name, value)
  }
  getVersion() {
    return __HEROIC_VERSION__
  }
  whenReady() {
    return ready
  }
  isReady() {
    return isReady
  }
  // MacShack runs one Heroic.
  requestSingleInstanceLock() {
    return true
  }
  // The host closes Heroic's view and treats Node's end as normal. Electron's exit ends the process at once;
  // Node shares MacShack's process, so it asks the host the same way.
  quit() {
    void callOr('app.quit', {}, undefined)
  }
  exit() {
    this.quit()
  }
  // Opening Heroic again is the user's choice in MacShack.
  relaunch() {}
  focus() {}
  // heroic:// links reach Heroic through the host's web view (protocol.handle), which needs no OS registration: the
  // registration Heroic asks for at every start succeeds.
  isDefaultProtocolClient() {
    return false
  }
  setAsDefaultProtocolClient() {
    return true
  }
  setAppUserModelId() {}
  setAboutPanelOptions() {}
  showAboutPanel() {}
}

export const app = partial('electron.app', new App())

// Called once the host is attached and what the stand-in needs from it at start (screen size, safeStorage key) is in.
export function appReady() {
  isReady = true
  markReady()
  app.emit('ready')
}
