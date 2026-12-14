// SPDX-License-Identifier: GPL-3.0-or-later
// The electron APIs that are the device's, answered by MacShack's host over the channel (host calls; heroic-kit/README
// lists them): dialogs, opening links, notifications, the clipboard, the screen and keeping the device awake. A failed
// call is logged and given the answer of a dismissed dialog or an empty clipboard, so Heroic carries on.
import { EventEmitter } from 'node:events'
import fs from 'node:fs'
import path from 'node:path'
import { callOr } from './host'
import { partial } from './standIn'

// Electron's dialog functions take an optional parent window first.
const optionsOf = (args: any[]) => (args.length > 1 ? args[1] : args[0]) ?? {}

export const dialog = partial('electron.dialog', {
  async showOpenDialog(...args: any[]): Promise<{ canceled: boolean; filePaths: string[] }> {
    const { properties = ['openFile'], defaultPath } = optionsOf(args)
    const answer = await callOr<{ canceled?: unknown; filePaths?: unknown } | null>(
      'dialog.open',
      { properties, defaultPath },
      null
    )
    const filePaths = Array.isArray(answer?.filePaths) ? answer.filePaths.map(String) : []
    return { canceled: answer?.canceled !== false || filePaths.length === 0, filePaths }
  },
  // Electron's detail line goes under the message.
  async showMessageBox(...args: any[]): Promise<{ response: number; checkboxChecked: boolean }> {
    const { type = 'none', title = '', message = '', detail, buttons = [], cancelId = 0 } = optionsOf(args)
    const params = { type, title, message: detail ? `${message}\n\n${detail}` : message, buttons }
    const answer = await callOr<{ response?: unknown } | null>('dialog.message', params, null)
    return { response: typeof answer?.response === 'number' ? answer.response : cancelId, checkboxChecked: false }
  },
  showErrorBox(title: string, content: string) {
    void callOr('dialog.message', { type: 'error', title, message: content, buttons: [] }, undefined)
  }
})

export const shell = partial('electron.shell', {
  openExternal: (url: string) => callOr('shell.openExternal', { url }, undefined)
})

export class Notification extends EventEmitter {
  static isSupported() {
    return true
  }
  constructor(private readonly options: { title?: string; body?: string } = {}) {
    super()
    return partial('electron.Notification', this)
  }
  show() {
    const { title = '', body = '' } = this.options
    void callOr('notify', { title, body }, undefined)
  }
  close() {}
}

// Electron's clipboard is synchronous; the host's answer is not. Heroic reads the clipboard only inside an IPC
// handler, which awaits what it returns.
export const clipboard = partial('electron.clipboard', {
  readText: () => callOr('clipboard.read', {}, ''),
  writeText: (text: string) => callOr('clipboard.write', { text }, undefined)
})

// Asked once at start (attachHost); until then, and if the host cannot say, a common iPad size in points. Always the
// screen in landscape, the long side as the width, whichever way the device was held at start: the host's size follows
// the orientation, and Heroic's zoom shrinks the page on a screen under 1200 points wide, which in portrait would zoom
// an iPad out and keep it so after it turned.
let size = { width: 1180, height: 820 }
let phone = false

export const screenSize = () => ({ ...size })

export async function loadScreenSize() {
  const answer = await callOr<{ width?: unknown; height?: unknown; phone?: unknown } | null>('screen.size', {}, null)
  if (typeof answer?.width === 'number' && typeof answer?.height === 'number') {
    size = { width: Math.max(answer.width, answer.height), height: Math.min(answer.width, answer.height) }
  }
  phone = answer?.phone === true
}

// The zoom an iPhone starts at: at Heroic's 100% a phone's screen shows hardly a game card. One of the Zoom slider's
// steps (Accessibility), and on a phone's narrow screen Heroic's own small-screen rule zooms out further still.
export const phoneZoomPercent = 80

// On an iPhone whose Heroic has no Zoom setting yet, writes phoneZoomPercent where Heroic keeps it (configStore's
// store/config.json under userData), so Heroic applies it as its own and its slider shows it; a setting already there,
// the user's, stays. Runs before the app is ready, before Heroic reads the setting. A file that is not JSON is left to
// Heroic's store, and a file that cannot be written is logged: Heroic starts at 100% then.
export function setPhoneZoomDefault(userData: string) {
  if (!phone) return
  const file = path.join(userData, 'store', 'config.json')
  let config: Record<string, unknown> = {}
  try {
    config = JSON.parse(fs.readFileSync(file, 'utf8'))
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') return
  }
  if (typeof config !== 'object' || config === null || 'zoomPercent' in config) return
  config.zoomPercent = phoneZoomPercent
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    fs.writeFileSync(file, JSON.stringify(config, null, '\t'))
  } catch (error) {
    console.error(`MacShack: the iPhone's first zoom could not be written to ${file}: ${error}`)
  }
}

function display() {
  const bounds = { x: 0, y: 0, ...size }
  return { id: 0, bounds, workArea: bounds, size: { ...size }, workAreaSize: { ...size }, scaleFactor: 1, rotation: 0 }
}

export const screen = partial('electron.screen', { getPrimaryDisplay: display })

// One host setting for every blocker Heroic holds: on while any is started.
const blockers = new Set<number>()
let lastBlocker = 0

export const powerSaveBlocker = partial('electron.powerSaveBlocker', {
  start(_type: string): number {
    const id = ++lastBlocker
    if (blockers.size === 0) void callOr('idle.block', { on: true }, undefined)
    blockers.add(id)
    return id
  },
  stop(id: number) {
    if (blockers.delete(id) && blockers.size === 0) void callOr('idle.block', { on: false }, undefined)
  }
})
