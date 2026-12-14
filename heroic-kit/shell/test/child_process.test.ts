// SPDX-License-Identifier: GPL-3.0-or-later
// The child_process stand-in over a real channel (in-memory streams in place of the socketpair): the store tools go to
// the host, MacShack Play's Wine is answered here or queued for Play, and nothing else exists.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { PassThrough } from 'node:stream'
import { promisify } from 'node:util'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { fromStreams, type Message } from '../channel'
import { gameRequest, isPlayWine, unixToWindows, windowsToUnix } from '../wine'

const wine = '/macshack/play/wine'

// A fresh copy of the stand-in (it keeps its children and pid count in module state) on a fresh channel.
async function setup() {
  vi.resetModules()
  const host = await import('../electron/host')
  const cp = await import('../child_process')
  const input = new PassThrough()
  const output = new PassThrough()
  const sent: Message[] = []
  output.on('data', (chunk: Buffer) => {
    for (const line of chunk.toString('utf8').split('\n').filter(Boolean)) sent.push(JSON.parse(line))
  })
  const channel = fromStreams(input, output)
  host.useChannel(channel)
  const hostSays = (msg: object) => input.write(JSON.stringify(msg) + '\n')
  return { cp, sent, hostSays, input, channel }
}

const closed = (child: NodeJS.EventEmitter) =>
  new Promise<[number | null, string | null]>((resolve) => child.on('close', (code, signal) => resolve([code, signal])))
const tick = () => new Promise((resolve) => setImmediate(resolve))
const output = (stream: NodeJS.ReadableStream) => {
  let text = ''
  stream.setEncoding('utf-8')
  stream.on('data', (data: string) => (text += data))
  return () => text
}

let errors: ReturnType<typeof vi.spyOn>
let pfx: string
beforeEach(() => {
  errors = vi.spyOn(console, 'error').mockImplementation(() => {})
  pfx = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'macshack-cp-')), 'prefixes', 'default')
})
afterEach(() => {
  vi.restoreAllMocks()
})

test('gogdl spawn goes to the host and streams output', async () => {
  const { cp, sent, hostSays } = await setup()
  const child = cp.spawn('./gogdl', ['auth', '--code', 'x'], {
    cwd: '/kit/bin/darwin',
    env: { ...process.env, GOGDL_CONFIG_PATH: '/cfg', DROPPED: undefined }
  })
  expect(child.pid).toBeGreaterThanOrEqual(1000100)
  const stdout = output(child.stdout)
  const events: string[] = []
  child.on('spawn', () => events.push('spawn'))
  child.on('exit', (code, signal) => events.push(`exit ${code} ${signal}`))
  const done = closed(child)
  await tick()
  expect(events).toEqual(['spawn'])
  const spawn = sent.find((msg) => msg.t === 'spawn')!
  expect(spawn).toMatchObject({ bin: 'gogdl', args: ['auth', '--code', 'x'], cwd: '/kit/bin/darwin' })
  expect(spawn.env.GOGDL_CONFIG_PATH).toBe('/cfg')
  expect(spawn.env.HOME).toBe(process.env.HOME)
  expect('DROPPED' in spawn.env).toBe(false)
  expect(Object.values(spawn.env).every((value) => typeof value === 'string')).toBe(true)
  hostSays({ t: 'stdout', id: spawn.id, data: '{"access_token":' })
  hostSays({ t: 'stdout', id: spawn.id, data: '"é"}\n' })
  hostSays({ t: 'exit', id: spawn.id, code: 0 })
  expect(await done).toEqual([0, null])
  expect(stdout()).toBe('{"access_token":"é"}\n')
  expect(events).toEqual(['spawn', 'exit 0 null'])
  expect(child.exitCode).toBe(0)
})

test('legendary and nile go to the host by basename, from any folder', async () => {
  const { cp, sent } = await setup()
  cp.spawn('/Applications/Heroic.app/Contents/Resources/app.asar.unpacked/build/bin/arm64/darwin/legendary', ['status'])
  cp.spawn('nile', ['library', 'sync'])
  await tick()
  expect(sent.filter((msg) => msg.t === 'spawn').map((msg) => msg.bin)).toEqual(['legendary', 'nile'])
})

