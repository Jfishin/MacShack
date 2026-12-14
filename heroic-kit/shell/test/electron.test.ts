// SPDX-License-Identifier: GPL-3.0-or-later
// The electron stand-in against a fake channel: a fake host answers its calls, and the tests deliver the page's and
// the host's messages as the real channel would.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import type { Channel, Message } from '../channel'

type Host = (method: string, params: any) => unknown

// A channel whose `call` requests go to `host` and whose other messages are kept in `sent`.
function fakeChannel(host: Host = () => null) {
  const sent: Message[] = []
  const calls: { method: string; params: any }[] = []
  const handlers = new Map<string, ((msg: Message) => void)[]>()
  let id = 0
  const channel: Channel & { deliver(msg: Message): void } = {
    nextId: () => ++id,
    send: (msg) => (sent.push(msg as Message), true),
    onClose: () => {},
    on: (t, handler) => void handlers.set(t, [...(handlers.get(t) ?? []), handler]),
    async request(msg: any) {
      calls.push({ method: msg.method, params: msg.params })
      return host(msg.method, msg.params)
    },
    deliver: (msg) => handlers.get(msg.t)?.forEach((handler) => handler(msg))
  }
  return { channel, sent, calls }
}

// A fresh copy of the stand-in for each test (it keeps the window, handlers and schemes in module state), attached to
// a fake channel.
async function electronWith(host?: Host) {
  vi.resetModules()
  const electron = await import('../electron')
  const fake = fakeChannel(host)
  await electron.attachHost(fake.channel)
  return { electron, ...fake }
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0))

let home: string | undefined
beforeEach(() => {
  home = process.env.HOME
  vi.spyOn(console, 'error').mockImplementation(() => {})
})
afterEach(() => {
  process.env.HOME = home
  vi.restoreAllMocks()
})

test('getPath userData is under HOME', async () => {
  process.env.HOME = '/h'
  const { electron } = await electronWith()
  const { app } = electron
  expect(app.getPath('userData')).toBe('/h/Library/Application Support/heroic')
  expect(app.getPath('appData')).toBe('/h/Library/Application Support')
  expect(app.getPath('home')).toBe('/h')
  expect(app.getPath('logs')).toBe('/h/Library/Logs/heroic')
  expect(() => app.getPath('nonsense')).toThrow()
})

test('getVersion is the version the kit was built from', async () => {
  const { electron } = await electronWith()
  expect(electron.app.getVersion()).toBe('9.9.9-test')
  expect(electron.app.isPackaged).toBe(true)
})

test('whenReady resolves once the host is attached', async () => {
  vi.resetModules()
  const electron = await import('../electron')
  let ready = false
  void electron.app.whenReady().then(() => (ready = true))
  await settle()
  expect(ready).toBe(false)
  await electron.attachHost(fakeChannel().channel)
  await settle()
  expect(ready).toBe(true)
  expect(electron.app.isReady()).toBe(true)
})

test('ipcMain.handle answers ipc-invoke', async () => {
  const { electron, channel, sent } = await electronWith()
  electron.ipcMain.handle('double', (_event: unknown, n: number) => n * 2)
  channel.deliver({ t: 'ipc-invoke', id: 7, channel: 'double', args: [21] })
  await settle()
  expect(sent).toContainEqual({ t: 'ipc-result', id: 7, ok: true, value: 42 })
})

test('handler throw becomes ipc-result error', async () => {
  const { electron, channel, sent } = await electronWith()
  electron.ipcMain.handle('fails', async () => {
    throw new Error('boom')
  })
  channel.deliver({ t: 'ipc-invoke', id: 8, channel: 'fails', args: [] })
  await settle()
  expect(sent).toContainEqual({ t: 'ipc-result', id: 8, ok: false, error: 'boom' })
})

