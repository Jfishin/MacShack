// SPDX-License-Identifier: GPL-3.0-or-later
// MacShack's stand-in for `child_process` (and node:child_process) in Heroic's backend bundle (vite.alias.ts routes the
// names here): iOS lets an app start no child process. By binary:
//   gogdl, legendary, nile (by basename, from whatever folder Heroic resolved)  run by the host on its embedded Python,
//     over the channel: spawn {id, bin, args, env, cwd}, then stdout/stderr {id, data} and exit {id, code}; kill {id, signal}
//   MacShack Play's wine, wine64 and wineserver (/macshack/play/...)  answered here or queued for Play (../wine.ts); a
//     game (waitforexitandrun) is the host call game.start, which returns when the game ends; kill is game.quit
//   df  answered from the host call disk.space, free space as iOS's Settings counts it (see dfAnswer)
//   anything else  does not exist: an ENOENT error, then exit and close with -2, as Node reports a missing binary
// The asynchronous calls never throw or crash: Node shares MacShack's process, so a crash ends the whole app, and a
// throwing spawn once sent Heroic into a loop (its log's system report spawns, the throw is logged, the log spawns
// again). Every spawn returns a ChildProcess and reports on the next tick, as Node does; an error nobody listens for is
// logged. Only execSync and execFileSync throw, as Node's do, inside Heroic's try/catch (see below).
import { EventEmitter } from 'node:events'
import os from 'node:os'
import path from 'node:path'
import { Readable, Writable } from 'node:stream'
import { promisify } from 'node:util'
import type { Channel, Message } from '../channel'
import { call, callOr, current } from '../electron/host'
import { answerWine, gameRequest, isGameStart, isPlayWine, type Answer } from '../wine'

const hostTools = new Set(['gogdl', 'legendary', 'nile'])
// The host's Python threads end with this code when cancelled (heroic-kit/python/macshack_run.py).
const cancelledCode = 130

type Options = { env?: Record<string, unknown>; cwd?: unknown; signal?: AbortSignal; killSignal?: string; encoding?: string }
type Env = Record<string, string>

let lastPid = 1000099
// Children the host is running, by their channel id.
const running = new Map<number, ChildProcess>()
const listening = new WeakSet<Channel>()

// Heroic's env over this process's, strings only: an undefined value leaves the name out, as Node does.
function mergedEnv(env: Record<string, unknown> | undefined): Env {
  const merged: Env = {}
  for (const [key, value] of Object.entries({ ...process.env, ...env })) if (typeof value === 'string') merged[key] = value
  return merged
}

function signalName(signal: string | number): string {
  if (typeof signal === 'string') return signal
  return Object.entries(os.constants.signals).find(([, number]) => number === signal)?.[0] ?? 'SIGTERM'
}

function errnoError(message: string, fields: object): Error {
  return Object.assign(new Error(message), fields)
}

export class ChildProcess extends EventEmitter {
  pid: number | undefined
  readonly stdin = new Writable({ write: (_chunk, _encoding, done) => done() })
  readonly stdout = new Readable({ read() {} })
  readonly stderr = new Readable({ read() {} })
  exitCode: number | null = null
  signalCode: string | null = null
  killed = false
  connected = false
  host?: { channel: Channel; id: number }
  game = false   // a game the host started in MacShack Play (game.start)
  private finished = false
  private killSignal?: string

  constructor(
    readonly spawnfile: string,
    readonly spawnargs: string[]
  ) {
    super()
  }

  get stdio() {
    return [this.stdin, this.stdout, this.stderr]
  }

  kill(signal: string | number = 'SIGTERM'): boolean {
    if (this.finished || this.pid === undefined) return false
    this.killed = true
    this.killSignal = signalName(signal)
    this.host?.channel.send({ t: 'kill', id: this.host.id, signal: this.killSignal })
    // Play quits the game; game.start then returns, which ends this child with the signal.
    if (this.game) void callOr('game.quit', {}, null)
    return true
  }

  ref() {}
  unref() {}

  output(stream: 'stdout' | 'stderr', data: string) {
    if (!this.finished) this[stream].push(Buffer.from(data, 'utf8'))
  }

  // Node reports a process ended by kill() with its signal; the host's cancelled Python thread exits 130.
  hostExit(code: unknown) {
    if (this.killSignal && code === cancelledCode) return this.finish(null, this.killSignal)
    this.finish(typeof code === 'number' ? code : 1, null)
  }