test('kill sends kill to the host', async () => {
  const { cp, sent, hostSays } = await setup()
  const child = cp.spawn('gogdl', ['download', 'x'])
  const done = closed(child)
  await tick()
  const { id } = sent.find((msg) => msg.t === 'spawn')!
  expect(child.kill()).toBe(true)
  expect(child.killed).toBe(true)
  await tick()
  expect(sent).toContainEqual({ t: 'kill', id, signal: 'SIGTERM' })
  // The host's Python thread ends with 130 when cancelled: Node reports a killed process by its signal.
  hostSays({ t: 'exit', id, code: 130 })
  expect(await done).toEqual([null, 'SIGTERM'])
})

test('an aborted signal kills the child and reports an AbortError, as callRunner expects', async () => {
  const { cp, sent, hostSays } = await setup()
  const abort = new AbortController()
  const child = cp.spawn('legendary', ['install', 'Game'], { signal: abort.signal })
  const errors: Error[] = []
  child.on('error', (error) => errors.push(error))
  const done = closed(child)
  await tick()
  const { id } = sent.find((msg) => msg.t === 'spawn')!
  abort.abort()
  expect(errors.map((error) => error.name)).toEqual(['AbortError'])
  await tick()
  expect(sent).toContainEqual({ t: 'kill', id, signal: 'SIGTERM' })
  hostSays({ t: 'exit', id, code: 130 })
  expect(await done).toEqual([null, 'SIGTERM'])
})

test('wineboot --init exits 0 without the host', async () => {
  const { cp, sent } = await setup()
  const child = cp.spawn(wine, ['wineboot', '--init'], { env: { WINEPREFIX: pfx } })
  expect(await closed(child)).toEqual([0, null])
  expect(sent).toEqual([])
})

test('wineserver -k and --wait exit 0', async () => {
  const { cp } = await setup()
  expect(await closed(cp.spawn('/macshack/play/wineserver', ['--wait']))).toEqual([0, null])
  expect(cp.spawnSync('/macshack/play/wineserver', ['-k'], { env: { WINEPREFIX: pfx } }).status).toBe(0)
})

test('winepath maps C: into the prefix', async () => {
  const { cp } = await setup()
  const child = cp.spawn(wine, ['cmd', '/c', 'winepath', '-u', 'C:\\users\\steamuser\\Saved Games\\X'], {
    env: { WINEPREFIX: pfx }
  })
  const stdout = output(child.stdout)
  expect(await closed(child)).toEqual([0, null])
  expect(stdout()).toBe(`${pfx}/drive_c/users/steamuser/Saved Games/X\n`)
  expect(windowsToUnix(pfx, 'Z:\\Users\\me\\Games')).toBe('/Users/me/Games')
  expect(windowsToUnix(pfx, 'c:/Program Files')).toBe(`${pfx}/drive_c/Program Files`)
  expect(windowsToUnix(pfx, 'D:\\Setup')).toBe(`${pfx}/dosdevices/d:/Setup`)
})