test('an ipc-invoke with no handler is answered with an error', async () => {
  const { channel, sent } = await electronWith()
  channel.deliver({ t: 'ipc-invoke', id: 9, channel: 'nobody', args: [] })
  await settle()
  expect(sent).toContainEqual({ t: 'ipc-result', id: 9, ok: false, error: "No handler registered for 'nobody'" })
})

test('ipc-send reaches ipcMain.on listeners with the window as sender', async () => {
  const { electron, channel, sent } = await electronWith()
  const win = new electron.BrowserWindow({})
  const got: unknown[] = []
  electron.ipcMain.on('lock', (event: any, playing: boolean) => {
    got.push(playing)
    event.sender.send('locked', playing)
  })
  channel.deliver({ t: 'ipc-send', channel: 'lock', args: [true] })
  channel.deliver({ t: 'ipc-send', channel: 'nobody-listens', args: [] })
  expect(got).toEqual([true])
  expect(sent).toContainEqual({ t: 'ipc-event', channel: 'locked', args: [true] })
  expect(electron.BrowserWindow.getAllWindows()).toEqual([win])
})

test('loading the page asks the host to show it, and Heroic still gets ready-to-show', async () => {
  const { electron, calls } = await electronWith()
  const win = new electron.BrowserWindow({})
  let shown = false
  win.once('ready-to-show', () => (shown = true))
  await win.loadURL('http://localhost:5173')
  await settle()
  expect(calls).toContainEqual({ method: 'page.load', params: {} })
  expect(shown).toBe(true)
  // A later window is not the page and loads nothing in the host.
  const later = new electron.BrowserWindow({})
  await later.loadFile('index.html')
  expect(calls.filter((call) => call.method === 'page.load')).toHaveLength(1)
})

test('webContents.send emits ipc-event', async () => {
  const { electron, sent } = await electronWith()
  const win = new electron.BrowserWindow({ width: 1200 })
  win.webContents.send('showDialog', 'title', 'message', 'ERROR')
  expect(sent).toContainEqual({ t: 'ipc-event', channel: 'showDialog', args: ['title', 'message', 'ERROR'] })
})

test('showOpenDialog calls dialog.open', async () => {
  const { electron, calls } = await electronWith((method) =>
    method === 'dialog.open' ? { canceled: false, filePaths: ['/x'] } : null
  )
  const win = new electron.BrowserWindow({})
  const result = await electron.dialog.showOpenDialog(win, { properties: ['openDirectory'], defaultPath: '/games' })
  expect(result).toEqual({ canceled: false, filePaths: ['/x'] })
  expect(calls).toContainEqual({
    method: 'dialog.open',
    params: { properties: ['openDirectory'], defaultPath: '/games' }
  })
})

test('showMessageBox calls dialog.message', async () => {
  const { electron, calls } = await electronWith((method) => (method === 'dialog.message' ? { response: 1 } : null))
  const result = await electron.dialog.showMessageBox({
    type: 'question',
    title: 'Exit',
    message: 'Are you sure?',
    detail: 'Downloads stop.',
    buttons: ['No', 'Yes']
  })
  expect(result.response).toBe(1)
  expect(calls).toContainEqual({
    method: 'dialog.message',
    params: { type: 'question', title: 'Exit', message: 'Are you sure?\n\nDownloads stop.', buttons: ['No', 'Yes'] }
  })
})

test('safeStorage round-trips through keychain calls', async () => {
  const keychain = new Map<string, string>()
  const host: Host = (method, params) => {
    if (method === 'keychain.get') return keychain.get(params.key) ?? null
    if (method === 'keychain.set') return void keychain.set(params.key, params.value)
    return null
  }
  const first = await electronWith(host)
  expect(first.electron.safeStorage.isEncryptionAvailable()).toBe(true)
  const sealed = first.electron.safeStorage.encryptString('sgdb api key')
  expect(sealed.toString('latin1')).not.toContain('sgdb api key')
  expect(first.calls.map((c) => c.method)).toEqual(expect.arrayContaining(['keychain.get', 'keychain.set']))
  // A later run gets the same key back from the keychain and opens what the first sealed.
  const second = await electronWith(host)
  expect(second.calls.map((c) => c.method)).not.toContain('keychain.set')
  expect(second.electron.safeStorage.decryptString(sealed)).toBe('sgdb api key')
})

