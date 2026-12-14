// SPDX-License-Identifier: GPL-3.0-or-later
// The channel's framing and request bookkeeping, over in-memory streams in place of the socketpair.
import { PassThrough } from 'node:stream'
import { expect, test, vi } from 'vitest'
import { fromStreams, type Message } from '../channel'

function pair() {
  const input = new PassThrough()
  const output = new PassThrough()
  const written: Message[] = []
  output.on('data', (chunk: Buffer) => {
    for (const line of chunk.toString('utf8').split('\n').filter(Boolean)) written.push(JSON.parse(line))
  })
  return { input, output, written, channel: fromStreams(input, output) }
}

const tick = () => new Promise((resolve) => setImmediate(resolve))

test('channel handles split and joined lines', async () => {
  const { input, channel } = pair()
  const got: unknown[] = []
  channel.on('stdout', (msg) => got.push(msg.data))
  input.write('{"t":"stdout","id":1,"data":"a"}\n{"t":"stdout","id":1,"data":"b"}\n{"t":"std')
  input.write('out","id":1,"data":"c"}\n')
  // A multi-byte character split between two chunks.
  const line = Buffer.from('{"t":"stdout","id":1,"data":"é"}\n')
  const cut = line.indexOf(0xc3) + 1
  input.write(line.subarray(0, cut))
  input.write(line.subarray(cut))
  await tick()
  expect(got).toEqual(['a', 'b', 'c', 'é'])
})

test('send writes one JSON object per line', async () => {
  const { written, channel } = pair()
  channel.send({ t: 'ipc-event', channel: 'x', args: ['line\nbreak'] })
  await tick()
  expect(written).toEqual([{ t: 'ipc-event', channel: 'x', args: ['line\nbreak'] }])
})

test('request numbers its message and resolves with the result value', async () => {
  const { input, written, channel } = pair()
  const answer = channel.request({ t: 'call', method: 'clipboard.read', params: {} })
  await tick()
  expect(written[0]).toMatchObject({ t: 'call', method: 'clipboard.read' })
  const id = written[0].id
  expect(typeof id).toBe('number')
  input.write(JSON.stringify({ t: 'result', id, ok: true, value: 'copied' }) + '\n')
  await expect(answer).resolves.toBe('copied')
})

test('a failed result rejects the request', async () => {
  const { input, written, channel } = pair()
  const answer = channel.request({ t: 'call', method: 'nope', params: {} })
  await tick()
  input.write(JSON.stringify({ t: 'result', id: written[0].id, ok: false, error: 'unknown method nope' }) + '\n')
  await expect(answer).rejects.toThrow('unknown method nope')
})

test('closing the channel rejects pending requests and tells close handlers', async () => {
  const { input, channel } = pair()
  let closed = 0
  channel.onClose(() => closed++)
  const answer = channel.request({ t: 'call', method: 'screen.size', params: {} })
  input.end()
  await expect(answer).rejects.toThrow(/closed/)
  expect(closed).toBe(1)
  await expect(channel.request({ t: 'call', method: 'screen.size', params: {} })).rejects.toThrow(/closed/)
})

test('the close of the channel and a host message of type close are kept apart', async () => {
  const { input, channel } = pair()
  const seen: string[] = []
  channel.on('close', () => seen.push('message'))
  channel.onClose(() => seen.push('channel'))
  input.write('{"t":"close"}\n')
  await tick()
  expect(seen).toEqual(['message'])
  input.end()
  await tick()
  expect(seen).toEqual(['message', 'channel'])
})

test('send says whether the message went out', async () => {
  const { input, written, channel } = pair()
  expect(channel.send({ t: 'kill', id: 1, signal: 'SIGTERM' })).toBe(true)
  input.end()
  await tick()
  expect(channel.send({ t: 'spawn', id: 2, bin: 'gogdl', args: [], env: {}, cwd: null })).toBe(false)
  expect(written.map((msg) => msg.t)).toEqual(['kill'])
})

test('a line that is JSON but not a message is logged and skipped', async () => {
  const quiet = vi.spyOn(console, 'error').mockImplementation(() => {})
  const { input, channel } = pair()
  const got: unknown[] = []
  channel.on('exit', (msg) => got.push(msg.code))
  input.write('null\n42\n"text"\n[1]\n{"no":"type"}\n{"t":"exit","id":1,"code":0}\n')
  await tick()
  expect(got).toEqual([0])
  expect(quiet).toHaveBeenCalledTimes(5)
  quiet.mockRestore()
})

test('a long line in many small chunks is not scanned again with every chunk', async () => {
  // gogdl and legendary print their library as one JSON line of several megabytes; the socket hands it over in
  // small chunks. Joining and splitting the whole partial line on every chunk would take minutes.
  const { input, channel } = pair()
  const data = 'x'.repeat(16 * 1024 * 1024)
  const line = Buffer.from(JSON.stringify({ t: 'stdout', id: 1, data }) + '\n')
  let got = ''
  channel.on('stdout', (msg) => (got = msg.data))
  const started = Date.now()
  for (let at = 0; at < line.length; at += 4096) input.write(line.subarray(at, at + 4096))
  await tick()
  expect(got.length).toBe(data.length)
  expect(Date.now() - started).toBeLessThan(1000)
}, 20000)

test('a bad line or a throwing handler does not stop the lines after it', async () => {
  const quiet = vi.spyOn(console, 'error').mockImplementation(() => {})
  const { input, channel } = pair()
  const got: unknown[] = []
  channel.on('exit', (msg) => {
    if (msg.code === 1) throw new Error('handler bug')
    got.push(msg.code)
  })
  input.write('not json\n{"t":"exit","id":1,"code":1}\n{"t":"exit","id":2,"code":0}\n')
  await tick()
  expect(got).toEqual([0])
  expect(quiet).toHaveBeenCalledTimes(2)
  quiet.mockRestore()
})

test('nextId shares the request numbering', async () => {
  const { written, channel } = pair()
  const a = channel.nextId()
  void channel.request({ t: 'call', method: 'x', params: {} }).catch(() => {})
  const b = channel.nextId()
  await tick()
  expect(new Set([a, written[0].id, b]).size).toBe(3)
})