test('winepath expands the cmd variables Epic cloud saves send, in any case', async () => {
  const { cp } = await setup()
  const user = `${pfx}/drive_c/users/steamuser`
  const cases: [string, string][] = [
    ['%USERPROFILE%/Documents', `${user}/Documents`],
    ['%USERPROFILE%', user],
    ['%userprofile%/Saved Games', `${user}/Saved Games`],
    ['%APPDATA%', `${user}/AppData/Roaming`],
    ['%LocalAppData%\\Game', `${user}/AppData/Local/Game`],
    ['%PUBLIC%\\Documents', `${pfx}/drive_c/users/Public/Documents`],
    ['%PROGRAMDATA%/Game', `${pfx}/drive_c/ProgramData/Game`],
    // A lone % in a file name is not a variable.
    ['C:\\Games\\100% Orange Juice', `${pfx}/drive_c/Games/100% Orange Juice`]
  ]
  for (const [windows, unix] of cases) {
    // As Heroic's epic_resolver asks: cmd /c winepath -u <path>.
    const child = cp.spawn(wine, ['cmd', '/c', 'winepath', '-u', windows], { env: { WINEPREFIX: pfx } })
    const stdout = output(child.stdout)
    expect(await closed(child)).toEqual([0, null])
    expect(stdout()).toBe(`${unix}\n`)
  }
  // An unknown variable gives no answer, as winepath gives nothing for a path it cannot map.
  const unknown = cp.spawn(wine, ['cmd', '/c', 'winepath', '-u', '%NOSUCHVAR%\\X'], { env: { WINEPREFIX: pfx } })
  const stdout = output(unknown.stdout)
  expect(await closed(unknown)).toEqual([1, null])
  expect(stdout()).toBe('')
  expect(windowsToUnix(pfx, '%NOSUCHVAR%\\X')).toBe('')
})

test('winepath -w maps back', async () => {
  const { cp } = await setup()
  const child = cp.spawn(wine, ['winepath', '-w', `${pfx}/drive_c/users/steamuser/Documents`], {
    env: { WINEPREFIX: pfx }
  })
  const stdout = output(child.stdout)
  expect(await closed(child)).toEqual([0, null])
  expect(stdout()).toBe('C:\\users\\steamuser\\Documents\n')
  expect(unixToWindows(pfx, '/Users/me/Games/X/')).toBe('Z:\\Users\\me\\Games\\X')
  expect(unixToWindows(pfx, `${pfx}/drive_c`)).toBe('C:\\')
  const sync = cp.spawnSync(wine, ['cmd', '/c', 'winepath', '-w', `${pfx}/drive_c/GOG Games`], {
    env: { WINEPREFIX: pfx },
    encoding: 'utf-8'
  })
  expect(sync.stdout).toBe('C:\\GOG Games\n')
})

test('reg add is queued in macshack-setup.json', async () => {
  const { cp } = await setup()
  const setupFile = path.join(path.dirname(pfx), 'macshack-setup.json')
  const reg = ['reg', 'add', 'HKEY_CLASSES_ROOT\\com.epicgames.launcher', '/f']
  const env = { ...process.env, WINEPREFIX: pfx, WINEDLLOVERRIDES: 'd3d11=n,b' }
  // Heroic fires several of these at once (DLL overrides in a forEach); every one must land.
  const children = [
    cp.spawn(wine, reg, { env }),
    cp.spawn(wine, ['reg', 'delete', 'HKCU\\Software\\Wine\\DllOverrides', '/v', 'd3d9', '/f'], { env }),
    cp.spawn(wine, ['/games/X/setup.exe', '/S'], { env, cwd: '/games/X' })
  ]
  expect(await Promise.all(children.map(closed))).toEqual([
    [0, null],
    [0, null],
    [0, null]
  ])
  const queued = JSON.parse(fs.readFileSync(setupFile, 'utf8'))
  expect(queued.map((entry: any) => entry.argv)).toEqual([
    reg,
    ['reg', 'delete', 'HKCU\\Software\\Wine\\DllOverrides', '/v', 'd3d9', '/f'],
    ['/games/X/setup.exe', '/S']
  ])
  // Only what Heroic set for Wine, not the whole of this process's environment.
  expect(queued[0].env).toEqual({ WINEPREFIX: pfx, WINEDLLOVERRIDES: 'd3d11=n,b' })
  expect(queued[0].cwd).toBe(null)
  expect(queued[2].cwd).toBe('/games/X')
  // Written whole, by rename: no temporary file is left beside it.
  expect(fs.readdirSync(path.dirname(setupFile))).toEqual(['macshack-setup.json'])
})

