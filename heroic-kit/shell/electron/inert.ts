// SPDX-License-Identifier: GPL-3.0-or-later
// Electron APIs with nothing to do on iOS: the menu bar, context menus, the tray icon and its images. Heroic sets them
// up at start, so each call works and does nothing.
import { EventEmitter } from 'node:events'
import { partial } from './standIn'

const menu = () => partial('electron.Menu instance', { popup() {} })

export const Menu = partial('electron.Menu', {
  buildFromTemplate: (_template: unknown[]) => menu(),
  setApplicationMenu() {}
})

export class Tray extends EventEmitter {
  constructor(_image?: unknown) {
    super()
    return partial('electron.Tray', this)
  }
  setContextMenu() {}
  setToolTip() {}
  setImage() {}
}

// Images are never decoded: an image is empty, whatever its file holds.
function image(): any {
  const self = partial('electron.NativeImage', {
    isEmpty: () => true,
    resize: () => self
  })
  return self
}

export const nativeImage = partial('electron.nativeImage', {
  createFromPath: (_path: string) => image()
})
