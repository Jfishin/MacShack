// SPDX-License-Identifier: GPL-3.0-or-later
// Electron's <webview> tag in MacShack's web view, where Heroic shows store pages and its sign-in pages (its
// screens/WebView). WebKit has no such element, so the host (host/HeroicView.swift) shows a native web view of its own
// at the element's place on screen, and this stand-in gives the element the part of Electron's WebviewTag API Heroic
// uses. It is in MacShack's preload bundle (vite.preload.ts), which runs before Heroic's page script, so React's
// <webview> already has its methods when Heroic's ref sees it.
//
// To the host, through the bridge (bridge/heroic-bridge.js), {t: 'webview', view, op, args}:
//   create [{src, partition, useragent, rect}]   the element is in the document
//   rect [{x, y, width, height, visible}]         where it is, in CSS pixels of the page; visible is false when it is
//                                                 hidden, empty, or covered at its centre (by Heroic's dialogs)
//   loadURL [url], reload, stop, goBack, goForward, setUserAgent [ua], executeJavaScript [id, code], focus
//   destroy                                       the element left the document
// From the host, {t: 'webview-event', view, event, detail}: the event is dispatched on the element as Electron's DOM
// event of that name with detail's fields (did-navigate {url}, will-navigate {url}, did-start-navigation {url,
// isMainFrame}, did-fail-load {errorCode, errorDescription, validatedURL, isMainFrame}, dom-ready, ...). Any event's
// detail may carry canGoBack and canGoForward. Two are the host's own: new-window {url} (a pop-up, which loads in the
// same view, as Heroic's allowpopups store pages expect) and js-result {id, ok, value, error}.
//
// The preload attribute is ignored (Heroic's webview preload drives the store page with a controller; the native view
// gets no preload), and so is send(), which only talks to it.
import { bridge } from '../renderer/ipc'

interface State {
  view: number
  attached: boolean
  url: string
  userAgent: string
  canGoBack: boolean
  canGoForward: boolean
  title: string
  loading: boolean
  lastRect: string
  resize?: ResizeObserver
}

interface Pending {
  resolve(value: unknown): void
  reject(error: Error): void
}

const states = new WeakMap<Element, State>()
const byView = new Map<number, Element>()
const scripts = new Map<number, Pending>()
let nextView = 1
let nextScript = 1
let timer: ReturnType<typeof setInterval> | undefined

function state(element: Element): State {
  const s = states.get(element)
  if (!s) throw new Error('not a webview')
  return s
}

function post(element: Element, op: string, args: unknown[] = []) {
  const s = state(element)
  if (s.attached) bridge().post({ t: 'webview', view: s.view, op, args })
}

const methods = {
  getURL(this: Element) {
    return state(this).url
  },
  getTitle(this: Element) {
    return state(this).title
  },
  isLoading(this: Element) {
    return state(this).loading
  },
  loadURL(this: Element, url: string) {
    const s = state(this)
    // Before the element is in the document, the URL waits for create, as src does.
    if (!s.attached) this.setAttribute('src', url)
    else post(this, 'loadURL', [url])
    return Promise.resolve()
  },
  reload(this: Element) {
    post(this, 'reload')
  },
  reloadIgnoringCache(this: Element) {
    post(this, 'reload')
  },
  stop(this: Element) {
    post(this, 'stop')
  },
  goBack(this: Element) {
    post(this, 'goBack')
  },
  goForward(this: Element) {
    post(this, 'goForward')
  },
  canGoBack(this: Element) {
    return state(this).canGoBack
  },
  canGoForward(this: Element) {
    return state(this).canGoForward
  },
  setUserAgent(this: Element, userAgent: string) {
    state(this).userAgent = userAgent
    post(this, 'setUserAgent', [userAgent])
  },
  getUserAgent(this: Element) {
    return state(this).userAgent
  },
  executeJavaScript(this: Element, code: string) {
    const s = state(this)
    // Electron's own refusal.
    if (!s.attached) return Promise.reject(new Error('The WebView must be attached to the DOM and the dom-ready event emitted before this method can be called.'))
    const id = nextScript++
    return new Promise((resolve, reject) => {
      scripts.set(id, { resolve, reject })
      post(this, 'executeJavaScript', [id, code])
    })
  },
  focus(this: Element) {
    post(this, 'focus')
  },
  send() {},
  getWebContentsId() {
    return 0
  }
}

// Gives an element the WebviewTag methods; the element itself stays WebKit's own (an HTMLUnknownElement), because a
// custom element's name needs a hyphen and <webview> has none.
function upgrade(element: Element) {
  if (states.has(element)) return
  const s: State = {
    view: nextView++,
    attached: false,
    url: '',
    userAgent: element.getAttribute('useragent') ?? '',
    canGoBack: false,
    canGoForward: false,
    title: '',
    loading: false,
    lastRect: ''
  }
  states.set(element, s)
  for (const [name, method] of Object.entries(methods))
    Object.defineProperty(element, name, { value: method, configurable: true, writable: true })
  attributes.observe(element, { attributes: true, attributeOldValue: true, attributeFilter: ['src', 'useragent'] })
}

