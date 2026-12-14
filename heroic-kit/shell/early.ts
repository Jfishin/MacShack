// SPDX-License-Identifier: GPL-3.0-or-later
// What must be in place before any of Heroic's code runs. The electron stand-in imports this first, and Heroic's
// main.ts imports electron (through cli_version.ts) before anything else, so this is the first module of the bundle.
// - fetch: on MacShack's Node (always --jitless, so no WebAssembly) the global fetch becomes the kit's own (fetch.ts);
//   Node's would throw on its first request. Modules that keep a reference to fetch when they load see the kit's one.
// - Unhandled promise rejections are reported on stderr, as Electron's main process does, and never end or loop the
//   process. Without a listener, Node turns each one into an uncaughtException, and Heroic's uncaughtException
//   handler is async: when it fails (before Heroic's logger exists, for one) its rejection is unhandled too, which
//   Node turns into the next uncaughtException, forever. Node shares MacShack's process, so it must never crash or spin.
import { kitFetch } from './fetch'

const installed = Symbol.for('macshack.heroic.early')
const state = globalThis as typeof globalThis & { [installed]?: true }

// undici starts compiling its HTTP parser, llhttp, as soon as it loads, and leaves that promise's rejection unhandled.
// Node's own undici loads at the first use of fetch, Headers, Request, Response or FormData (or an ES import of
// node:http); the copy bundled for Discord presence (@discordjs/rest) loads with Heroic. Without WebAssembly it always
// rejects, so it gets one line, not a stack: nothing is lost, as the kit's fetch does not use llhttp.
function isLlhttpWithoutWebAssembly(reason: unknown): boolean {
  return (
    reason instanceof ReferenceError &&
    reason.message === 'WebAssembly is not defined' &&
    plainStack(reason).includes('lazyllhttp')
  )
}

// The error's stack as V8 writes it, without source maps. The first stack formatted in the backend makes Heroic's
// source-map-support parse the bundle's inline source map, which takes seconds without the JIT; this check comes
// before Heroic asks for its page and must not pay that. V8 formats a stack once, on first read, with the
// Error.prepareStackTrace of that moment.
function plainStack(error: Error): string {
  const saved = Error.prepareStackTrace
  Error.prepareStackTrace = (e, sites) => `${e}\n${sites.map((site) => `    at ${site}`).join('\n')}`
  try {
    return error.stack ?? ''
  } finally {
    Error.prepareStackTrace = saved
  }
}

const llhttpNote = "undici's HTTP parser, llhttp, needs WebAssembly, which --jitless turns off; the kit's fetch does not use it\n"

// Reports rejections through `write`, in windows of `everyMs` that start with a rejection: the first `shown` of a
// window in full, then one count of the rest when it ends, so a rejection in a loop cannot flood the log. The next
// window starts afresh, so a rejection after a quiet spell is shown in full however many came before.
export function rejectionReporter(write: (text: string) => void, shown = 10, everyMs = 5000) {
  let reported = 0
  let unshown = 0
  let windowTimer: NodeJS.Timeout | null = null
  let llhttpNoted = false
  return (reason: unknown) => {
    if (isLlhttpWithoutWebAssembly(reason)) {
      if (!llhttpNoted) write(llhttpNote)
      llhttpNoted = true
      return
    }
    windowTimer ??= setTimeout(() => {
      if (unshown > 0) write(`${unshown} more unhandled promise rejections in the last ${everyMs / 1000} s (not shown)\n`)
      reported = 0
      unshown = 0
      windowTimer = null
    }, everyMs).unref()
    if (reported < shown) {
      reported++
      const text = reason instanceof Error ? (reason.stack ?? String(reason)) : String(reason)
      write(`Unhandled promise rejection: ${text}\n`)
      return
    }
    unshown++
  }
}

if (!state[installed]) {
  state[installed] = true
  if (typeof WebAssembly === 'undefined') globalThis.fetch = kitFetch
  process.on('unhandledRejection', rejectionReporter((text) => process.stderr.write(text)))
}
