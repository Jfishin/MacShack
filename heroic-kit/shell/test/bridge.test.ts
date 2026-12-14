// @vitest-environment jsdom
// SPDX-License-Identifier: GPL-3.0-or-later
// Heroic's page side in MacShack's web view, in jsdom: the bridge (bridge/heroic-bridge.js) over a fake
// webkit.messageHandlers.heroic, the <webview> stand-in (webview/webview-element.ts), and the preload's stand-ins for
// electron and electron-store (renderer/). The tests deliver the host's messages as HeroicView.swift would, through
// window.__macshackDeliver.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { beforeAll, beforeEach, expect, test, vi } from 'vitest'

const posted: any[] = []
const w = window as any
let bridgeSource = ''

beforeAll(async () => {
  w.webkit = { messageHandlers: { heroic: { postMessage: (m: unknown) => posted.push(structuredClone(m)) } } }
  // The host injects the bridge as a plain script, before the preload bundle.
  // (jsdom replaces the global URL, so the path is made from the string.)
  const here = path.dirname(fileURLToPath(import.meta.url))
  bridgeSource = fs.readFileSync(path.join(here, '../bridge/heroic-bridge.js'), 'utf8')
  new Function(bridgeSource)()
  await import('../webview/webview-element')
})

beforeEach(() => {
  posted.length = 0
  document.body.innerHTML = ''
})

const deliver = (message: object) => w.__macshackDeliver(message)
// MutationObserver callbacks run as microtasks: one macrotask later the stand-in has seen the DOM change.
const settle = () => new Promise((resolve) => setTimeout(resolve, 0))

async function attachedWebview(attributes: Record<string, string> = {}) {
  const view = document.createElement('webview') as any
  for (const [name, value] of Object.entries(attributes)) view.setAttribute(name, value)
  document.body.append(view)
  await settle()
  const create = posted.find((m) => m.t === 'webview' && m.op === 'create')
  expect(create).toBeDefined()
  posted.length = 0
  return { view, id: create.view as number, create }
}

test('invoke posts ipc-invoke and resolves on ipc-result', async () => {
  const result = w.__macshackIpc.invoke('getHeroicVersion', 'a', undefined)
  expect(posted).toEqual([{ t: 'ipc-invoke', id: expect.any(Number), channel: 'getHeroicVersion', args: ['a'] }])
  deliver({ t: 'ipc-result', id: posted[0].id, ok: true, value: '3.0.0' })
  await expect(result).resolves.toBe('3.0.0')

  const failed = w.__macshackIpc.invoke('nothing')
  deliver({ t: 'ipc-result', id: posted[1].id, ok: false, error: "No handler registered for 'nothing'" })
  await expect(failed).rejects.toThrow("Error invoking remote method 'nothing': No handler registered for 'nothing'")
})

test("a reply meant for the page before a reload does not settle the new page's invoke", async () => {
  const ipc = w.__macshackIpc
  const deliverBefore = w.__macshackDeliver
  // Two page loads a second apart, each with a fresh bridge, as WebKit injects it into each new page.
  const now = Date.now()
  const load = (at: number) => {
    const clock = vi.spyOn(Date, 'now').mockReturnValue(at)
    delete w.__macshackIpc
    new Function(bridgeSource)()
    clock.mockRestore()
  }
  try {
    load(now)
    void w.__macshackIpc.invoke('getLibrary')
    const oldId = posted[0].id
    load(now + 1000)
    let settled: unknown = 'pending'
    const fresh = w.__macshackIpc.invoke('getHeroicVersion')
    fresh.then((v: unknown) => (settled = v), (e: Error) => (settled = e))
    const newId = posted[1].id
    deliver({ t: 'ipc-result', id: oldId, ok: true, value: ['the old library'] })
    await settle()
    expect(settled).toBe('pending')
    deliver({ t: 'ipc-result', id: newId, ok: true, value: '3.0.0' })
    await expect(fresh).resolves.toBe('3.0.0')
  } finally {
    // The other tests' webview stand-in listens on the first bridge.
    w.__macshackIpc = ipc
    w.__macshackDeliver = deliverBefore
  }
})

test('send posts ipc-send', () => {
  w.__macshackIpc.send('frontendReady')
  expect(posted).toEqual([{ t: 'ipc-send', channel: 'frontendReady', args: [] }])
})