test('protocol.handle answers protocol requests', async () => {
  const { electron, channel, sent } = await electronWith()
  let seen = ''
  electron.protocol.handle('imagecache', (request: Request) => {
    seen = request.url
    return new Response('hi', { status: 200, headers: { 'content-type': 'text/plain' } })
  })
  channel.deliver({ t: 'protocol', id: 3, scheme: 'imagecache', url: 'imagecache://x/y', method: 'GET', headers: {} })
  await settle()
  expect(seen).toBe('imagecache://x/y')
  expect(sent).toContainEqual({
    t: 'response',
    id: 3,
    status: 200,
    headers: { 'content-type': 'text/plain' },
    body: 'aGk='
  })
  channel.deliver({ t: 'protocol', id: 4, scheme: 'other', url: 'other://x', method: 'GET', headers: {} })
  await settle()
  expect(sent).toContainEqual(expect.objectContaining({ t: 'response', id: 4, status: 404 }))
})

test('app.quit asks the host to close Heroic', async () => {
  const { electron, calls } = await electronWith()
  electron.app.quit()
  await settle()
  expect(calls).toContainEqual({ method: 'app.quit', params: {} })
})

test('screen, clipboard, notifications and the sleep blocker go to the host', async () => {
  const { electron, calls } = await electronWith((method) => {
    if (method === 'screen.size') return { width: 1024, height: 768 }
    if (method === 'clipboard.read') return 'pasted'
    return null
  })
  expect(electron.screen.getPrimaryDisplay().workAreaSize).toEqual({ width: 1024, height: 768 })
  expect(await electron.clipboard.readText()).toBe('pasted')
  await electron.clipboard.writeText('copied')
  new electron.Notification({ title: 'Done', body: 'Installed' }).show()
  const id = electron.powerSaveBlocker.start('prevent-app-suspension')
  electron.powerSaveBlocker.stop(id)
  await electron.shell.openExternal('https://example.com')
  await settle()
  expect(calls).toEqual(
    expect.arrayContaining([
      { method: 'clipboard.write', params: { text: 'copied' } },
      { method: 'notify', params: { title: 'Done', body: 'Installed' } },
      { method: 'idle.block', params: { on: true } },
      { method: 'idle.block', params: { on: false } },
      { method: 'shell.openExternal', params: { url: 'https://example.com' } }
    ])
  )
})

test('what electron-store and electron-updater rely on', async () => {
  const { electron, calls } = await electronWith()
  // electron-store takes its renderer path when ipcRenderer is set.
  expect(electron.ipcRenderer).toBeUndefined()
  expect(electron.net.isOnline()).toBe(true)
  expect(electron.net.fetch).toBe(globalThis.fetch)
  const before = calls.length
  await expect(electron.autoUpdater.checkForUpdates()).resolves.toBeNull()
  expect(calls.length).toBe(before)
})

test('an Electron API with no stand-in fails naming itself', async () => {
  const { electron } = await electronWith()
  expect(() => (electron.app as any).getGPUInfo('basic')).toThrow('electron.app.getGPUInfo is not yet implemented in MacShack')
})

test("Electron's process.getSystemVersion is there", async () => {
  await electronWith()
  expect(process.getSystemVersion?.()).toMatch(/^\d+\.\d+/)
})

test('sendInputEvent reaches the page as a macshack:input ipc-event', async () => {
  const { electron, sent } = await electronWith((method) =>
    method === 'screen.size' ? { width: 1024, height: 768 } : null
  )
  const win = new electron.BrowserWindow({})
  const click = { type: 'mouseDown', x: 512, y: 384, button: 'left', clickCount: 1 }
  win.webContents.sendInputEvent(click)
  expect(sent).toContainEqual({ t: 'ipc-event', channel: 'macshack:input', args: [click] })
  expect(win.getBounds()).toEqual({ x: 0, y: 0, width: 1024, height: 768 })
  expect(win.webContents.zoomFactor).toBe(1)
})

