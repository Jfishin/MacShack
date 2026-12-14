// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's stand-in for `electron` in Heroic's backend bundle (vite.alias.ts routes the name here): MacShack runs the
// backend on plain Node, where Electron does not exist. It exports every name the backend reads from electron: Heroic's
// own imports (src/backend, src/common) and the packages bundled with it (electron-store reads ipcRenderer). What
// needs the device goes to MacShack's host over the channel (../channel.ts), which is attached when this module loads
// if MACSHACK_CHANNEL_FD is set. One file per part: app, window (BrowserWindow and IPC), system (host calls),
// safeStorage, net (protocol, net, session), inert (Menu, Tray, nativeImage), updater, process (Electron's additions to
// Node's process). Any Electron API not filled in throws when used, naming itself (standIn.ts). ../early comes first:
// it puts the kit's fetch and the unhandled rejection report in place before any other module, Heroic's included.
import '../early'
import './process'
import { connect, type Channel } from '../channel'
import { app, appReady } from './app'
import { useChannel } from './host'
import { listenProtocol } from './net'
import { loadSafeStorageKey } from './safeStorage'
import { loadScreenSize, setPhoneZoomDefault } from './system'
import { listenIpc } from './window'

export { app } from './app'
export { autoUpdater } from './updater'
export { BrowserWindow, ipcMain } from './window'
export { clipboard, dialog, Notification, powerSaveBlocker, screen, shell } from './system'
export { Menu, nativeImage, Tray } from './inert'
export { net, protocol, session } from './net'
export { safeStorage } from './safeStorage'

// electron-store takes its renderer-process path when ipcRenderer is set; this is the main process.
export const ipcRenderer = undefined

// Attaches the host's channel: the page's IPC and the host's protocol requests are answered from then on, and
// app.whenReady() resolves once the screen size and the safeStorage key are in (and an iPhone's first zoom is set).
export async function attachHost(channel: Channel): Promise<void> {
  useChannel(channel)
  listenIpc(channel)
  listenProtocol(channel)
  await Promise.all([loadScreenSize(), loadSafeStorageKey()])
  setPhoneZoomDefault(app.getPath('userData'))
  if (!app.isReady()) appReady()
}

const fd = process.env.MACSHACK_CHANNEL_FD
if (fd) void attachHost(connect(Number(fd)))