test('on() receives ipc-event and the returned function removes it', () => {
  const got: unknown[][] = []
  const off = w.__macshackIpc.on('openScreen', (...args: unknown[]) => got.push(args))
  deliver({ t: 'ipc-event', channel: 'openScreen', args: ['/library', 1] })
  expect(got).toEqual([['/library', 1]])
  off()
  deliver({ t: 'ipc-event', channel: 'openScreen', args: ['/settings'] })
  expect(got).toHaveLength(1)
})

test("the preload's ipcRenderer gives listeners an event first, and removeListener stops them", async () => {
  const { ipcRenderer, contextBridge } = await import('../renderer/electron')
  const got: unknown[][] = []
  const listener = (event: unknown, ...args: unknown[]) => got.push([typeof event, ...args])
  ipcRenderer.on('showDialog', listener)
  deliver({ t: 'ipc-event', channel: 'showDialog', args: ['title'] })
  ipcRenderer.removeListener('showDialog', listener)
  deliver({ t: 'ipc-event', channel: 'showDialog', args: ['again'] })
  expect(got).toEqual([['object', 'title']])

  contextBridge.exposeInMainWorld('macshackTestApi', { a: 1 })
  expect(w.macshackTestApi).toEqual({ a: 1 })
})

test('Tab moves focus to the next focusable element, Shift+Tab to the previous one', () => {
  document.body.innerHTML = '<button id="a">a</button><input id="b"><a id="c" href="#">c</a>'
  const keys: string[] = []
  document.addEventListener('keydown', (e) => keys.push(e.key))
  document.getElementById('a')!.focus()
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyDown', keyCode: 'Tab' }] })
  expect(document.activeElement!.id).toBe('b')
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyDown', keyCode: 'Tab' }] })
  expect(document.activeElement!.id).toBe('c')
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyDown', keyCode: 'Tab', modifiers: ['shift'] }] })
  expect(document.activeElement!.id).toBe('b')
  expect(keys).toEqual(['Tab', 'Tab', 'Tab'])
})

test('ArrowDown reaches the focused element as keydown and keyup, not the ipc listeners', () => {
  document.body.innerHTML = '<input id="field">'
  const field = document.getElementById('field')!
  field.focus()
  const seen: string[] = []
  field.addEventListener('keydown', (e) => seen.push(`down ${e.key} ${e.code} ${e.keyCode}`))
  field.addEventListener('keyup', (e) => seen.push(`up ${e.key}`))
  const heard: unknown[] = []
  w.__macshackIpc.on('macshack:input', (...args: unknown[]) => heard.push(args))
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyDown', keyCode: 'Down' }] })
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyUp', keyCode: 'Down' }] })
  expect(seen).toEqual(['down ArrowDown ArrowDown 40', 'up ArrowDown'])
  expect(heard).toEqual([])
})

test('ArrowDown moves focus to the nearest focusable element below, as Chromium spatial navigation does', () => {
  document.body.innerHTML = '<button id="top">t</button><button id="right">r</button><button id="below">b</button>'
  const at = (id: string, x: number, y: number) =>
    (document.getElementById(id)!.getBoundingClientRect = () =>
      ({ x, y, left: x, top: y, right: x + 100, bottom: y + 40, width: 100, height: 40 }) as DOMRect)
  at('top', 0, 0)
  at('right', 200, 0)
  at('below', 10, 100)
  document.getElementById('top')!.focus()
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyDown', keyCode: 'Down' }] })
  expect(document.activeElement!.id).toBe('below')
})

test('Return clicks the focused button', () => {
  document.body.innerHTML = '<button id="go">go</button>'
  let clicks = 0
  const button = document.getElementById('go')!
  button.addEventListener('click', () => clicks++)
  button.focus()
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyDown', keyCode: 'Return' }] })
  deliver({ t: 'ipc-event', channel: 'macshack:input', args: [{ type: 'keyUp', keyCode: 'Return' }] })
  expect(clicks).toBe(1)
})

test('macshack:goBack goes back in history', async () => {
  history.pushState({}, '', '#one')
  history.pushState({}, '', '#two')
  const popped = new Promise((resolve) => window.addEventListener('popstate', resolve, { once: true }))
  deliver({ t: 'ipc-event', channel: 'macshack:goBack', args: [] })
  await popped
  expect(location.hash).toBe('#one')
})