test("Heroic's zoom level reaches the host as Electron's zoom factor, from the page's window only", async () => {
  const { electron, calls } = await electronWith()
  const zooms = () => calls.filter((c) => c.method === 'page.zoom')
  const win = new electron.BrowserWindow({})
  // Heroic's 80% on a wide screen: level (0.8 - 1) / 0.2.
  win.webContents.setZoomLevel(-1)
  expect(zooms()).toEqual([{ method: 'page.zoom', params: { factor: 1 / 1.2 } }])
  expect(win.webContents.getZoomFactor()).toBeCloseTo(1 / 1.2)
  win.webContents.setZoomFactor(1.5)
  expect(zooms().at(-1)).toEqual({ method: 'page.zoom', params: { factor: 1.5 } })
  win.webContents.setZoomFactor(Number.NaN)
  expect(zooms()).toHaveLength(2)
  new electron.BrowserWindow({}).webContents.setZoomLevel(2)
  expect(zooms()).toHaveLength(2)
})

// The page zoom Heroic's start-up gives a Zoom setting of `percent` on the stand-in's screen: Heroic's own
// processZoomForScreen (src/backend/main.ts) on getPrimaryDisplay().workAreaSize, then Electron's 1.2 ** level.
function heroicZoomFactor(electron: any, percent: number) {
  const width = electron.screen.getPrimaryDisplay().workAreaSize.width
  const level = width < 1200 ? ((percent / 100) * (width / 1200) - 1) / 0.2 : (percent / 100 - 1) / 0.2
  return 1.2 ** level
}

test('the screen is reported in landscape, so an iPad started in portrait keeps a page zoom of 1', async () => {
  const iPad11Portrait = await electronWith((method) => (method === 'screen.size' ? { width: 834, height: 1210 } : null))
  expect(iPad11Portrait.electron.screen.getPrimaryDisplay().workAreaSize).toEqual({ width: 1210, height: 834 })
  expect(heroicZoomFactor(iPad11Portrait.electron, 100)).toBe(1)
  const iPad13Portrait = await electronWith((method) => (method === 'screen.size' ? { width: 1032, height: 1376 } : null))
  expect(heroicZoomFactor(iPad13Portrait.electron, 100)).toBe(1)
  // An iPhone, held either way, gets the same zoom: its landscape width.
  const phone = { phone: true }
  const portrait = await electronWith((m) => (m === 'screen.size' ? { width: 402, height: 874, ...phone } : null))
  const landscape = await electronWith((m) => (m === 'screen.size' ? { width: 874, height: 402, ...phone } : null))
  expect(heroicZoomFactor(portrait.electron, 80)).toBeCloseTo(0.6836, 4)
  expect(heroicZoomFactor(landscape.electron, 80)).toBeCloseTo(0.6836, 4)
})

// A HOME of its own with Heroic's configStore file holding `config` (none: no file), then the stand-in attached to a
// host whose screen.size answers `screen`; gives the file's content after (HOME is put back after each test, above).
const zoomHomes: string[] = []
afterEach(() => zoomHomes.splice(0).forEach((dir) => fs.rmSync(dir, { recursive: true, force: true })))

async function zoomSettingWith(screen: object, config?: object) {
  process.env.HOME = fs.mkdtempSync(path.join(os.tmpdir(), 'macshack-zoom-'))
  zoomHomes.push(process.env.HOME)
  const file = path.join(process.env.HOME, 'Library', 'Application Support', 'heroic', 'store', 'config.json')
  if (config) {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    fs.writeFileSync(file, JSON.stringify(config))
  }
  await electronWith((method) => (method === 'screen.size' ? screen : null))
  return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : undefined
}

