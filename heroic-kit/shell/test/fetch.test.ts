// SPDX-License-Identifier: GPL-3.0-or-later
// The kit's WebAssembly-free fetch (fetch.ts) against a local HTTP server, and early.ts on a Node run with --jitless,
// as MacShack's always is. Vitest itself cannot run under --jitless (it needs WebAssembly, and so does Node's own
// TypeScript stripping), so those tests compile fetch.ts and early.ts with TypeScript into a temporary folder and run
// them in a child Node with --jitless.
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import http from 'node:http'
import type { AddressInfo } from 'node:net'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import zlib from 'node:zlib'
import ts from 'typescript'
import { afterAll, beforeAll, expect, test, vi } from 'vitest'
import { rejectionReporter } from '../early'
import { httpFetch, kitFetch } from '../fetch'

let server: http.Server
let base: string

// The routes the tests ask for, by path.
function route(req: http.IncomingMessage, res: http.ServerResponse) {
  const url = new URL(req.url!, 'http://localhost')
  const chunks: Buffer[] = []
  req.on('data', (c) => chunks.push(c))
  req.on('end', () => {
    const body = Buffer.concat(chunks).toString()
    switch (url.pathname) {
      case '/json':
        res.writeHead(201, 'Made', { 'content-type': 'application/json', 'x-test': 'yes', 'set-cookie': ['a=1', 'b=2'] })
        return res.end(JSON.stringify({ hello: 'world' }))
      case '/echo':
        res.writeHead(200, { 'content-type': 'application/json' })
        return res.end(JSON.stringify({ method: req.method, headers: req.headers, body, query: url.search }))
      case '/redirect': {
        const status = Number(url.searchParams.get('status') ?? 302)
        res.writeHead(status, { location: url.searchParams.get('to') ?? '/echo' })
        return res.end('moved')
      }
      case '/loop':
        res.writeHead(302, { location: '/loop' })
        return res.end()
      case '/gzip':
        res.writeHead(200, { 'content-encoding': 'gzip' })
        return res.end(zlib.gzipSync('gzipped body'))
      case '/deflate':
        res.writeHead(200, { 'content-encoding': 'deflate' })
        return res.end(url.searchParams.has('raw') ? zlib.deflateRawSync('raw deflate') : zlib.deflateSync('deflated'))
      case '/br':
        res.writeHead(200, { 'content-encoding': 'br' })
        return res.end(zlib.brotliCompressSync('brotli body'))
      case '/stream': {
        // The second chunk waits for the client to have read the first: proof the body streams.
        res.writeHead(200, { 'content-type': 'text/plain' })
        res.write('first ')
        const later = setTimeout(() => res.end('second'), 200)
        res.on('close', () => clearTimeout(later))
        return
      }
      case '/hang':
        res.writeHead(200)
        res.write('partial')
        return   // never ends: the abort tests cut it short
      case '/silent':
        return   // never answers
      case '/empty':
        res.writeHead(204)
        return res.end()
      default:
        res.writeHead(404)
        res.end('not found')
    }
  })
}