  finish(code: number | null, signal: string | null) {
    if (this.finished) return
    this.finished = true
    if (this.host) running.delete(this.host.id)
    this.exitCode = code
    this.signalCode = signal
    this.emit('exit', code, signal)
    this.stdout.push(null)
    this.stderr.push(null)
    // As in Node, close comes after the output has been read. A stream nobody reads would never end, so it is not
    // waited for.
    let waiting = 1
    const done = () => --waiting === 0 && this.emit('close', code, signal)
    for (const stream of [this.stdout, this.stderr]) {
      if (stream.readableFlowing && !stream.readableEnded) {
        waiting++
        stream.once('end', done)
      }
    }
    done()
  }

  // EventEmitter throws an 'error' that has no listener; here that would be a crash of the whole app. One line, not
  // the stack: Heroic's system report runs sysctl and vm_stat, unheard, with every report it logs.
  emitError(error: Error) {
    if (this.listenerCount('error') > 0) this.emit('error', error)
    else console.error(`MacShack child_process: ${error.message} (no error listener)`)
  }

  fail(error: Error) {
    if (this.finished) return
    this.emitError(error)
    this.finish(-2, null)
  }

  // A Wine answer from ../wine.ts. If kill() came before it, Node would report the signal.
  answer(answer: Answer) {
    if (this.finished) return
    if (answer.stdout) this.output('stdout', answer.stdout)
    if (answer.stderr) this.output('stderr', answer.stderr)
    if (this.killSignal) this.finish(null, this.killSignal)
    else this.finish(answer.code, null)
  }
}

function listen(channel: Channel) {
  if (listening.has(channel)) return
  listening.add(channel)
  const data = (stream: 'stdout' | 'stderr') => (msg: Message) => running.get(msg.id)?.output(stream, String(msg.data ?? ''))
  channel.on('stdout', data('stdout'))
  channel.on('stderr', data('stderr'))
  channel.on('exit', (msg) => running.get(msg.id)?.hostExit(msg.code))
  // An exit that will never come must not leave Heroic waiting for it.
  channel.onClose(() => {
    for (const child of [...running.values()]) child.fail(hostGone(child.spawnfile))
  })
}

// Node's error for a binary that does not exist.
function enoent(file: string, args: string[]): Error {
  return errnoError(`spawn ${file} ENOENT`, { errno: -2, code: 'ENOENT', syscall: `spawn ${file}`, path: file, spawnargs: args })
}

function hostGone(bin: string): Error {
  return errnoError(`spawn ${bin}: the MacShack host channel is closed`, { code: 'EPIPE', syscall: `spawn ${bin}` })
}

// The parts shared by every call: (file, args?, options?) with args optional, as Node takes them.
function parseArgs(argsOrOptions: unknown, maybeOptions: unknown): { args: string[]; opts: Options } {
  if (Array.isArray(argsOrOptions)) return { args: argsOrOptions.map(String), opts: (maybeOptions as Options) ?? {} }
  return { args: [], opts: (argsOrOptions as Options) ?? {} }
}

const cwdOf = (opts: Options) => (typeof opts.cwd === 'string' ? opts.cwd : undefined)

export function spawn(command: string, argsOrOptions?: unknown, maybeOptions?: unknown): ChildProcess {
  const { args, opts } = parseArgs(argsOrOptions, maybeOptions)
  const file = String(command)
  const child = new ChildProcess(file, [file, ...args])
  try {
    start(child, file, args, opts)
  } catch (error) {
    // A bug here must still end as a failed process, never as a throw into Heroic.
    child.pid ??= ++lastPid
    process.nextTick(() => child.fail(error instanceof Error ? error : new Error(String(error))))
  }
  return child
}

