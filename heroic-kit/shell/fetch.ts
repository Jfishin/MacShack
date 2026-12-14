// SPDX-License-Identifier: GPL-3.0-or-later
// A fetch for Node without WebAssembly. MacShack's Node always runs with --jitless on iOS, which turns WebAssembly off,
// and Node's own fetch (undici) parses HTTP with llhttp compiled to WebAssembly, so its first request throws
// "WebAssembly is not defined". This one sends the request with node:http and node:https and answers with the WHATWG
// Request, Response and Headers classes Node already has: only undici's dispatcher needs WebAssembly, not those.
// It follows Node's fetch where Heroic can notice: redirects (follow, manual, error), AbortSignal, gzip, deflate and br
// bodies, streamed response bodies, response.url and response.redirected, and TypeError('fetch failed') with the
// network error as its cause. kitFetch is this fetch when WebAssembly is missing and Node's own otherwise, so tests on
// a normal Node keep the real one; early.ts installs it as the global fetch and electron.net uses it.
import http from 'node:http'
import https from 'node:https'
import { Readable, Transform } from 'node:stream'
import zlib from 'node:zlib'

const redirectStatuses = new Set([301, 302, 303, 307, 308])
const nullBodyStatuses = new Set([101, 103, 204, 205, 304])
const maxRedirects = 20

export async function httpFetch(input: string | URL | Request, init: RequestInit = {}): Promise<Response> {
  // The Request constructor does the WHATWG work: it checks the method, merges headers given as a Headers, an object or
  // pairs, and turns every body type (string, Buffer, ArrayBuffer, URLSearchParams, Blob, FormData, a stream) into
  // bytes with the right content-type. A stream body needs duplex 'half', which Node's fetch also asks for.
  const needsDuplex = init.body instanceof ReadableStream || isAsyncIterable(init.body)
  const request = new Request(input, needsDuplex ? ({ duplex: 'half', ...init } as RequestInit) : init)
  // The caller's own signal, not request.signal: that one follows the caller's only while the Request is alive.
  const signal = init.signal ?? (input instanceof Request ? input.signal : null)
  let url = new URL(request.url)
  let method = request.method
  let body: Buffer | null = request.body ? Buffer.from(await request.arrayBuffer()) : null
  const headers = new Headers(request.headers)
  if (!headers.has('accept')) headers.set('accept', '*/*')
  if (!headers.has('accept-encoding')) headers.set('accept-encoding', 'gzip, deflate, br')
  if (!headers.has('user-agent')) headers.set('user-agent', 'node')
  let redirected = false

  for (let hops = 0; ; hops++) {
    if (signal?.aborted) throw abortReason(signal)
    const res = await send(url, method, headers, body, signal)
    const location = res.headers.location
    if (!redirectStatuses.has(res.statusCode!) || location === undefined || request.redirect === 'manual') {
      return toResponse(res, method, url, redirected, signal)
    }
    res.resume()
    if (request.redirect === 'error') throw new TypeError('fetch failed', { cause: new Error('unexpected redirect') })
    if (hops >= maxRedirects) throw new TypeError('fetch failed', { cause: new Error('redirect count exceeded') })
    const next = new URL(location, url)
    if (next.protocol !== 'http:' && next.protocol !== 'https:') {
      throw new TypeError('fetch failed', { cause: new Error(`URL scheme "${next.protocol}" is not supported`) })
    }
    // As the Fetch standard says: a 303 becomes a GET (unless it was a HEAD), and so does a POST that gets a 301 or
    // 302; the body and its content headers go with it. Credentials are not sent on to another origin.
    const status = res.statusCode!
    if ((status === 303 && method !== 'HEAD') || ((status === 301 || status === 302) && method === 'POST')) {
      method = 'GET'
      body = null
      for (const name of ['content-type', 'content-length', 'content-encoding', 'content-language', 'content-location']) {
        headers.delete(name)
      }
    }
    if (next.origin !== url.origin) {
      headers.delete('authorization')
      headers.delete('cookie')
      headers.delete('proxy-authorization')
    }
    url = next
    redirected = true
  }
}

export const kitFetch: typeof fetch =
  typeof WebAssembly === 'undefined' ? (httpFetch as typeof fetch) : globalThis.fetch

function isAsyncIterable(value: unknown): boolean {
  return typeof value === 'object' && value !== null && Symbol.asyncIterator in value && !(value instanceof Blob)
}

function abortReason(signal: AbortSignal): unknown {
  return signal.reason ?? new DOMException('This operation was aborted', 'AbortError')
}