beforeAll(async () => {
  server = http.createServer(route)
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`
})

afterAll(async () => {
  server.closeAllConnections()
  await new Promise((resolve) => server.close(resolve))
})

test('status, status text, headers and a JSON body', async () => {
  const res = await httpFetch(`${base}/json`)
  expect(res).toBeInstanceOf(Response)
  expect(res.status).toBe(201)
  expect(res.statusText).toBe('Made')
  expect(res.ok).toBe(true)
  expect(res.headers.get('x-test')).toBe('yes')
  expect(res.headers.getSetCookie()).toEqual(['a=1', 'b=2'])
  expect(res.url).toBe(`${base}/json`)
  expect(res.redirected).toBe(false)
  expect(await res.json()).toEqual({ hello: 'world' })
})

test("a 404 resolves, as fetch's does", async () => {
  const res = await httpFetch(`${base}/nothing`)
  expect(res.status).toBe(404)
  expect(res.ok).toBe(false)
  expect(await res.text()).toBe('not found')
})

test('method, headers in each form, and each body type', async () => {
  const echo = async (init: RequestInit) => (await httpFetch(`${base}/echo`, init)).json()
  let got = await echo({ method: 'POST', headers: { 'X-One': '1' }, body: 'text' })
  expect(got).toMatchObject({ method: 'POST', body: 'text', headers: { 'x-one': '1', 'content-length': '4' } })
  expect(got.headers['content-type']).toBe('text/plain;charset=UTF-8')
  got = await echo({ method: 'PUT', headers: [['x-two', '2']], body: Buffer.from('buffer') })
  expect(got).toMatchObject({ method: 'PUT', body: 'buffer', headers: { 'x-two': '2' } })
  got = await echo({ method: 'POST', headers: new Headers({ 'x-three': '3' }), body: new TextEncoder().encode('bytes').buffer })
  expect(got).toMatchObject({ body: 'bytes', headers: { 'x-three': '3' } })
  got = await echo({ method: 'POST', body: new URLSearchParams({ a: '1', b: 'two words' }) })
  expect(got.body).toBe('a=1&b=two+words')
  expect(got.headers['content-type']).toBe('application/x-www-form-urlencoded;charset=UTF-8')
  got = await echo({ method: 'POST', body: new Blob(['blob'], { type: 'text/x-blob' }) })
  expect(got).toMatchObject({ body: 'blob', headers: { 'content-type': 'text/x-blob' } })
  const stream = new ReadableStream({
    start(c) {
      c.enqueue(new TextEncoder().encode('str'))
      c.enqueue(new TextEncoder().encode('eam'))
      c.close()
    }
  })
  got = await echo({ method: 'POST', body: stream })
  expect(got.body).toBe('stream')
  got = await echo({})
  expect(got).toMatchObject({ method: 'GET', body: '', headers: { accept: '*/*', 'user-agent': 'node' } })
  expect(got.headers['accept-encoding']).toBe('gzip, deflate, br')
})

test('a Request as input, with init over it', async () => {
  const request = new Request(`${base}/echo?q=1`, { method: 'POST', headers: { 'x-req': 'r' }, body: 'from request' })
  expect(await (await httpFetch(request)).json()).toMatchObject({
    method: 'POST',
    body: 'from request',
    query: '?q=1',
    headers: { 'x-req': 'r' }
  })
  const res = await httpFetch(new Request(`${base}/echo`), { method: 'DELETE' })
  expect((await res.json()).method).toBe('DELETE')
})

test('redirects are followed, and a POST turns into a GET on 301, 302 and 303', async () => {
  for (const status of [301, 302, 303]) {
    const res = await httpFetch(`${base}/redirect?status=${status}&to=/echo%3Fafter`, {
      method: 'POST',
      body: 'dropped',
      headers: { 'content-type': 'text/plain' }
    })
    expect(res.redirected).toBe(true)
    expect(res.url).toBe(`${base}/echo?after`)
    const got = await res.json()
    expect(got).toMatchObject({ method: 'GET', body: '' })
    expect(got.headers['content-type']).toBeUndefined()
  }
  // 307 and 308 keep the method and the body.
  const res = await httpFetch(`${base}/redirect?status=307`, { method: 'POST', body: 'kept' })
  expect(await res.json()).toMatchObject({ method: 'POST', body: 'kept' })
})

test('authorization is not sent on to another origin', async () => {
  const other = base.replace('127.0.0.1', 'localhost')
  const res = await httpFetch(`${base}/redirect?to=${encodeURIComponent(`${other}/echo`)}`, {
    headers: { authorization: 'Bearer secret', 'x-keep': 'k' }
  })
  const got = await res.json()
  expect(got.headers.authorization).toBeUndefined()
  expect(got.headers['x-keep']).toBe('k')
})

test("redirect 'manual' gives the redirect itself, 'error' rejects, and a loop stops", async () => {
  const manual = await httpFetch(`${base}/redirect?status=301&to=/json`, { redirect: 'manual' })
  expect(manual.status).toBe(301)
  expect(manual.headers.get('location')).toBe('/json')
  expect(manual.redirected).toBe(false)
  await expect(httpFetch(`${base}/redirect`, { redirect: 'error' })).rejects.toThrow(TypeError)
  await expect(httpFetch(`${base}/loop`)).rejects.toMatchObject({
    name: 'TypeError',
    message: 'fetch failed',
    cause: { message: 'redirect count exceeded' }
  })
})

test('gzip, deflate (zlib and raw) and br bodies are decoded', async () => {
  expect(await (await httpFetch(`${base}/gzip`)).text()).toBe('gzipped body')
  expect(await (await httpFetch(`${base}/deflate`)).text()).toBe('deflated')
  expect(await (await httpFetch(`${base}/deflate?raw`)).text()).toBe('raw deflate')
  expect(await (await httpFetch(`${base}/br`)).text()).toBe('brotli body')
})

test('the body streams: the first chunk arrives before the server ends', async () => {
  const res = await httpFetch(`${base}/stream`)
  const reader = res.body!.getReader()
  const first = await reader.read()
  expect(new TextDecoder().decode(first.value)).toBe('first ')
  let rest = ''
  for (let r = await reader.read(); !r.done; r = await reader.read()) rest += new TextDecoder().decode(r.value)
  expect(rest).toBe('second')
})

test('an abort rejects with AbortError, before the response and while its body is read', async () => {
  const early = new AbortController()
  const pending = httpFetch(`${base}/silent`, { signal: early.signal })
  setTimeout(() => early.abort(), 50)
  await expect(pending).rejects.toMatchObject({ name: 'AbortError' })

  await expect(httpFetch(`${base}/json`, { signal: AbortSignal.abort() })).rejects.toMatchObject({ name: 'AbortError' })

  const late = new AbortController()
  const res = await httpFetch(`${base}/hang`, { signal: late.signal })
  const text = res.text()
  late.abort()
  await expect(text).rejects.toMatchObject({ name: 'AbortError' })

  // A reason given to abort() is what fetch rejects with, as Node's does.
  const reasoned = new AbortController()
  const why = new Error('gave up')
  reasoned.abort(why)
  await expect(httpFetch(`${base}/json`, { signal: reasoned.signal })).rejects.toBe(why)
})

test("a network error is TypeError('fetch failed') with the cause, and 204 has no body", async () => {
  await expect(httpFetch('http://127.0.0.1:1/')).rejects.toMatchObject({
    name: 'TypeError',
    message: 'fetch failed',
    cause: { code: 'ECONNREFUSED' }
  })
  const empty = await httpFetch(`${base}/empty`)
  expect(empty.status).toBe(204)
  expect(empty.body).toBeNull()
  const head = await httpFetch(`${base}/json`, { method: 'HEAD' })
  expect(head.headers.get('x-test')).toBe('yes')
  expect(await head.text()).toBe('')
})

test("with WebAssembly there, kitFetch is Node's own fetch", () => {
  expect(typeof WebAssembly).toBe('object')
  expect(kitFetch).toBe(globalThis.fetch)
})

// fetch.ts and early.ts as plain ES modules in a temporary folder, for a child Node run with --jitless.
function compileShell(): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'heroic-shell-'))
  for (const name of ['fetch', 'early']) {
    const source = fs.readFileSync(path.join(path.dirname(fileURLToPath(import.meta.url)), '..', `${name}.ts`), 'utf8')
    const js = ts.transpileModule(source, {
      compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2023 }
    }).outputText
    fs.writeFileSync(path.join(dir, `${name}.mjs`), js.replace(/from '\.\/(\w+)'/g, "from './$1.mjs'"))
  }
  return dir
}

// Runs `script` (an ES module, in the compiled folder) in a child Node; resolves when it exits or `timeoutMs` passes,
// whichever is first (then it is killed and `exited` is false).
function runNode(dir: string, script: string, args: string[], timeoutMs: number) {
  fs.writeFileSync(path.join(dir, 'script.mjs'), script)
  return new Promise<{ exited: boolean; code: number | null; stdout: string; stderr: string }>((resolve) => {
    const child = spawn(process.execPath, [...args, path.join(dir, 'script.mjs')], { cwd: dir })
    let stdout = ''
    let stderr = ''
    child.stdout.on('data', (d) => (stdout += d))
    child.stderr.on('data', (d) => (stderr = (stderr + d).slice(-20000)))
    const timer = setTimeout(() => {
      child.kill('SIGKILL')
      resolve({ exited: false, code: null, stdout, stderr })
    }, timeoutMs)
    child.on('exit', (code) => {
      clearTimeout(timer)
      resolve({ exited: true, code, stdout, stderr })
    })
  })
}

test('under --jitless, early.ts replaces the global fetch, and it works', async () => {
  const dir = compileShell()
  // The same kinds of request as above, through the global fetch, on a Node with no WebAssembly.
  const script = `
    const nodeFetch = globalThis.fetch
    await import('./early.mjs')
    const http = await import('node:http')
    const zlib = await import('node:zlib')
    const server = http.createServer((req, res) => {
      if (req.url === '/moved') { res.writeHead(302, { location: '/gzip' }); return res.end() }
      if (req.url === '/gzip') {
        res.writeHead(200, { 'content-encoding': 'gzip', 'content-type': 'application/json', 'x-test': 'yes' })
        return res.end(zlib.gzipSync(JSON.stringify({ jitless: typeof WebAssembly })))
      }
      if (req.url === '/post') { let b = ''; req.on('data', (c) => b += c); return req.on('end', () => res.end(req.method + ' ' + b)) }
      if (req.url === '/stream') { res.write('first '); return setTimeout(() => res.end('second'), 100) }
      res.writeHead(200); res.write('never ends')
    })
    await new Promise((r) => server.listen(0, '127.0.0.1', r))
    const base = 'http://127.0.0.1:' + server.address().port
    const res = await fetch(base + '/moved')
    const out = { replaced: globalThis.fetch !== nodeFetch, status: res.status, redirected: res.redirected,
      header: res.headers.get('x-test'), body: await res.json() }
    out.post = await (await fetch(base + '/post', { method: 'POST', body: new URLSearchParams({ a: '1' }) })).text()
    const reader = (await fetch(base + '/stream')).body.getReader()
    out.firstChunk = new TextDecoder().decode((await reader.read()).value)
    await reader.cancel()
    const controller = new AbortController()
    setTimeout(() => controller.abort(), 50)
    out.abort = await fetch(base + '/hang', { signal: controller.signal }).then((r) => r.text()).catch((e) => e.name)
    server.closeAllConnections()
    server.close()
    console.log(JSON.stringify(out))
  `
  const run = await runNode(dir, script, ['--jitless'], 10000)
  // Node's undici still loads (Headers, Request and Response are its) and its llhttp rejection gets one line.
  expect(run.stderr).not.toContain('Unhandled promise rejection')
  expect(run.stderr).toContain("undici's HTTP parser, llhttp, needs WebAssembly, which --jitless turns off; the kit's fetch does not use it")
  expect(run.code).toBe(0)
  expect(JSON.parse(run.stdout)).toEqual({
    replaced: true,
    status: 200,
    redirected: true,
    header: 'yes',
    body: { jitless: 'undefined' },
    post: 'POST a=1',
    firstChunk: 'first ',
    abort: 'AbortError'
  })
})

// What happened in Heroic: a rejection before its logger exists, and its async uncaughtException handler failing in
// turn. The handler's own failure is another unhandled rejection, which Node turns into another uncaughtException.
const failingHandlerScript = (withEarly: boolean) => `
  ${withEarly ? "await import('./early.mjs')" : ''}
  let calls = 0
  process.on('uncaughtException', async (err) => {
    calls++
    undefined.logError(err)
  })
  Promise.reject(new Error('early rejection'))
  setTimeout(() => { throw new Error('thrown') }, 10)
  setTimeout(() => console.log('handler calls: ' + calls), 300)
`

test('without the listener, a failing async uncaughtException handler loops (what early.ts prevents)', async () => {
  const run = await runNode(compileShell(), failingHandlerScript(false), ['--jitless'], 2000)
  expect(run.exited).toBe(false)
})

test('with early.ts, the same rejection and failing handler are reported a bounded number of times and Node exits', async () => {
  const run = await runNode(compileShell(), failingHandlerScript(true), ['--jitless'], 5000)
  expect(run.exited).toBe(true)
  expect(run.code).toBe(0)
  // The thrown error reaches the handler once; its failure and the early rejection are each reported once.
  expect(run.stdout).toContain('handler calls: 1')
  expect(run.stderr).toContain('Unhandled promise rejection: Error: early rejection')
  expect(run.stderr).toContain("Unhandled promise rejection: TypeError: Cannot read properties of undefined (reading 'logError')")
  expect(run.stderr.split('\n').filter((l) => l.startsWith('Unhandled promise rejection')).length).toBe(2)
})

test('a burst of rejections shows the first few in full, then one count per window', () => {
  vi.useFakeTimers()
  try {
    const lines: string[] = []
    const report = rejectionReporter((text) => lines.push(text), 2, 1000)
    for (let i = 0; i < 50; i++) report(new Error(`number ${i}`))
    expect(lines.length).toBe(2)
    expect(lines[0]).toMatch(/^Unhandled promise rejection: Error: number 0\n/)
    expect(lines[1]).toMatch(/^Unhandled promise rejection: Error: number 1\n/)
    vi.advanceTimersByTime(1000)
    expect(lines[2]).toBe('48 more unhandled promise rejections in the last 1 s (not shown)\n')
    vi.advanceTimersByTime(5000)
    expect(lines.length).toBe(3)
    // A burst that keeps going: each window again shows at most two, then its count.
    for (let i = 0; i < 5; i++) report(new Error(`second burst ${i}`))
    vi.advanceTimersByTime(1000)
    expect(lines.slice(3)).toEqual([
      expect.stringMatching(/^Unhandled promise rejection: Error: second burst 0\n/),
      expect.stringMatching(/^Unhandled promise rejection: Error: second burst 1\n/),
      '3 more unhandled promise rejections in the last 1 s (not shown)\n'
    ])
  } finally {
    vi.useRealTimers()
  }
})

test('a rejection after a quiet window is shown in full, however many came before', () => {
  vi.useFakeTimers()
  try {
    const lines: string[] = []
    const report = rejectionReporter((text) => lines.push(text), 2, 1000)
    for (let i = 0; i < 20; i++) report(new Error(`early ${i}`))
    vi.advanceTimersByTime(1000)
    expect(lines.length).toBe(3)
    // Hours later, as far as the reporter can tell: its window ended long ago.
    vi.advanceTimersByTime(3_600_000)
    report(new Error('much later'))
    report('a string reason')
    expect(lines.slice(3)).toEqual([
      expect.stringMatching(/^Unhandled promise rejection: Error: much later\n {4}at /),
      'Unhandled promise rejection: a string reason\n'
    ])
    vi.advanceTimersByTime(1000)
    expect(lines.length).toBe(5)   // nothing went unshown, so no count
  } finally {
    vi.useRealTimers()
  }
})

test("undici's llhttp rejection under --jitless is one short line, once, and is not counted", () => {
  vi.useFakeTimers()
  try {
    const lines: string[] = []
    const report = rejectionReporter((text) => lines.push(text), 2, 1000)
    const llhttp = new ReferenceError('WebAssembly is not defined')
    llhttp.stack = 'ReferenceError: WebAssembly is not defined\n    at lazyllhttp (node:internal/deps/undici/undici:6052:9)'
    report(llhttp)
    report(llhttp)
    report(new Error('another'))
    vi.advanceTimersByTime(1000)
    expect(lines).toEqual([
      "undici's HTTP parser, llhttp, needs WebAssembly, which --jitless turns off; the kit's fetch does not use it\n",
      expect.stringMatching(/^Unhandled promise rejection: Error: another\n/)
    ])
  } finally {
    vi.useRealTimers()
  }
})