function rect(element: Element) {
  const r = element.getBoundingClientRect()
  const x = Math.round(r.left)
  const y = Math.round(r.top)
  const width = Math.round(r.width)
  const height = Math.round(r.height)
  let visible = width > 0 && height > 0 && getComputedStyle(element).visibility !== 'hidden'
  if (visible && typeof document.elementFromPoint === 'function' && getComputedStyle(element).pointerEvents !== 'none') {
    const hit = document.elementFromPoint(x + width / 2, y + height / 2)
    // The native view is drawn over the whole page, so it steps aside for anything Heroic shows over the element.
    if (hit && hit !== element && !element.contains(hit)) visible = false
  }
  return { x, y, width, height, visible }
}

function sendRect(element: Element) {
  const s = states.get(element)
  if (!s?.attached) return
  const r = rect(element)
  const key = JSON.stringify(r)
  if (key === s.lastRect) return
  s.lastRect = key
  post(element, 'rect', [r])
}

// A ResizeObserver sees size changes; a move (the sidebar dragged, a page scrolled) or a dialog over the element does
// not resize it, so every attached element is also checked four times a second.
function watch() {
  if (timer === undefined && byView.size) timer = setInterval(() => byView.forEach(sendRect), 250)
  if (timer !== undefined && !byView.size) {
    clearInterval(timer)
    timer = undefined
  }
}

function attach(element: Element) {
  upgrade(element)
  const s = state(element)
  if (s.attached) return
  s.attached = true
  byView.set(s.view, element)
  const r = rect(element)
  s.lastRect = JSON.stringify(r)
  bridge().post({
    t: 'webview',
    view: s.view,
    op: 'create',
    args: [{ src: element.getAttribute('src') ?? '', partition: element.getAttribute('partition') ?? '', useragent: s.userAgent, rect: r }]
  })
  if (typeof ResizeObserver === 'function') {
    s.resize = new ResizeObserver(() => sendRect(element))
    s.resize.observe(element)
  }
  watch()
}

function detach(element: Element) {
  const s = states.get(element)
  if (!s?.attached) return
  post(element, 'destroy')
  s.attached = false
  s.resize?.disconnect()
  byView.delete(s.view)
  watch()
}

function webviewsIn(node: Node): Element[] {
  if (!(node instanceof Element)) return []
  return [...(node.localName === 'webview' ? [node] : []), ...node.querySelectorAll('webview')]
}

// src set later navigates, as in Electron; partition counts only at create.
const attributes = new MutationObserver((records) => {
  for (const record of records) {
    const element = record.target as Element
    const s = states.get(element)
    if (!s) continue
    const value = element.getAttribute(record.attributeName!) ?? ''
    if (record.attributeName === 'useragent') methods.setUserAgent.call(element, value)
    else if (record.attributeName === 'src' && s.attached && value && value !== record.oldValue) post(element, 'loadURL', [value])
  }
})

const tree = new MutationObserver((records) => {
  for (const record of records) {
    for (const node of record.removedNodes) for (const element of webviewsIn(node)) if (!element.isConnected) detach(element)
    for (const node of record.addedNodes) for (const element of webviewsIn(node)) if (element.isConnected) attach(element)
  }
})

function deliver(message: { view: number; event: string; detail?: Record<string, unknown> }) {
  const detail = message.detail ?? {}
  if (message.event === 'js-result') {
    const pending = scripts.get(detail.id as number)
    if (!pending) return
    scripts.delete(detail.id as number)
    if (detail.ok) pending.resolve(detail.value)
    else pending.reject(new Error(String(detail.error ?? 'executeJavaScript failed')))
    return
  }
  const element = byView.get(message.view)
  if (!element) return
  const s = state(element)
  if (typeof detail.canGoBack === 'boolean') s.canGoBack = detail.canGoBack
  if (typeof detail.canGoForward === 'boolean') s.canGoForward = detail.canGoForward
  switch (message.event) {
    case 'new-window':
      if (typeof detail.url === 'string' && detail.url) post(element, 'loadURL', [detail.url])
      return
    case 'did-navigate':
    case 'did-navigate-in-page':
      if (typeof detail.url === 'string') s.url = detail.url
      break
    case 'page-title-updated':
      if (typeof detail.title === 'string') s.title = detail.title
      break
    case 'did-start-loading':
      s.loading = true
      break
    case 'did-stop-loading':
      s.loading = false
      break
  }
  const event = new Event(message.event)
  const { canGoBack: _back, canGoForward: _forward, ...fields } = detail
  Object.assign(event, fields)
  element.dispatchEvent(event)
}

// React makes its elements with document.createElement, so a <webview> gets its methods the moment it exists, before
// Heroic's ref callback runs; the tree observer catches any other way in (innerHTML, the parser).
const createElement = Document.prototype.createElement
Document.prototype.createElement = function (this: Document, tagName: string, options?: ElementCreationOptions) {
  const element = createElement.call(this, tagName, options)
  if (element.localName === 'webview') upgrade(element)
  return element
} as typeof Document.prototype.createElement

tree.observe(document, { childList: true, subtree: true })
bridge().onHost('webview-event', deliver)
