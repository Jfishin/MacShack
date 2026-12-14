// SPDX-License-Identifier: GPL-3.0-or-later
// What Electron adds to Node's `process` and Heroic's backend uses. Heroic's system report (logged with its errors)
// reads process.getSystemVersion(); without it, every logged error would throw again while being logged.
import os from 'node:os'

declare global {
  namespace NodeJS {
    interface Process {
      getSystemVersion?(): string
    }
  }
}

// Electron gives the macOS version; Node on iOS knows the Darwin release, which names the same system.
process.getSystemVersion ??= () => os.release()
