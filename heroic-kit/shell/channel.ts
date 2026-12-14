// SPDX-License-Identifier: GPL-3.0-or-later
// The one channel between Heroic's backend on MacShack's in-process Node and MacShack's host: JSON, one object per
// line, over a socketpair whose Node end is the fd in MACSHACK_CHANNEL_FD. Every message has a type `t`; a request
// carries a numeric `id` unique to its sender, and its reply carries the same id. The message types and their fields
// are in heroic-kit/README.md. JSON.stringify escapes newlines inside strings, so a newline always ends a message.
import net from 'node:net'
import type { Readable, Writable } from 'node:stream'
import { StringDecoder } from 'node:string_decoder'

export type Message = { t: string; [field: string]: any }

export interface Channel {
  // Sends msg with a new id and resolves with the value of the host's `result` for that id (rejects on ok:false, and
  // when the channel closes first).
  request(msg: object): Promise<any>
  // Writes msg; false when the channel has closed and the message went nowhere.
  send(msg: object): boolean
  // Every message of type t that is not the result of a request.
  on(t: string, handler: (msg: Message) => void): void
  // Called once when the channel ends. Kept apart from on(), so no message from the host can pose as the end.
  onClose(handler: () => void): void
  // A new id from the same numbering as request's, for messages whose replies are not one result (spawn).
  nextId(): number
}

export function connect(fd: number): Channel {
  const socket = new net.Socket({ fd, readable: true, writable: true })
  return fromStreams(socket, socket)
}

export function fromStreams(input: Readable, output: Writable): Channel {
  const handlers = new Map<string, ((msg: Message) => void)[]>()
  const closeHandlers: (() => void)[] = []
  const pending = new Map<number, { resolve(value: any): void; reject(error: Error): void }>()
  const decoder = new StringDecoder('utf8')
  // The pieces of the line not yet ended by a newline. Only each new chunk is searched for a newline: gogdl and
  // legendary print multi-megabyte JSON lines, and joining and rescanning the whole partial line on every chunk would
  // make reading one quadratic.
  let partial: string[] = []
  let lastId = 0
  let closed = false

  function deliver(msg: Message) {
    for (const handler of handlers.get(msg.t) ?? []) {
      // One handler's bug must not drop the messages after it.
      try {
        handler(msg)
      } catch (error) {
        console.error(`MacShack channel: the ${msg.t} handler threw:`, error)
      }
    }
  }

  function receive(line: string) {
    if (!line.trim()) return
    let msg: Message
    try {
      msg = JSON.parse(line)
    } catch {
      console.error(`MacShack channel: not a JSON message: ${line.slice(0, 200)}`)
      return
    }
    // Valid JSON that is not a message object (null, 42, an array) must not throw out of the reader.
    if (msg === null || typeof msg !== 'object' || Array.isArray(msg) || typeof msg.t !== 'string') {
      console.error(`MacShack channel: not a message: ${line.slice(0, 200)}`)
      return
    }
    const waiting = msg.t === 'result' ? pending.get(msg.id) : undefined
    if (!waiting) return deliver(msg)
    pending.delete(msg.id)
    if (msg.ok) waiting.resolve(msg.value)
    else waiting.reject(new Error(String(msg.error ?? 'the host call failed')))
  }

  function close() {
    if (closed) return
    closed = true
    receive(partial.join('') + decoder.end())
    partial = []
    // A reply that will never come must not leave its caller waiting forever.
    for (const waiting of pending.values()) waiting.reject(new Error('the MacShack host channel closed'))
    pending.clear()
    for (const handler of closeHandlers) {
      try {
        handler()
      } catch (error) {
        console.error('MacShack channel: a close handler threw:', error)
      }
    }
  }

  input.on('data', (chunk: Buffer | string) => {
    const text = typeof chunk === 'string' ? chunk : decoder.write(chunk)
    let start = 0
    for (let end = text.indexOf('\n'); end !== -1; end = text.indexOf('\n', start)) {
      partial.push(text.slice(start, end))
      const line = partial.join('')
      partial = []
      start = end + 1
      receive(line)
    }
    if (start < text.length) partial.push(text.slice(start))
  })
  input.on('end', close)
  input.on('close', close)
  input.on('error', (error) => {
    console.error('MacShack channel:', error)
    close()
  })
  if ((output as object) !== input) output.on('error', (error) => console.error('MacShack channel:', error))

  const send = (msg: object) => {
    if (closed) return false
    output.write(JSON.stringify(msg) + '\n')
    return true
  }

  return {
    send,
    on(t, handler) {
      handlers.set(t, [...(handlers.get(t) ?? []), handler])
    },
    onClose(handler) {
      closeHandlers.push(handler)
    },
    nextId: () => ++lastId,
    request(msg) {
      if (closed) return Promise.reject(new Error('the MacShack host channel closed'))
      const id = ++lastId
      return new Promise((resolve, reject) => {
        pending.set(id, { resolve, reject })
        send({ ...msg, id })
      })
    }
  }
}