function start(child: ChildProcess, file: string, args: string[], opts: Options) {
  if (opts.encoding && opts.encoding !== 'buffer' && Buffer.isEncoding(opts.encoding)) {
    child.stdout.setEncoding(opts.encoding)
    child.stderr.setEncoding(opts.encoding)
  }
  const env = mergedEnv(opts.env)
  const name = path.basename(file)

  if (hostTools.has(name)) {
    child.pid = ++lastPid
    const channel = current()
    const id = channel?.nextId() ?? 0
    if (channel) {
      listen(channel)
      child.host = { channel, id }
      running.set(id, child)
    }
    if (!channel?.send({ t: 'spawn', id, bin: name, args, env, cwd: cwdOf(opts) ?? null })) {
      running.delete(id)
      process.nextTick(() => child.fail(hostGone(file)))
    } else {
      process.nextTick(() => child.emit('spawn'))
    }
  } else if (isPlayWine(file) && isGameStart(file, args, env)) {
    child.pid = ++lastPid
    child.game = true
    process.nextTick(() => child.emit('spawn'))
    call<{ status?: number }>('game.start', gameRequest(file, args, env, cwdOf(opts)))
      .then((value) => child.answer({ code: typeof value?.status === 'number' ? value.status : 1 }))
      .catch((error) => child.answer({ code: 1, stderr: `MacShack: the game did not start: ${error instanceof Error ? error.message : error}\n` }))
  } else if (isPlayWine(file)) {
    child.pid = ++lastPid
    process.nextTick(() => {
      child.emit('spawn')
      child.answer(answerSafely(file, args, env, cwdOf(opts)))
    })
  } else if (name === 'df') {
    child.pid = ++lastPid
    process.nextTick(() => child.emit('spawn'))
    const folder = args.filter((arg) => !arg.startsWith('-')).pop() ?? env.HOME ?? '/'
    call<{ total?: number; free?: number }>('disk.space', { path: folder })
      .then((space) => child.answer(dfAnswer(folder, args.includes('-k') ? 1024 : 512, space)))
      .catch((error) => child.answer({ code: 1, stderr: `df: ${folder}: ${error instanceof Error ? error.message : error}\n` }))
  } else {
    const error = enoent(file, args)
    process.nextTick(() => child.fail(error))
  }

  // Heroic cancels its store commands with an AbortSignal (callRunner): as in Node, the child is killed and, if the
  // kill went out, an AbortError is emitted.
  const signal = opts.signal
  if (signal) {
    const onAbort = () => {
      if (child.kill(opts.killSignal ?? 'SIGTERM')) {
        child.emitError(errnoError('The operation was aborted', { name: 'AbortError', code: 'ABORT_ERR', cause: signal.reason }))
      }
    }
    if (signal.aborted) process.nextTick(onAbort)
    else {
      signal.addEventListener('abort', onAbort, { once: true })
      child.once('exit', () => signal.removeEventListener('abort', onAbort))
    }
  }
}

// Heroic's install dialog reads the free space of the install folder's disk from `df -P -k` (its getDiskInfo_unix), and
// warns when the game is bigger. The host's figure is iOS's volumeAvailableCapacityForImportantUsage, what Settings
// shows, which counts the caches iOS purges for a download a person asked for; statvfs, real df's source, does not.
// The folder stands in for the mount point, which iOS does not tell an app.
function dfAnswer(folder: string, unit: number, space: { total?: number; free?: number }): Answer {
  const total = Math.floor(Number(space?.total ?? 0) / unit)
  const free = Math.min(total, Math.floor(Number(space?.free ?? 0) / unit))
  const used = total - free
  const capacity = total ? Math.ceil((used / total) * 100) : 0
  return {
    code: 0,
    stdout: `Filesystem ${unit}-blocks Used Available Capacity Mounted on\nmacshack ${total} ${used} ${free} ${capacity}% ${folder}\n`
  }
}

function answerSafely(file: string, args: string[], env: Env, cwd: string | undefined): Answer {
  try {
    return answerWine(file, args, env, cwd)
  } catch (error) {
    return { code: 1, stderr: `MacShack: ${error instanceof Error ? error.message : String(error)}\n` }
  }
}

// exec runs a command line through a shell in Node; here the line is split into words the way sh would split it
// (quotes and backslashes, no expansion) and the first word is the binary.
export function splitCommand(command: string): string[] {
  const words: string[] = []
  let word: string | undefined
  let quote: string | undefined
  for (let i = 0; i < command.length; i++) {
    const c = command[i]
    if (quote) {
      if (c === quote) quote = undefined
      else if (c === '\\' && quote === '"' && i + 1 < command.length) word += command[++i]
      else word += c
    } else if (c === "'" || c === '"') {
      quote = c
      word ??= ''
    } else if (c === '\\' && i + 1 < command.length) {
      word = (word ?? '') + command[++i]
    } else if (/\s/.test(c)) {
      if (word !== undefined) words.push(word)
      word = undefined
    } else {
      word = (word ?? '') + c
    }
  }
  if (word !== undefined) words.push(word)
  return words
}

type Callback = (error: Error | null, stdout: string | Buffer, stderr: string | Buffer) => void

// Collects a child's output for exec and execFile's callback: strings in opts.encoding (utf8 by default), Buffers for
// 'buffer'. A non-zero exit is an error carrying code, signal and the command, as in Node.
function collect(child: ChildProcess, opts: Options, command: string, callback?: Callback): ChildProcess {
  const out: Buffer[] = []
  const err: Buffer[] = []
  // Buffers from the stand-in's own streams; strings too, should a caller have set an encoding on them.
  const bytes = (chunk: Buffer | string) => (typeof chunk === 'string' ? Buffer.from(chunk, 'utf8') : chunk)
  child.stdout.on('data', (chunk: Buffer | string) => out.push(bytes(chunk)))
  child.stderr.on('data', (chunk: Buffer | string) => err.push(bytes(chunk)))
  let failure: Error | undefined
  child.on('error', (error: Error) => (failure ??= error))
  child.on('close', (code: number | null, signal: string | null) => {
    const encoding = opts.encoding ?? 'utf8'
    const text = (chunks: Buffer[]) =>
      encoding !== 'buffer' && Buffer.isEncoding(encoding) ? Buffer.concat(chunks).toString(encoding) : Buffer.concat(chunks)
    const stdout = text(out)
    const stderr = text(err)
    let error = failure ?? null
    if (!error && (code !== 0 || signal)) {
      error = errnoError(`Command failed: ${command}\n${stderr}`, { code, killed: child.killed, signal, cmd: command })
    }
    callback?.(error, stdout, stderr)
  })
  return child
}