test("GOG's redistributables are answered, not queued: Play has its own VC++ runtime and no ISI", async () => {
  const { cp } = await setup()
  const setupFile = path.join(path.dirname(pfx), 'macshack-setup.json')
  const redist = path.join(os.homedir(), 'Library', 'Application Support', 'heroic', 'tools', 'redist', 'gog', '__redist')
  const env = { ...process.env, WINEPREFIX: pfx }
  // gog/setup.ts: the script interpreter for a game's install script, a redist's own installer, and msiexec for PhysX.
  const isi = cp.spawn(wine, [path.join(redist, 'ISI', 'scriptinterpreter.exe'), '/VERYSILENT', '/DIR=Z:\\games\\X'], { env })
  const stdout = output(isi.stdout)
  const children = [
    isi,
    cp.spawn(wine, [path.join(redist, 'MSVC2017_x64', 'VC_redist.x64.exe'), '/install', '/quiet'], { env, cwd: redist }),
    cp.spawn(wine, ['msiexec', '/i', path.join(redist, 'PHYSXLEGACY', 'PhysX.msi'), '/qb'], { env })
  ]
  expect(await Promise.all(children.map(closed))).toEqual([
    [0, null],
    [0, null],
    [0, null]
  ])
  expect(stdout()).toMatch(/scriptinterpreter\.exe is one of GOG's redistributables/)
  expect(fs.existsSync(setupFile)).toBe(false)
  // The game's own installer steps (gog-support, outside the redistributables) still go to Play.
  const own = cp.spawn(wine, ['/games/X/support/setup.exe', '/VERYSILENT'], { env })
  expect(await closed(own)).toEqual([0, null])
  expect(JSON.parse(fs.readFileSync(setupFile, 'utf8')).map((entry: any) => entry.argv[0])).toEqual(['/games/X/support/setup.exe'])
})

test('an empty macshack-setup.json is an empty list, as Play leaves it once it has run the steps', async () => {
  const { cp } = await setup()
  const setupFile = path.join(path.dirname(pfx), 'macshack-setup.json')
  fs.mkdirSync(path.dirname(setupFile), { recursive: true })
  for (const empty of ['', '[]\n']) {
    fs.writeFileSync(setupFile, empty)
    const child = cp.spawn(wine, ['reg', 'add', 'HKCU\\Software\\X', '/f'], { env: { WINEPREFIX: pfx } })
    expect(await closed(child)).toEqual([0, null])
    expect(JSON.parse(fs.readFileSync(setupFile, 'utf8')).map((entry: any) => entry.argv[0])).toEqual(['reg'])
  }
})

test('winepath finds a folder that exists whatever case the Windows path gives it', async () => {
  const { cp } = await setup()
  // Windows paths ignore case, the iOS file system does not: Heroic then looks for the folder winepath named.
  fs.mkdirSync(path.join(pfx, 'drive_c/users/steamuser/Documents/My Games'), { recursive: true })
  const child = cp.spawn(wine, ['cmd', '/c', 'winepath', '-u', 'C:\\Users\\STEAMUSER\\documents\\my games\\Saves'], {
    env: { WINEPREFIX: pfx }
  })
  const stdout = output(child.stdout)
  expect(await closed(child)).toEqual([0, null])
  // What exists takes its real case; what does not is kept as given.
  expect(stdout()).toBe(`${pfx}/drive_c/users/steamuser/Documents/My Games/Saves\n`)
  expect(windowsToUnix(pfx, '%userprofile%\\DOCUMENTS')).toBe(`${pfx}/drive_c/users/steamuser/Documents`)
})

test('a game run through Wine (waitforexitandrun) starts in MacShack Play through the host, not the setup list', async () => {
  const { cp, sent, hostSays } = await setup()
  const setupFile = path.join(path.dirname(pfx), 'macshack-setup.json')
  // As Heroic's runWineCommand launches a sideloaded game: the exe, its arguments, the game's folder.
  const env = { ...process.env, WINEPREFIX: pfx, PROTON_VERB: 'waitforexitandrun', MACSHACK_FPS: '30' }
  const child = cp.spawn(wine, ['/games/X/x.exe', '-windowed'], { env, cwd: '/games/X' })
  const done = closed(child)
  await tick()
  const start = sent.find((msg) => msg.t === 'call')!
  expect(start).toMatchObject({
    method: 'game.start',
    params: { kind: 'windows', exe: '/games/X/x.exe', args: ['-windowed'], cwd: '/games/X', prefix: pfx, engine: '' }
  })
  expect(start.params.env).toMatchObject({ MACSHACK_FPS: '30', WINEPREFIX: pfx })
  hostSays({ t: 'result', id: start.id, ok: true, value: { status: 3 } })
  expect(await done).toEqual([3, null])
  expect(fs.existsSync(setupFile)).toBe(false)

  // Heroic's Stop kills the child: the host is asked to quit the game, and the end reports the signal.
  const second = cp.spawn(wine, ['/games/X/x.exe'], { env, cwd: '/games/X' })
  const secondDone = closed(second)
  await tick()
  const secondStart = sent.filter((msg) => msg.t === 'call' && msg.method === 'game.start')[1]
  expect(second.kill()).toBe(true)
  await tick()
  const quit = sent.find((msg) => msg.t === 'call' && msg.method === 'game.quit')!
  expect(quit).toBeDefined()
  hostSays({ t: 'result', id: quit.id, ok: true, value: null })
  hostSays({ t: 'result', id: secondStart.id, ok: true, value: { status: 0 } })
  expect(await secondDone).toEqual([null, 'SIGTERM'])
})

test('MacShack Play (D3DMetal) is a Play Wine too', () => {
  for (const name of ['wine', 'wine64', 'wineserver']) expect(isPlayWine(`/macshack/play/d3dm/${name}`)).toBe(true)
  expect(isPlayWine('/macshack/play/d3dm/other')).toBe(false)
  expect(isPlayWine('/macshack/play/d3dm')).toBe(false)
})

test('a game on MacShack Play (D3DMetal) asks for the d3dm engine', async () => {
  expect(gameRequest('/macshack/play/d3dm/wine', ['C:\\g\\x.exe', '-w'], { WINEPREFIX: '/p' }, '/g').engine).toBe('d3dm')
  expect(gameRequest('/macshack/play/wine', ['C:\\g\\x.exe', '-w'], { WINEPREFIX: '/p' }, '/g').engine).toBe('')
  // Through the stand-in, as Heroic starts a sideloaded game with the Wine chosen in its Wine tab.
  const { cp, sent, hostSays } = await setup()
  const env = { ...process.env, WINEPREFIX: pfx, PROTON_VERB: 'waitforexitandrun' }
  const child = cp.spawn('/macshack/play/d3dm/wine', ['/games/X/x.exe'], { env, cwd: '/games/X' })
  const done = closed(child)
  await tick()
  const start = sent.find((msg) => msg.t === 'call')!
  expect(start).toMatchObject({ method: 'game.start', params: { kind: 'windows', exe: '/games/X/x.exe', engine: 'd3dm' } })
  hostSays({ t: 'result', id: start.id, ok: true, value: { status: 0 } })
  expect(await done).toEqual([0, null])
})

test('df answers with the host\'s free space as Settings counts it, as Heroic\'s install dialog reads df', async () => {
  const { cp, sent, hostSays } = await setup()
  // Heroic's getDiskInfo_unix (src/backend/utils/filesystem/unix.ts) over its genericSpawnWrapper, which listens for close.
  const diskInfo = async (folder: string) => {
    const child = cp.spawn('df', ['-P', '-k', folder], {})
    child.stdout.setEncoding('utf-8')
    let stdout = ''
    child.stdout.on('data', (data: string) => (stdout += data))
    await new Promise((resolve) => child.on('close', resolve))
    const [, totalSpaceKiBStr, , freeSpaceKiBStr] = stdout.split('\n')[1].split(/\s+/)
    return { totalSpace: Number(totalSpaceKiBStr ?? 0) * 1024, freeSpace: Number(freeSpaceKiBStr ?? 0) * 1024 }
  }
  const info = diskInfo('/home/Games/Heroic')
  await tick()
  const ask = sent.find((msg) => msg.t === 'call')!
  expect(ask).toMatchObject({ method: 'disk.space', params: { path: '/home/Games/Heroic' } })
  // 256 GB with 14 GB free once iOS purges what it may (the iPad's Settings), though statvfs had less.
  hostSays({ t: 'result', id: ask.id, ok: true, value: { total: 256 * 2 ** 30, free: 14 * 2 ** 30 } })
  expect(await info).toEqual({ totalSpace: 256 * 2 ** 30, freeSpace: 14 * 2 ** 30 })

  // df -P without -k counts 512-byte blocks; a failed host call is df's own failure, exit 1, never a throw.
  const plain = cp.spawn('df', ['-P', '/x'])
  const plainOut = output(plain.stdout)
  const plainDone = closed(plain)
  await tick()
  const second = sent.filter((msg) => msg.t === 'call')[1]
  hostSays({ t: 'result', id: second.id, ok: true, value: { total: 4096, free: 1024 } })
  expect(await plainDone).toEqual([0, null])
  expect(plainOut().split('\n')[0].split(/\s+/)[1]).toBe('512-blocks')
  expect(plainOut().split('\n')[1].split(/\s+/).slice(1, 5)).toEqual(['8', '6', '2', '75%'])
  const failing = cp.spawn('df', ['-P', '-k', '/gone'])
  const failingErr = output(failing.stderr)
  const failingDone = closed(failing)
  await tick()
  const third = sent.filter((msg) => msg.t === 'call')[2]
  hostSays({ t: 'result', id: third.id, ok: false, error: 'no such file' })
  expect(await failingDone).toEqual([1, null])
  expect(failingErr()).toBe('df: /gone: no such file\n')
})

test('unknown binary emits ENOENT', async () => {
  const { cp, sent } = await setup()
  const child = cp.spawn('sysctl', ['-n', 'vm.pagesize'])
  const got: any[] = []
  child.on('error', (error) => got.push(error))
  child.on('spawn', () => got.push('spawn'))
  expect(got).toEqual([])
  expect(await closed(child)).toEqual([-2, null])
  expect(got).toHaveLength(1)
  expect(got[0]).toMatchObject({ code: 'ENOENT', errno: -2, syscall: 'spawn sysctl', path: 'sysctl' })
  expect(child.pid).toBeUndefined()
  expect(sent).toEqual([])
})

test('an error nobody listens for is logged, and close still comes (no throw)', async () => {
  const { cp } = await setup()
  // Heroic's genericSpawnWrapper listens only for close.
  const child = cp.spawn('vm_stat')
  const stdout = output(child.stdout)
  expect(await closed(child)).toEqual([-2, null])
  expect(stdout()).toBe('')
  expect(errors).toHaveBeenCalled()
})

test('a spawn on a closed channel, or with no host, ends with an error and exit -2', async () => {
  const { cp, input } = await setup()
  input.end()
  await tick()
  const child = cp.spawn('gogdl', ['--version'])
  const got: Error[] = []
  child.on('error', (error) => got.push(error))
  expect(await closed(child)).toEqual([-2, null])
  expect(got).toHaveLength(1)

  vi.resetModules()
  const alone = await import('../child_process')
  expect(await closed(alone.spawn('nile', ['--version']))).toEqual([-2, null])
})

test('the channel closing ends the children still running', async () => {
  const { cp, input } = await setup()
  const child = cp.spawn('legendary', ['list'])
  child.on('error', () => {})
  const done = closed(child)
  await tick()
  input.end()
  expect(await done).toEqual([-2, null])
})

test('exec and execFile promisify to {stdout, stderr}, as Heroic awaits them', async () => {
  const { cp, sent, hostSays } = await setup()
  const execAsync = promisify(cp.exec)
  await expect(execAsync('mdfind kMDItemCFBundleIdentifier = "*.wine"')).rejects.toMatchObject({ code: 'ENOENT' })
  const execFileAsync = promisify(cp.execFile) as (...args: unknown[]) => Promise<unknown>
  await expect(
    execFileAsync(wine, ['winepath', '-u', 'C:\\x'], { env: { WINEPREFIX: pfx } })
  ).resolves.toEqual({ stdout: `${pfx}/drive_c/x\n`, stderr: '' })

  const version = execAsync("'/some dir/gogdl' --version")
  await tick()
  const spawn = sent.find((msg) => msg.t === 'spawn')!
  expect(spawn).toMatchObject({ bin: 'gogdl', args: ['--version'] })
  hostSays({ t: 'stdout', id: spawn.id, data: '1.1.2\n' })
  hostSays({ t: 'exit', id: spawn.id, code: 0 })
  await expect(version).resolves.toEqual({ stdout: '1.1.2\n', stderr: '' })

  const failed = execAsync('legendary status')
  await tick()
  const second = sent.filter((msg) => msg.t === 'spawn')[1]
  hostSays({ t: 'stderr', id: second.id, data: 'not logged in' })
  hostSays({ t: 'exit', id: second.id, code: 1 })
  await expect(failed).rejects.toMatchObject({ code: 1, stderr: 'not logged in' })
})

test('execFile with an encoding collects a tool\'s output as a string', async () => {
  const { cp, sent, hostSays } = await setup()
  const execFileAsync = promisify(cp.execFile) as (...args: unknown[]) => Promise<unknown>
  const version = execFileAsync('gogdl', ['--version'], { encoding: 'utf8' })
  await tick()
  const { id } = sent.find((msg) => msg.t === 'spawn')!
  hostSays({ t: 'stdout', id, data: '1.1.2\n' })
  hostSays({ t: 'stderr', id, data: 'é' })
  hostSays({ t: 'exit', id, code: 0 })
  await expect(version).resolves.toEqual({ stdout: '1.1.2\n', stderr: 'é' })
})

test('spawnSync answers Wine and returns an error for anything else, without throwing', async () => {
  const { cp } = await setup()
  const other = cp.spawnSync('du', ['-sk', '/x'])
  expect(other.status).toBe(1)
  expect(other.error).toMatchObject({ code: 'ENOENT', syscall: 'spawn du' })
  expect(other.stderr.toString()).toBe('not available on iOS')
  expect(Buffer.isBuffer(other.stdout)).toBe(true)
  expect(cp.spawnSync('pgrep', ['-x', 'Steam'], { encoding: 'utf-8' }).stdout).toBe('')
  const play = cp.spawnSync('/macshack/play/wineserver', ['-k'])
  expect([play.status, play.error]).toEqual([0, undefined])
})

test('execSync throws on failure as Node does, and Heroic catches it (getDefaultWine)', async () => {
  const { cp } = await setup()
  // Heroic's getDefaultWine, its only execSync caller.
  function getDefaultWine() {
    const defaultWine = { bin: '', name: 'Default Wine - Not Found', type: 'wine' }
    try {
      defaultWine.bin = cp.execSync('which wine').toString().split('\n')[0]
      defaultWine.name = cp.execSync('wine --version').toString().split('\n')[0]
      return defaultWine
    } catch {
      return defaultWine
    }
  }
  expect(getDefaultWine()).toEqual({ bin: '', name: 'Default Wine - Not Found', type: 'wine' })
  let thrown: any
  try {
    cp.execSync('which wine')
  } catch (error) {
    thrown = error
  }
  expect(thrown).toMatchObject({ code: 'ENOENT', status: 1 })
  expect(thrown.stderr.toString()).toBe('not available on iOS')
  expect(Buffer.isBuffer(thrown.stdout)).toBe(true)
  // A Wine command that fails is "Command failed" with its status, as Node gives for a non-zero exit.
  expect(() => cp.execFileSync(wine, ['winepath', '-u', 'C:\\x'])).toThrow(
    expect.objectContaining({ message: expect.stringContaining('Command failed'), status: 1 })
  )
  expect(cp.execSync(`'${wine}' winepath -u 'Z:\\tmp'`, { env: { WINEPREFIX: pfx }, encoding: 'utf8' })).toBe('/tmp\n')
})