test('a webview posts create with its src, partition and user agent when attached, and destroy when removed', async () => {
  const { view, id, create } = await attachedWebview({ src: 'https://auth.gog.com/auth', partition: 'persist:gog' })
  expect(create.args[0]).toMatchObject({ src: 'https://auth.gog.com/auth', partition: 'persist:gog' })
  view.remove()
  await settle()
  expect(posted).toContainEqual({ t: 'webview', view: id, op: 'destroy', args: [] })
})

test('webview getURL follows did-navigate', async () => {
  const { view, id } = await attachedWebview({ src: 'https://auth.gog.com/auth' })
  const urls: string[] = []
  view.addEventListener('did-navigate', (e: any) => urls.push(e.url))
  const code = 'https://embed.gog.com/on_login_success?origin=client&code=abc'
  deliver({ t: 'webview-event', view: id, event: 'did-navigate', detail: { url: code, canGoBack: true } })
  expect(view.getURL()).toBe(code)
  expect(view.canGoBack()).toBe(true)
  expect(urls).toEqual([code])
})

test('webview setUserAgent posts op setUserAgent', async () => {
  const { view, id } = await attachedWebview({ src: 'https://www.epicgames.com/id/login?responseType=code' })
  const epic = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) EpicGamesLauncher'
  view.setUserAgent(epic)
  expect(posted).toEqual([{ t: 'webview', view: id, op: 'setUserAgent', args: [epic] }])
  expect(view.getUserAgent()).toBe(epic)
})

test('a createWebView event loads in the same view', async () => {
  const { id } = await attachedWebview({ src: 'https://www.gog.com', allowpopups: 'true' })
  deliver({ t: 'webview-event', view: id, event: 'new-window', detail: { url: 'https://www.gog.com/en/game/deaths_door' } })
  expect(posted).toEqual([{ t: 'webview', view: id, op: 'loadURL', args: ['https://www.gog.com/en/game/deaths_door'] }])
  expect(document.querySelectorAll('webview')).toHaveLength(1)
})

test('executeJavaScript resolves with the host result', async () => {
  const { view, id } = await attachedWebview({ src: 'https://www.gog.com' })
  const result = view.executeJavaScript('document.title')
  const op = posted.find((m) => m.op === 'executeJavaScript')
  expect(op.args[1]).toBe('document.title')
  deliver({ t: 'webview-event', view: id, event: 'js-result', detail: { id: op.args[0], ok: true, value: 'GOG' } })
  await expect(result).resolves.toBe('GOG')
})

test('electron-store reads and writes its JSON file through the host, by dot path', async () => {
  const files = new Map<string, string>()
  const requests: string[] = []
  // A synchronous XMLHttpRequest stand-in for the host's heroic-app:// store requests.
  class FakeXHR {
    status = 0
    responseText = ''
    method = ''
    url = ''
    open(method: string, url: string, async: boolean) {
      expect(async).toBe(false)
      this.method = method
      this.url = url
    }
    send(body?: string) {
      requests.push(`${this.method} ${this.url}`)
      if (this.method === 'PUT') {
        files.set(this.url, body!)
        this.status = 200
      } else if (files.has(this.url)) {
        this.status = 200
        this.responseText = files.get(this.url)!
      } else this.status = 404
    }
  }
  const real = w.XMLHttpRequest
  w.XMLHttpRequest = FakeXHR
  try {
    const { default: Store } = await import('../renderer/store')
    const store = new Store({ cwd: 'store_cache', name: 'gog_library' })
    expect(store.get('games', [])).toEqual([])
    store.set('games', [{ app_name: '1' }])
    store.set('__timestamp.games', 'now')
    expect(store.has('games')).toBe(true)
    expect(store.get('__timestamp.games')).toBe('now')
    const file = '/__macshack/store/store_cache/gog_library.json'
    expect(JSON.parse(files.get(file)!)).toEqual({ games: [{ app_name: '1' }], __timestamp: { games: 'now' } })
    store.delete('games')
    expect(store.has('games')).toBe(false)
    expect(new Store({ cwd: 'store' }).get('x', 1)).toBe(1)
    expect(requests).toContain('GET /__macshack/store/store/config.json')
  } finally {
    w.XMLHttpRequest = real
  }
})
