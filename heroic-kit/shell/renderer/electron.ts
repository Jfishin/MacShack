// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's stand-in for `electron` in Heroic's preload (vite.preload.ts routes the name here), which runs in the
// host's web view instead of an Electron renderer: ipcRenderer goes over the bridge's window.__macshackIpc, and
// contextBridge.exposeInMainWorld puts the value on window, as there is no isolated world to cross. Heroic's preload
// reads nothing else from electron.
import { bridge } from './ipc'

type Listener = (event: IpcRendererEvent, ...args: any[]) => void

// What Electron passes a listener first. Heroic's listeners ignore it.
export interface IpcRendererEvent {
  sender: typeof ipcRenderer
  senderId: number
  ports: never[]
}

// Each listener's removal functions on the bridge, so removeListener can find them.
const added = new Map<string, Map<Listener, (() => void)[]>>()

function add(channel: string, listener: Listener, once: boolean) {
  const event: IpcRendererEvent = { sender: ipcRenderer, senderId: 0, ports: [] }
  const off = bridge().on(channel, (...args: unknown[]) => {
    if (once) forget(channel, listener, off)
    listener(event, ...args)
  })
  let forChannel = added.get(channel)
  if (!forChannel) added.set(channel, (forChannel = new Map()))
  forChannel.set(listener, [...(forChannel.get(listener) ?? []), off])
}

function forget(channel: string, listener: Listener, off: () => void) {
  off()
  const offs = added.get(channel)?.get(listener)?.filter((f) => f !== off)
  if (offs?.length) added.get(channel)!.set(listener, offs)
  else added.get(channel)?.delete(listener)
}

export const ipcRenderer = {
  send(channel: string, ...args: unknown[]) {
    bridge().send(channel, ...args)
  },
  invoke(channel: string, ...args: unknown[]) {
    return bridge().invoke(channel, ...args)
  },
  on(channel: string, listener: Listener) {
    add(channel, listener, false)
    return ipcRenderer
  },
  once(channel: string, listener: Listener) {
    add(channel, listener, true)
    return ipcRenderer
  },
  removeListener(channel: string, listener: Listener) {
    for (const off of added.get(channel)?.get(listener) ?? []) off()
    added.get(channel)?.delete(listener)
    return ipcRenderer
  },
  off(channel: string, listener: Listener) {
    return ipcRenderer.removeListener(channel, listener)
  },
  removeAllListeners(channel?: string) {
    for (const name of channel === undefined ? [...added.keys()] : [channel]) {
      for (const offs of added.get(name)?.values() ?? []) offs.forEach((off) => off())
      added.delete(name)
    }
    return ipcRenderer
  }
}

export const contextBridge = {
  exposeInMainWorld(key: string, api: unknown) {
    ;(window as unknown as Record<string, unknown>)[key] = api
  }
}

export default { ipcRenderer, contextBridge }