// One request, without following anything: resolves with the response once its head is in.
function send(
  url: URL,
  method: string,
  headers: Headers,
  body: Buffer | null,
  signal: AbortSignal | null
): Promise<http.IncomingMessage> {
  return new Promise((resolve, reject) => {
    const outgoing: Record<string, string> = Object.fromEntries(headers)
    if (body) outgoing['content-length'] = String(body.length)
    const transport = url.protocol === 'https:' ? https : url.protocol === 'http:' ? http : null
    if (!transport) {
      reject(new TypeError('fetch failed', { cause: new Error(`URL scheme "${url.protocol}" is not supported`) }))
      return
    }
    const req = transport.request(url, { method, headers: outgoing })
    const onAbort = () => {
      req.destroy()
      reject(abortReason(signal!))
    }
    signal?.addEventListener('abort', onAbort, { once: true })
    req.on('response', (res) => {
      signal?.removeEventListener('abort', onAbort)
      resolve(res)
    })
    req.on('error', (error) => {
      signal?.removeEventListener('abort', onAbort)
      reject(signal?.aborted ? abortReason(signal) : new TypeError('fetch failed', { cause: error }))
    })
    req.end(body ?? undefined)
  })
}

function toResponse(
  res: http.IncomingMessage,
  method: string,
  url: URL,
  redirected: boolean,
  signal: AbortSignal | null
): Response {
  const status = res.statusCode!
  const headers = new Headers()
  for (let i = 0; i < res.rawHeaders.length; i += 2) headers.append(res.rawHeaders[i], res.rawHeaders[i + 1])
  let body: ReadableStream | null = null
  if (method === 'HEAD' || nullBodyStatuses.has(status)) {
    res.resume()
  } else {
    // An abort after the head has come in fails the body, as with Node's fetch.
    if (signal) {
      const onAbort = () => res.destroy(abortReason(signal) as Error)
      signal.addEventListener('abort', onAbort, { once: true })
      res.on('close', () => signal.removeEventListener('abort', onAbort))
    }
    body = Readable.toWeb(decode(res)) as ReadableStream
  }
  const response = new Response(body, { status, statusText: res.statusMessage, headers })
  // url and redirected are read-only getters on Response.prototype; own properties shadow them on this response.
  Object.defineProperty(response, 'url', { value: url.href, enumerable: true })
  Object.defineProperty(response, 'redirected', { value: redirected, enumerable: true })
  return response
}

// Lenient as undici is: a body cut short gives what arrived instead of an error.
const zlibFlush = { flush: zlib.constants.Z_SYNC_FLUSH, finishFlush: zlib.constants.Z_SYNC_FLUSH }
const brotliFlush = { flush: zlib.constants.BROTLI_OPERATION_FLUSH, finishFlush: zlib.constants.BROTLI_OPERATION_FLUSH }

function decoderFor(coding: string): Transform | null {
  if (coding === 'gzip' || coding === 'x-gzip') return zlib.createGunzip(zlibFlush)
  if (coding === 'deflate') return inflate()
  if (coding === 'br') return zlib.createBrotliDecompress(brotliFlush)
  return null
}

// The body with its content-encodings undone, the last one applied first; an unknown coding is left as it is.
function decode(res: http.IncomingMessage): Readable {
  const codings = String(res.headers['content-encoding'] ?? '')
    .toLowerCase()
    .split(',')
    .map((c) => c.trim())
    .filter((c) => c && c !== 'identity')
    .reverse()
  let stream: Readable = res
  for (const coding of codings) {
    const decoder = decoderFor(coding)
    if (!decoder) break
    const source = stream
    source.on('error', (error) => decoder.destroy(error))
    stream = source.pipe(decoder)
  }
  return stream
}

// "deflate" should be zlib-wrapped, but some servers send raw deflate; the first byte tells them apart, as undici does.
function inflate(): Transform {
  let inner: zlib.Inflate | zlib.InflateRaw | null = null
  const out = new Transform({
    transform(chunk: Buffer, _encoding, done) {
      if (!inner) {
        inner = (chunk[0] & 0x0f) === 0x08 ? zlib.createInflate(zlibFlush) : zlib.createInflateRaw(zlibFlush)
        inner.on('data', (data: Buffer) => out.push(data))
        inner.on('error', (error: Error) => out.destroy(error))
      }
      inner.write(chunk, () => done())
    },
    flush(done) {
      if (!inner) return done()
      inner.once('end', () => done())
      inner.end()
    }
  })
  return out
}