test("an iPhone's Heroic with no Zoom setting starts at 80%, and the user's setting stays", async () => {
  const iPhone = { width: 874, height: 402, phone: true }
  expect(await zoomSettingWith(iPhone)).toEqual({ zoomPercent: 80 })
  expect(await zoomSettingWith(iPhone, { language: 'en' })).toEqual({ language: 'en', zoomPercent: 80 })
  expect(await zoomSettingWith(iPhone, { zoomPercent: 120 })).toEqual({ zoomPercent: 120 })
  expect(await zoomSettingWith(iPhone, { zoomPercent: 100 })).toEqual({ zoomPercent: 100 })
  // An iPad keeps Heroic's 100%: nothing is written.
  expect(await zoomSettingWith({ width: 1376, height: 1032, phone: false })).toBeUndefined()
  expect(await zoomSettingWith({ width: 1376, height: 1032 }, { language: 'en' })).toEqual({ language: 'en' })
  // A configStore that cannot be written (userData read-only) is logged, and Heroic still starts.
  process.env.HOME = fs.mkdtempSync(path.join(os.tmpdir(), 'macshack-zoom-'))
  zoomHomes.push(process.env.HOME)
  const userData = path.join(process.env.HOME, 'Library', 'Application Support', 'heroic')
  fs.mkdirSync(userData, { recursive: true })
  fs.chmodSync(userData, 0o500)
  const { electron } = await electronWith((method) => (method === 'screen.size' ? iPhone : null))
  fs.chmodSync(userData, 0o700)
  expect(electron.app.isReady()).toBe(true)
  expect(vi.mocked(console.error).mock.calls.flat().join(' ')).toContain("the iPhone's first zoom could not be written")
})

test('goBack reaches the page as a macshack:goBack ipc-event', async () => {
  const { electron, sent } = await electronWith()
  const win = new electron.BrowserWindow({})
  expect(win.webContents.canGoBack()).toBe(true)
  win.webContents.goBack()
  expect(sent).toContainEqual({ t: 'ipc-event', channel: 'macshack:goBack', args: [] })
})

test('clearStorageData asks the host to clear its partition', async () => {
  const { electron, calls } = await electronWith()
  const clears = () => calls.filter((c) => c.method === 'session.clear')
  const ses = electron.session.fromPartition('persist:epic')
  await ses.clearStorageData()
  expect(clears()).toEqual([{ method: 'session.clear', params: { partition: 'persist:epic' } }])
  // Heroic's Epic sign-out calls each of these; the host clears all of the partition's web data each time.
  await ses.clearData()
  await ses.clearCache()
  await ses.clearAuthCache()
  await ses.clearHostResolverCache()
  expect(clears()).toHaveLength(4)
  await electron.session.defaultSession.clearStorageData()
  expect(clears()).toHaveLength(4)
})

test("Amazon's sign-out clears persist:amazon and leaves GOG's and Epic's partitions alone", async () => {
  const { electron, calls } = await electronWith()
  const clears = () => calls.filter((c) => c.method === 'session.clear').map((c) => c.params)
  // nile/user.ts logout: the partition's storage, cache and auth cache.
  const ses = electron.session.fromPartition('persist:amazon')
  await ses.clearStorageData()
  await ses.clearCache()
  await ses.clearAuthCache()
  expect(clears()).toEqual(Array(3).fill({ partition: 'persist:amazon' }))
  expect(clears()).not.toContainEqual({ partition: 'persist:gog' })
  expect(clears()).not.toContainEqual({ partition: 'persist:epic' })
})

test('a failed session.clear still resolves', async () => {
  const { electron } = await electronWith(() => {
    throw new Error('no such partition')
  })
  await expect(electron.session.fromPartition('persist:epic').clearStorageData()).resolves.toBeUndefined()
  expect(console.error).toHaveBeenCalledWith('MacShack host call session.clear failed:', 'no such partition')
})
