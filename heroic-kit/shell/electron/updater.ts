// SPDX-License-Identifier: GPL-3.0-or-later
// An auto-updater that never updates: MacShack updates Heroic by downloading a new kit, and no update check leaves the
// device. It is electron's autoUpdater and, through vite.alias.ts, electron-updater's too: Heroic imports the latter,
// whose real updater would look for app-update.yml beside an Electron app and report an update error at every start.
import { EventEmitter } from 'node:events'
import { partial } from './standIn'

class InertUpdater extends EventEmitter {
  autoDownload = false
  autoInstallOnAppQuit = false
  checkForUpdates() {
    return Promise.resolve(null)
  }
  downloadUpdate() {
    return Promise.resolve([])
  }
  quitAndInstall() {}
}

export const autoUpdater = partial('electron.autoUpdater', new InertUpdater())
