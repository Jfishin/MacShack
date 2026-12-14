// SPDX-License-Identifier: GPL-3.0-or-later
// Heroic's window and its IPC on MacShack. The page is Heroic's frontend in the host's web view; what Electron would
// send between processes goes over the channel instead:
//   ipc-invoke (page -> Node)  answered by the ipcMain.handle handler, with ipc-result {id, ok, value | error}
//   ipc-send (page -> Node)    emitted to ipcMain.on listeners
//   ipc-event (Node -> page)   what Heroic sends with webContents.send
// Values cross as JSON, not Electron's structured clone: undefined and functions drop out, a Date becomes a string.
import { EventEmitter } from 'node:events'
import type { Channel, Message } from '../channel'
import { callOr, send } from './host'
import { session } from './net'
import { partial } from './standIn'
import { screenSize, shell } from './system'

type Handler = (event: unknown, ...args: any[]) => unknown
const handlers = new Map<string, Handler>()

class IpcMain extends EventEmitter {
  handle(channel: string, handler: Handler) {
    if (handlers.has(channel)) throw new Error(`Attempted to register a second handler for '${channel}'`)
    handlers.set(channel, handler)
  }
  removeHandler(channel: string) {
    handlers.delete(channel)
  }
}

export const ipcMain = partial('electron.ipcMain', new IpcMain())

// Only the first window's webContents is the page: Heroic makes its main window first, and any later window (a
// browser game, a link opened in a new window) has no page of its own in MacShack.
class WebContents extends EventEmitter {
  userAgent = ''
  zoomFactor = 1
  constructor(private readonly isPage: boolean) {
    super()
  }
  get session() {
    return session.defaultSession
  }
  send(channel: string, ...args: unknown[]) {
    if (this.isPage) send({ t: 'ipc-event', channel, args })
  }
  // Heroic's controller navigation (the gamepadAction handler) drives the page with synthetic input and history; the
  // page's bridge turns these reserved channels into DOM events. The input event goes as Heroic gave it.
  sendInputEvent(inputEvent: object) {
    this.send('macshack:input', inputEvent)
  }
  goBack() {
    this.send('macshack:goBack')
  }
  canGoBack() {
    return true
  }
  // Heroic's Zoom setting (Accessibility) sets a zoom level, which Electron turns into a factor of 1.2 to the power of
  // the level; the host's web view takes the factor as its page zoom, which lays the page out again at that size.
  setZoomLevel(level: number) {
    this.setZoomFactor(1.2 ** level)
  }
  setZoomFactor(factor: number) {
    if (!Number.isFinite(factor) || factor <= 0) return
    this.zoomFactor = factor
    if (this.isPage) void callOr('page.zoom', { factor }, undefined)
  }
  getZoomFactor() {
    return this.zoomFactor
  }
  // Pinch zoom, devtools and pop-up windows are the host web view's concern.
  setVisualZoomLevelLimits() {}
  setWindowOpenHandler() {}
  openDevTools() {}
}

let mainWindow: BrowserWindow | undefined

export class BrowserWindow extends EventEmitter {
  readonly webContents: WebContents
  menuBarVisible = false

  constructor(_options?: object) {
    super()
    const isMain = !mainWindow
    this.webContents = partial('electron.webContents', new WebContents(isMain))
    const window = partial('electron.BrowserWindow', this)
    if (isMain) mainWindow = window
    return window
  }

  static getAllWindows(): BrowserWindow[] {
    return mainWindow ? [mainWindow] : []
  }

  // The host loads Heroic's page itself (heroic-kit/README.md), and only when asked here: Heroic loads its window once
  // its backend is ready for the page's first invokes. Heroic waits for these events to show its window.
  loadFile(_file?: string): Promise<void> {
    if (this === mainWindow) {
      void callOr('page.load', {}, undefined)
      setImmediate(() => {
        this.emit('ready-to-show')
        this.webContents.emit('did-finish-load')
      })
    }
    return Promise.resolve()
  }
  // A later window's web page opens in the browser instead.
  loadURL(url: string): Promise<void> {
    if (this === mainWindow) return this.loadFile()
    return /^https?:\/\//i.test(url) ? shell.openExternal(url) : Promise.resolve()
  }

  getBounds() {
    return { x: 0, y: 0, ...screenSize() }
  }
  getTitle() {
    return 'Heroic Games Launcher'
  }
  isVisible() {
    return true
  }
  isFocused() {
    return true
  }
  isMaximized() {
    return false
  }
  isMinimized() {
    return false
  }
  // The window is the host's full-screen view: sizing, showing and decorating it are the host's.
  show() {}
  hide() {}
  focus() {}
  close() {}
  maximize() {}
  unmaximize() {}
  minimize() {}
  restore() {}
  reload() {}
  setFullScreen() {}
  setIcon() {}
  setMenu() {}
  setTitle() {}
  setProgressBar() {}
}

function event(): object {
  const sender = mainWindow?.webContents
  return { sender, frameId: 0, processId: 0, returnValue: undefined, reply: sender?.send.bind(sender) }
}

const message = (error: unknown) => (error instanceof Error ? error.message : String(error))

export function listenIpc(channel: Channel) {
  channel.on('ipc-invoke', async ({ id, channel: name, args }: Message) => {
    const handler = handlers.get(name)
    // The page waits for every invoke: one with no handler is answered too.
    if (!handler) return channel.send({ t: 'ipc-result', id, ok: false, error: `No handler registered for '${name}'` })
    try {
      const value = await handler(event(), ...(args ?? []))
      channel.send({ t: 'ipc-result', id, ok: true, value })
    } catch (error) {
      channel.send({ t: 'ipc-result', id, ok: false, error: message(error) })
    }
  })
  channel.on('ipc-send', ({ channel: name, args }: Message) => {
    // emit('error') with no listener would throw; Electron drops a message nobody listens for.
    if (ipcMain.listenerCount(name) > 0) ipcMain.emit(name, event(), ...(args ?? []))
  })
}