// exec(command, options?, callback?) and execFile(file, args?, options?, callback?): each optional part is told
// apart by its type, as Node does.
const callbackIn = (rest: unknown[]) => rest.find((a) => typeof a === 'function') as Callback | undefined
const optionsIn = (rest: unknown[]) =>
  (rest.find((a) => typeof a === 'object' && a !== null && !Array.isArray(a)) as Options | undefined) ?? {}

// exec and execFile decode the collected output themselves with opts.encoding, so the child they spawn keeps Buffers
// (Node's spawn ignores `encoding`).
const rawOutput = (opts: Options): Options => ({ ...opts, encoding: undefined })

export function exec(command: string, ...rest: unknown[]): ChildProcess {
  const opts = optionsIn(rest)
  const [file = '', ...args] = splitCommand(String(command))
  return collect(spawn(file, args, rawOutput(opts)), opts, String(command), callbackIn(rest))
}

export function execFile(file: string, ...rest: unknown[]): ChildProcess {
  const args = Array.isArray(rest[0]) ? rest[0].map(String) : []
  const opts = optionsIn(rest)
  return collect(spawn(file, args, rawOutput(opts)), opts, [file, ...args].join(' '), callbackIn(rest))
}

// util.promisify(exec) resolves {stdout, stderr} in Node (Heroic's execAsync relies on it), and rejects with an error
// that carries them.
for (const fn of [exec, execFile] as ((...args: any[]) => ChildProcess)[]) {
  Object.defineProperty(fn, promisify.custom, {
    value: (...args: unknown[]) =>
      new Promise((resolve, reject) => {
        fn(...args, (error: Error | null, stdout: unknown, stderr: unknown) =>
          error ? reject(Object.assign(error, { stdout, stderr })) : resolve({ stdout, stderr })
        )
      })
  })
}

// The synchronous calls cannot wait for the host, so they answer only MacShack Play's Wine. For anything else spawnSync
// returns, never throws, as Node does for a binary it cannot start: `error` is the ENOENT error. Unlike Node, status is
// 1 and stdout/stderr are never null, because some of Heroic's callers read stdout.toString() without checking.
export function spawnSync(command: string, argsOrOptions?: unknown, maybeOptions?: unknown) {
  const { args, opts } = parseArgs(argsOrOptions, maybeOptions)
  const file = String(command)
  const play = isPlayWine(file)
  const answer = play ? answerSafely(file, args, mergedEnv(opts.env), cwdOf(opts)) : { code: 1, stderr: 'not available on iOS' }
  const encode = (text = '') => (opts.encoding && opts.encoding !== 'buffer' ? text : Buffer.from(text, 'utf8'))
  const stdout = encode(answer.stdout)
  const stderr = encode(answer.stderr)
  const error = play ? undefined : enoent(file, args)
  return { pid: play ? ++lastPid : 0, output: [null, stdout, stderr], stdout, stderr, status: answer.code, signal: null, error }
}

// execSync and execFileSync throw when the command fails, exactly as Node does: Heroic's only caller,
// getDefaultWine, catches the throw as "no system Wine". The error is spawnSync's ENOENT error, or "Command failed"
// for a non-zero status, with status, signal, output, pid, stdout and stderr on it, as Node's checkExecSyncError does.
function checked(result: ReturnType<typeof spawnSync>, command: string): string | Buffer {
  if (!result.error && result.status === 0) return result.stdout
  const stderr = result.stderr.toString()
  const error = result.error ?? new Error(`Command failed: ${command}${stderr ? '\n' + stderr : ''}`)
  const { error: _error, ...fields } = result
  throw Object.assign(error, fields)
}

export function execSync(command: string, options?: Options): string | Buffer {
  const [file = '', ...args] = splitCommand(String(command))
  return checked(spawnSync(file, args, options), String(command))
}

export function execFileSync(file: string, argsOrOptions?: unknown, maybeOptions?: unknown): string | Buffer {
  const { args, opts } = parseArgs(argsOrOptions, maybeOptions)
  return checked(spawnSync(file, args, opts), [file, ...args].join(' '))
}
