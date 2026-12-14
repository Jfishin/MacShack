// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's stand-in for `electron-store` in Heroic's preload (vite.preload.ts routes the name here). Heroic's page
// keeps settings and library caches in electron-store files, read and written synchronously from its preload, and
// shared with the backend, which writes the same files. The web view has no file system, so each read and write is a
// synchronous request for heroic-app://app/__macshack/store/<cwd>/<name>.json, which the host answers from Heroic's
// userData folder (<HOME>/Library/Application Support/heroic, as the backend's electron stand-in names it). Like
// electron-store, every read reads the file, so the backend's writes are seen at once. Keys are electron-store's dot
// paths (dot-prop: "a.b" is b in a, "a\.b" the key "a.b").

interface Options {
  cwd?: string
  name?: string
  fileExtension?: string
  defaults?: Record<string, unknown>
  clearInvalidConfig?: boolean
}

type Data = Record<string, unknown>

const base = '/__macshack/store/'
const disallowed = new Set(['__proto__', 'prototype', 'constructor'])

function segments(key: string): string[] {
  const parts: string[] = []
  let part = ''
  for (let i = 0; i < key.length; i++) {
    if (key[i] === '\\' && key[i + 1] === '.') {
      part += '.'
      i++
    } else if (key[i] === '.') {
      parts.push(part)
      part = ''
    } else part += key[i]
  }
  parts.push(part)
  // dot-prop refuses the whole path if any part could reach an object's prototype.
  return parts.some((p) => disallowed.has(p)) ? [] : parts
}

const isObject = (value: unknown): value is Data => typeof value === 'object' && value !== null

function request(method: 'GET' | 'PUT', file: string, body?: string) {
  const xhr = new XMLHttpRequest()
  xhr.open(method, base + file.split('/').map(encodeURIComponent).join('/'), false)
  xhr.send(body ?? null)
  return { status: xhr.status, text: xhr.responseText }
}

export default class Store {
  // The file, relative to Heroic's userData folder.
  readonly file: string
  private readonly clearInvalid: boolean

  constructor(options: Options = {}) {
    const cwd = options.cwd ?? ''
    if (cwd.startsWith('/') || cwd.split('/').includes('..'))
      throw new Error(`electron-store in MacShack keeps files in Heroic's own folder, not ${cwd}`)
    this.file = [cwd, `${options.name ?? 'config'}.${options.fileExtension ?? 'json'}`].filter(Boolean).join('/')
    this.clearInvalid = options.clearInvalidConfig ?? false
    if (options.defaults) {
      const data = this.store
      const merged = { ...options.defaults, ...data }
      if (JSON.stringify(merged) !== JSON.stringify(data)) this.store = merged
    }
  }

  get store(): Data {
    const { status, text } = request('GET', this.file)
    if (status === 404 || (status === 200 && text === '')) return {}
    if (status !== 200) throw new Error(`electron-store could not read ${this.file} (${status})`)
    try {
      const data = JSON.parse(text)
      return isObject(data) ? data : {}
    } catch (error) {
      // electron-store throws on a damaged file unless asked to start over, which it then does.
      if (!this.clearInvalid) throw error
      return {}
    }
  }

  set store(data: Data) {
    const { status } = request('PUT', this.file, JSON.stringify(data, undefined, '\t'))
    if (status !== 200) throw new Error(`electron-store could not write ${this.file} (${status})`)
  }

  get size() {
    return Object.keys(this.store).length
  }

  get(key: string, defaultValue?: unknown): unknown {
    const parts = segments(key)
    if (!parts.length) return defaultValue
    let value: unknown = this.store
    for (const part of parts) {
      if (!isObject(value) || !(part in value)) return defaultValue
      value = value[part]
    }
    return value === undefined ? defaultValue : value
  }

  set(key: string | Data, value?: unknown) {
    if (typeof key !== 'object' && value === undefined) throw new TypeError('Use `delete()` to clear values')
    const data = this.store
    const entries = typeof key === 'object' ? Object.entries(key) : [[key, value] as const]
    for (const [k, v] of entries) {
      const parts = segments(k)
      if (!parts.length) continue
      let at: Data = data
      for (const part of parts.slice(0, -1)) {
        if (!isObject(at[part])) at[part] = {}
        at = at[part] as Data
      }
      at[parts[parts.length - 1]] = v
    }
    this.store = data
  }

  has(key: string) {
    const parts = segments(key)
    if (!parts.length) return false
    let value: unknown = this.store
    for (const part of parts) {
      if (!isObject(value) || !(part in value)) return false
      value = value[part]
    }
    return true
  }

  delete(key: string) {
    const parts = segments(key)
    if (!parts.length) return
    const data = this.store
    let at: unknown = data
    for (const part of parts.slice(0, -1)) {
      if (!isObject(at)) return
      at = at[part]
    }
    if (!isObject(at) || !(parts[parts.length - 1] in at)) return
    delete at[parts[parts.length - 1]]
    this.store = data
  }

  clear() {
    this.store = {}
  }
}
