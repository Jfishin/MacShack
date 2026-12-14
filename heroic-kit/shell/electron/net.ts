// SPDX-License-Identifier: GPL-3.0-or-later
// electron.protocol, net and session for Heroic on MacShack.
// protocol: the host's web view sends each request for a scheme Heroic handles (imagecache:, heroic:) as a `protocol`
// message; the handler's Response goes back as `response` {id, status, headers, body (base64)}.
// net: the kit's fetch (../fetch.ts: Node's own unless WebAssembly is missing), and always online (Heroic's online
// monitor then checks the store servers itself).
// session: sign-in pages and their cookies live in the host's web views (one per partition). A partition's clear calls
// ask the host to empty that web view's data (`session.clear`), so signing out of Epic or GOG also signs the store's
// page out; the other cookie, cache and permission calls resolve and do nothing here, and session.fetch is the same
// fetch, without those cookies.
import type { Channel, Message } from '../channel'
import { kitFetch } from '../fetch'
import { callOr } from './host'
import { partial } from './standIn'

type SchemeHandler = (request: Request) => Response | Promise<Response>
const schemes = new Map<string, SchemeHandler>()

export const protocol = partial('electron.protocol', {
  handle(scheme: string, handler: SchemeHandler) {
    schemes.set(scheme, handler)
  }
})

export function listenProtocol(channel: Channel) {
  channel.on('protocol', async ({ id, scheme, url, method, headers }: Message) => {
    const reply = (status: number, headers: Record<string, string>, body: Buffer) =>
      channel.send({ t: 'response', id, status, headers, body: body.toString('base64') })
    const text = { 'content-type': 'text/plain; charset=utf-8' }
    const handler = schemes.get(scheme)
    if (!handler) return reply(404, text, Buffer.from(`no handler for ${scheme}:`))
    try {
      const response = await handler(new Request(url, { method: method ?? 'GET', headers: headers ?? {} }))
      reply(response.status, Object.fromEntries(response.headers), Buffer.from(await response.arrayBuffer()))
    } catch (error) {
      reply(500, text, Buffer.from(String(error)))
    }
  })
}

export const net = partial('electron.net', {
  fetch: kitFetch,
  isOnline: () => true,
  online: true
})

const resolved = () => Promise.resolve()

function makeSession(name: string, partition?: string) {
  // Heroic signs out whether or not the host could clear the page, so a host error is only logged.
  const clear = partition ? () => callOr('session.clear', { partition }, undefined) : resolved
  return partial(name, {
    cookies: partial(`${name}.cookies`, { get: () => Promise.resolve([]), set: resolved }),
    webRequest: partial(`${name}.webRequest`, { onBeforeSendHeaders() {} }),
    clearStorageData: clear,
    clearCache: clear,
    clearAuthCache: clear,
    clearHostResolverCache: resolved,
    clearData: clear,
    setPermissionRequestHandler() {},
    setPermissionCheckHandler() {},
    fetch: kitFetch
  })
}

const partitions = new Map<string, ReturnType<typeof makeSession>>()
const defaultSession = makeSession('electron.session.defaultSession')

export const session = partial('electron.session', {
  defaultSession,
  fromPartition(partition: string) {
    let found = partitions.get(partition)
    if (!found) partitions.set(partition, (found = makeSession(`electron.session.fromPartition(${partition})`, partition)))
    return found
  }
})
