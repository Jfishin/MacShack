// SPDX-License-Identifier: GPL-3.0-or-later
// The electron stand-in's line to MacShack's host: the channel (../channel.ts) once attached, and `call` for the host
// methods the stand-in uses (heroic-kit/README.md lists them).
import type { Channel } from '../channel'

let channel: Channel | undefined

export function useChannel(attached: Channel) {
  channel = attached
}

// The channel, for the child_process stand-in, which runs the store tools through the host.
export function current(): Channel | undefined {
  return channel
}

export function send(msg: object) {
  channel?.send(msg)
}

export function call<T = unknown>(method: string, params: object = {}): Promise<T> {
  if (!channel) return Promise.reject(new Error(`no MacShack host for ${method}`))
  return channel.request({ t: 'call', method, params })
}

// For a call whose answer Heroic does not need, or can do without: a failure is logged and `fallback` returned. Node
// ends the process on an unhandled rejection, and in MacShack that process is the app.
export function callOr<T>(method: string, params: object, fallback: T): Promise<T> {
  return call<T>(method, params).catch((error) => {
    console.error(`MacShack host call ${method} failed:`, error instanceof Error ? error.message : error)
    return fallback
  })
}
