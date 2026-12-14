// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's IPC bridge for Heroic's page. MacShack's host (host/HeroicView.swift) injects this script at document
// start, before Heroic's own preload (built for MacShack by vite.preload.ts), in place of Electron's IPC between the
// page and Heroic's backend. The page posts to the host's script message handler `heroic`; the host forwards
// ipc-invoke and ipc-send to Node over the channel (heroic-kit/README.md) and answers by calling
// window.__macshackDeliver(message) with Node's ipc-result and ipc-event messages, and with its own webview-event
// messages for the <webview> stand-in (webview/webview-element.ts).
//
// window.__macshackIpc:
//   send(channel, ...args)              ipc-send
//   invoke(channel, ...args)            ipc-invoke; a Promise settled by the matching ipc-result
//   on(channel, listener)               ipc-event listener(...args); returns the function that removes it
//   post(message)                       any other message to the host (the <webview> stand-in's)
//   onHost(t, listener)                 the host's own messages of type t; returns the function that removes it
//
// Two reserved ipc-event channels carry Heroic's controller navigation, which Electron would feed to Chromium as real
// input (webContents.sendInputEvent, webContents.goBack): macshack:input and macshack:goBack. They become DOM events
// here and never reach the page's ipc listeners.
;(function () {
  'use strict'
  if (window.__macshackIpc) return

  function post(message) {
    window.webkit.messageHandlers.heroic.postMessage(message)
  }

  // Values cross to Node as JSON, as the channel carries them. Trailing undefined arguments are dropped first, so a
  // handler sees them missing (its default parameters apply) rather than null.
  function plain(args) {
    let n = args.length
    while (n > 0 && args[n - 1] === undefined) n--
    return JSON.parse(JSON.stringify(args.slice(0, n)))
  }

  function listen(map, key, listener) {
    let set = map.get(key)
    if (!set) map.set(key, (set = new Set()))
    // A listener added twice is called twice and removed once per call, as with Electron's emitter.
    const entry = { listener }
    set.add(entry)
    return function () {
      set.delete(entry)
    }
  }

  // One listener's exception must not keep the message from the others.
  function call(map, key, args) {
    const set = map.get(key)
    if (!set) return
    for (const entry of [...set]) {
      try {
        entry.listener(...args)
      } catch (error) {
        console.error(error)
      }
    }
  }

  // Each page load numbers its invokes from a new start: the clock (in 1024ths of a millisecond, wrapping every 24
  // days) and a random part. Heroic reloads its page (after a logout, on an error), and a reply still on its way to the
  // page before the reload must not settle the new page's invoke with the same id. Ids stay well inside a JSON
  // number's exact integers, which the host and Node pass through unchanged.
  let nextId = (Date.now() % 2 ** 31) * 1024 + Math.floor(Math.random() * 1024) + 1
  const pending = new Map()
  const listeners = new Map()
  const hostListeners = new Map()

  window.__macshackIpc = {
    send(channel, ...args) {
      post({ t: 'ipc-send', channel, args: plain(args) })
    },
    invoke(channel, ...args) {
      return new Promise(function (resolve, reject) {
        const id = nextId++
        pending.set(id, { channel, resolve, reject })
        try {
          post({ t: 'ipc-invoke', id, channel, args: plain(args) })
        } catch (error) {
          pending.delete(id)
          reject(error)
        }
      })
    },
    on(channel, listener) {
      return listen(listeners, channel, listener)
    },
    post(message) {
      post(message)
    },
    onHost(t, listener) {
      return listen(hostListeners, t, listener)
    }
  }

  window.__macshackDeliver = function (message) {
    if (!message || typeof message !== 'object') return
    if (message.t === 'ipc-result') {
      const waiting = pending.get(message.id)
      if (!waiting) return
      pending.delete(message.id)
      if (message.ok) waiting.resolve(message.value)
      // Electron's wording, which Heroic's error handling sees.
      else waiting.reject(new Error(`Error invoking remote method '${waiting.channel}': ${message.error}`))
    } else if (message.t === 'ipc-event') {
      const args = Array.isArray(message.args) ? message.args : []
      if (message.channel === 'macshack:input') input(args[0])
      else if (message.channel === 'macshack:goBack') history.back()
      else call(listeners, message.channel, args)
    } else {
      call(hostListeners, message.t, [message])
    }
  }

  // Heroic's controller navigation. Electron's input events go to Chromium as if typed, with the browser's default
  // actions; a script's synthetic event has none, so the ones Heroic relies on are done here when the page does not
  // prevent them: Tab moves focus, Return activates a button or link, the arrow keys move focus as Chromium's spatial
  // navigation does (Heroic turns it on with --enable-spatial-navigation), PageUp and PageDown scroll.

  // Electron's key names (its accelerator names) to the DOM's key, code and legacy keyCode.
  const keys = {
    Tab: ['Tab', 'Tab', 9],
    Return: ['Enter', 'Enter', 13],
    Enter: ['Enter', 'Enter', 13],
    Esc: ['Escape', 'Escape', 27],
    Escape: ['Escape', 'Escape', 27],
    Space: [' ', 'Space', 32],
    PageUp: ['PageUp', 'PageUp', 33],
    PageDown: ['PageDown', 'PageDown', 34],
    Left: ['ArrowLeft', 'ArrowLeft', 37],
    Up: ['ArrowUp', 'ArrowUp', 38],
    Right: ['ArrowRight', 'ArrowRight', 39],
    Down: ['ArrowDown', 'ArrowDown', 40]
  }

  function input(event) {
    if (!event || typeof event !== 'object') return
    switch (event.type) {
      case 'keyDown':
      case 'keyUp':
        return key(event)
      case 'mouseDown':
      case 'mouseUp':
        return mouse(event)
      case 'mouseWheel':
        return wheel(event)
    }
  }

  function key(event) {
    const [name, code, keyCode] = keys[event.keyCode] || [String(event.keyCode), String(event.keyCode), 0]
    const modifiers = Array.isArray(event.modifiers) ? event.modifiers : []
    const target = document.activeElement || document.body
    if (!target) return
    const dom = new KeyboardEvent(event.type === 'keyDown' ? 'keydown' : 'keyup', {
      key: name,
      code,
      bubbles: true,
      cancelable: true,
      composed: true,
      shiftKey: modifiers.includes('shift'),
      ctrlKey: modifiers.includes('control') || modifiers.includes('ctrl'),
      altKey: modifiers.includes('alt'),
      metaKey: modifiers.includes('meta') || modifiers.includes('cmd') || modifiers.includes('command')
    })
    // keyCode and which are read-only and not settable from the event's init in WebKit.
    Object.defineProperty(dom, 'keyCode', { get: () => keyCode })
    Object.defineProperty(dom, 'which', { get: () => keyCode })
    if (!target.dispatchEvent(dom) || event.type !== 'keyDown') return
    if (name === 'Tab') moveFocus(dom.shiftKey ? -1 : 1)
    else if (name === 'Enter') activate(target)
    else if (name.startsWith('Arrow')) navigate(name.slice(5).toLowerCase(), target)
    else if (name === 'PageUp' || name === 'PageDown') page(target, name === 'PageUp' ? -1 : 1)
  }

  const focusableSelector =
    'a[href], area[href], button:not([disabled]), input:not([disabled]):not([type="hidden"]), select:not([disabled]), ' +
    'textarea:not([disabled]), iframe, summary, [contenteditable=""], [contenteditable="true"], [tabindex]'

  function visible(element) {
    return typeof element.checkVisibility === 'function' ? element.checkVisibility({ visibilityProperty: true }) : true
  }

  // In document order, as Tab visits them (positive tabindex orders are rare in Heroic and are not honoured).
  function tabbable() {
    return [...document.querySelectorAll(focusableSelector)].filter(function (element) {
      return element.tabIndex >= 0 && !element.closest('[inert]') && visible(element)
    })
  }

  function moveFocus(step) {
    const list = tabbable()
    if (!list.length) return
    const at = list.indexOf(document.activeElement)
    const next = at < 0 ? (step > 0 ? 0 : list.length - 1) : (at + step + list.length) % list.length
    list[next].focus()
  }

  function activate(target) {
    if (target.matches('a[href], area[href], button, input[type="submit"], input[type="button"], input[type="reset"], input[type="image"], summary'))
      target.click()
  }

  function box(element) {
    const r = element.getBoundingClientRect()
    return { left: r.left, top: r.top, right: r.left + r.width, bottom: r.top + r.height, width: r.width, height: r.height }
  }

  // Chromium's spatial navigation, simplified: the focusable element nearest in the direction pressed, measured from
  // the focused element's edge, with sideways distance counting double; from the page itself or from a container
  // (Heroic focuses #app to start), the nearest inside it from its leading edge. With nothing there it scrolls, as
  // Chromium does.
  function navigate(direction, from) {
    const all = tabbable().filter(function (element) {
      return element !== from
    })
    const inside = all.filter(function (element) {
      return from.contains(element)
    })
    const container = from === document.body || from === document.documentElement || inside.length > 0
    const candidates = container ? inside : all
    const start = box(from)
    let best = null
    let bestScore = Infinity
    for (const element of candidates) {
      const r = box(element)
      if (r.width === 0 && r.height === 0) continue
      let gap, side
      const middleX = (r.left + r.right) / 2 - (start.left + start.right) / 2
      const middleY = (r.top + r.bottom) / 2 - (start.top + start.bottom) / 2
      switch (direction) {
        case 'down':
          gap = container ? r.top - start.top : r.top - start.bottom
          side = Math.abs(middleX)
          break
        case 'up':
          gap = container ? start.bottom - r.bottom : start.top - r.bottom
          side = Math.abs(middleX)
          break
        case 'right':
          gap = container ? r.left - start.left : r.left - start.right
          side = Math.abs(middleY)
          break
        case 'left':
          gap = container ? start.right - r.right : start.left - r.right
          side = Math.abs(middleY)
          break
      }
      // Overlapping by a pixel or two still counts as beside.
      if (gap < -2) continue
      const score = Math.max(gap, 0) + 2 * side
      if (score < bestScore) {
        bestScore = score
        best = element
      }
    }
    if (best) {
      best.focus()
      if (typeof best.scrollIntoView === 'function') best.scrollIntoView({ block: 'nearest', inline: 'nearest' })
      return
    }
    const step = 0.4 * (direction === 'up' || direction === 'down' ? innerHeight : innerWidth)
    const element = scroller(from)
    if (typeof element.scrollBy === 'function') element.scrollBy({
      top: direction === 'down' ? step : direction === 'up' ? -step : 0,
      left: direction === 'right' ? step : direction === 'left' ? -step : 0
    })
  }

  // The nearest ancestor that scrolls, else the page.
  function scroller(element) {
    for (let e = element; e && e !== document.body && e !== document.documentElement; e = e.parentElement) {
      const style = getComputedStyle(e)
      const scrolls = /(auto|scroll|overlay)/
      if ((scrolls.test(style.overflowY) && e.scrollHeight > e.clientHeight) || (scrolls.test(style.overflowX) && e.scrollWidth > e.clientWidth))
        return e
    }
    return document.scrollingElement || document.documentElement
  }

  function page(target, direction) {
    const element = scroller(target)
    const height = element === document.scrollingElement || element === document.documentElement ? innerHeight : element.clientHeight
    element.scrollBy({ top: direction * 0.875 * height })
  }

  function at(event) {
    const x = Number(event.x) || 0
    const y = Number(event.y) || 0
    return { x, y, element: (typeof document.elementFromPoint === 'function' && document.elementFromPoint(x, y)) || document.body }
  }

  // Heroic sends only right clicks (its controller's context-menu button): mousedown, mouseup, then contextmenu, which
  // opens Heroic's own context menus.
  function mouse(event) {
    if (event.button !== 'right') return
    const { x, y, element } = at(event)
    const init = { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, button: 2, buttons: event.type === 'mouseDown' ? 2 : 0 }
    element.dispatchEvent(new MouseEvent(event.type === 'mouseDown' ? 'mousedown' : 'mouseup', init))
    if (event.type === 'mouseUp') element.dispatchEvent(new MouseEvent('contextmenu', init))
  }

  // Electron's wheel delta is positive for scrolling up.
  function wheel(event) {
    const { element } = at(event)
    scroller(element).scrollBy({ top: -(Number(event.deltaY) || 0), left: -(Number(event.deltaX) || 0) })
  }
})()
