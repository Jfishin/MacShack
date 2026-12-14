// SPDX-License-Identifier: GPL-3.0-or-later
// Presses Play on two installed GOG games in an unpacked kit's backend and checks that each reaches MacShack's
// host_start_game as MacShack Play needs it: a Windows game (a dummy .exe in a folder) as kind "windows" with its exe,
// folder and Heroic's prefix for it, after Heroic's GOG setup step was queued for Play in macshack-setup.json; a Mac game
// (a dummy X.app/Contents/MacOS/X, the install folder being the .app itself, as DREDGE's is) as kind "mac" with that
// executable. No network and no credentials: Heroic's stores are written as Heroic writes them (gog_store's config and
// installed list, the library cache, gogdl's manifest, each game's goggame-<id>.info, the Windows game's settings with an
// environment variable and Show FPS, which must reach the request, and MacShack Play (D3DMetal) as its Wine), and the
// fake host runs every gogdl and legendary call on the kit's own Python stand-ins (launch_check.py), where a game start
// is recorded instead of started, with the Mac's pycryptodomex (build/heroic-kit/python-mac) for legendary; each tool's
// exit is printed. Node is told the D3DMetal engine is installed (MACSHACK_PLAY_D3DM=1), so Heroic offers both of
// MacShack Play's engines and the Windows game asks Play for D3DMetal; with --no-d3dm it is not, so Heroic offers
// MacShack Play alone and the game's stored D3DMetal falls back to it. Then two installed Epic games, launched through
// legendary in offline mode: the Windows game as kind "windows" with legendary's install folder as its root, Heroic's
// prefix for it and Epic's arguments, after Heroic's Epic registry step was queued for Play; the Mac game as kind "mac"
// with the executable inside its .app. Then one installed Amazon game, launched through nile: as kind "windows" with its
// install folder as its root, Heroic's prefix for it, fuel.json's arguments and the Amazon variables nile sets, after
// both of fuel.json's PostInstall steps were queued for Play (the one whose file is missing too); nile's call ends
// with the game.
// Run by heroic-kit/test_launch.sh:   node launch_check.mjs <node> <kitDir> <homeDir> [--no-d3dm]
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const [node, kit, home, ...flags] = process.argv.slice(2)
if (!node || !kit || !home || flags.some((flag) => flag !== '--no-d3dm')) {
  console.error('usage: node launch_check.mjs <node> <kitDir> <homeDir> [--no-d3dm]')
  process.exit(2)
}
const d3dm = !flags.includes('--no-d3dm')
const here = path.dirname(fileURLToPath(import.meta.url))
const python = process.env.PYTHON || 'python3'
// legendary's AES, which MacShack embeds in the app on iOS (never in the kit): python/fetch_tools.sh puts the Mac's
// here.
const macPackages = path.join(here, '..', 'build', 'heroic-kit', 'python-mac')
const starts = path.join(home, 'starts.jsonl')
const t0 = Date.now()
const ts = () => `${((Date.now() - t0) / 1000).toFixed(1)}s`
const writeJson = (file, value) => {
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file, JSON.stringify(value, null, 2))
}

// The two installed games, as Heroic stores them after a gogdl download.
const games = path.join(home, 'Games', 'Heroic')
const heroic = path.join(home, 'Library', 'Application Support', 'heroic')
const win = { id: '1000000001', title: 'Fake Windows Game', folder: 'Fake Windows Game', platform: 'windows' }
const mac = { id: '1000000002', title: 'FakeMac', folder: 'FakeMac.app', platform: 'osx' }
win.path = path.join(games, win.folder)
mac.path = path.join(games, mac.folder)
writeJson(path.join(win.path, `goggame-${win.id}.info`), {
  gameId: win.id,
  name: win.title,
  playTasks: [{ isPrimary: true, type: 'FileTask', path: 'Bin\\Game.exe', workingDir: 'Bin', arguments: '-windowed' }]
})
fs.mkdirSync(path.join(win.path, 'Bin'), { recursive: true })
fs.writeFileSync(path.join(win.path, 'Bin', 'Game.exe'), 'MZ')
writeJson(path.join(mac.path, 'Contents', 'Resources', `goggame-${mac.id}.info`), {
  gameId: mac.id,
  name: mac.title,
  playTasks: [{ isPrimary: true, type: 'FileTask', path: 'Contents/MacOS/FakeMac' }]
})
fs.mkdirSync(path.join(mac.path, 'Contents', 'MacOS'), { recursive: true })
fs.writeFileSync(path.join(mac.path, 'Contents', 'MacOS', 'FakeMac'), '')
fs.chmodSync(path.join(mac.path, 'Contents', 'MacOS', 'FakeMac'), 0o755)
const installed = (game) => ({
  appName: game.id,
  platform: game.platform,
  executable: '',
  install_path: game.path,
  install_size: '1 MiB',
  is_dlc: false,
  version: '1.0',
  buildId: '1',
  language: 'en-US',
  installedDLCs: []
})
const info = (game) => ({
  app_name: game.id,
  runner: 'gog',
  title: game.title,
  folder_name: game.folder,
  canRunOffline: true,
  is_installed: true,
  is_mac_native: game.platform === 'osx',
  is_linux_native: false,
  art_cover: '',
  art_square: '',
  install: installed(game)
})
writeJson(path.join(heroic, 'gog_store', 'config.json'), { isLoggedIn: true })
writeJson(path.join(heroic, 'gog_store', 'installed.json'), { installed: [installed(win), installed(mac)] })
writeJson(path.join(heroic, 'store_cache', 'gog_library.json'), { games: [info(win), info(mac)] })
// gogdl's manifest for the Windows game: a v2 game whose product has a setup step (a temporary executable), which
// Heroic's GOG setup runs through Wine before the first launch and MacShack queues for Play.
writeJson(path.join(heroic, 'gogdlConfig', 'heroic_gogdl', 'manifests', win.id), {
  version: 2,
  baseProductId: win.id,
  products: [{ productId: win.id, name: win.title, temp_executable: 'setup_fake.exe' }],
  dependencies: [],
  scriptInterpreter: false
})
// The Windows game's own settings, as the game page stores them: an environment variable for MacShack Play (Advanced,
// Wrapper & environment), Show FPS, which Heroic turns into MTL_HUD_ENABLED=1 on a Mac, and MacShack Play (D3DMetal)
// chosen in its Wine tab.
const d3dmWine = {
  bin: '/macshack/play/d3dm/wine',
  name: 'MacShack Play (D3DMetal)',
  type: 'wine',
  wineserver: '/macshack/play/d3dm/wineserver'
}
writeJson(path.join(heroic, 'GamesConfig', `${win.id}.json`), {
  [win.id]: { enviromentOptions: [{ key: 'MACSHACK_FPS', value: '30' }], showFps: true, wineVersion: d3dmWine }
})

// Two installed Epic games, as legendary and Heroic store them after a legendary download: legendary's installed.json
// and each game's metadata (what Heroic's library reads), a sign-in with an account id and a display name and no
// tokens, and each game's settings with offline mode on, so legendary launches without asking Epic for anything and
// passes an empty exchange code. The Windows game starts two folders below its install folder (Bin/Win64), as Unreal
// games do: its request names the install folder as its root. Heroic's cached install info for it (no prerequisites)
// keeps its first-launch setup from asking Epic too.
const legendaryConfig = path.join(heroic, 'legendaryConfig', 'legendary')
const epicWin = {
  app: 'f00dfeed000000000000000000000001',
  title: 'Fake Epic Windows Game',
  folder: 'FakeEpicWindowsGame',
  platform: 'Windows',
  executable: 'Bin/Win64/Game.exe',
  namespace: 'fakeepicwindowsnamespace'
}
const epicMac = {
  app: 'f00dfeed000000000000000000000002',
  title: 'Fake Epic Mac Game',
  folder: 'FakeEpicMacGame',
  platform: 'Mac',
  executable: 'FakeEpicMac.app/Contents/MacOS/FakeEpicMac',
  namespace: 'fakeepicmacnamespace'
}
const legendaryInstalled = {}
for (const game of [epicWin, epicMac]) {
  game.path = path.join(games, game.folder)
  game.exe = path.join(game.path, game.executable)
  fs.mkdirSync(path.dirname(game.exe), { recursive: true })
  fs.writeFileSync(game.exe, game.platform === 'Windows' ? 'MZ' : '')
  fs.chmodSync(game.exe, 0o755)
  legendaryInstalled[game.app] = {
    app_name: game.app,
    title: game.title,
    version: '1.0',
    install_path: game.path,
    executable: game.executable,
    platform: game.platform,
    install_size: 1048576,
    can_run_offline: true,
    requires_ot: false,
    is_dlc: false,
    launch_parameters: '',
    manifest_path: '',
    base_urls: [],
    install_tags: [],
    egl_guid: ''
  }
  writeJson(path.join(legendaryConfig, 'metadata', `${game.app}.json`), {
    app_name: game.app,
    app_title: game.title,
    asset_infos: {
      [game.platform]: { app_name: game.app, asset_id: game.app, build_version: '1.0', catalog_item_id: 'fakecatalogitem', label_name: 'Live', namespace: game.namespace, metadata: {} }
    },
    base_urls: [],
    metadata: {
      id: 'fakecatalogitem',
      namespace: game.namespace,
      title: game.title,
      description: game.title,
      developer: 'Fake',
      keyImages: [],
      categories: [{ path: 'games' }, { path: 'applications' }],
      customAttributes: { CanRunOffline: { type: 'STRING', value: 'true' }, FolderName: { type: 'STRING', value: game.folder } },
      releaseInfo: [{ appId: game.app, platform: [game.platform] }]
    }
  })
  writeJson(path.join(heroic, 'GamesConfig', `${game.app}.json`), { [game.app]: { offlineMode: true } })
}
writeJson(path.join(legendaryConfig, 'installed.json'), legendaryInstalled)
writeJson(path.join(legendaryConfig, 'user.json'), { account_id: 'fakeaccountid0000000000000000001', displayName: 'Fake Player' })
writeJson(path.join(heroic, 'store_cache', 'legendary_install_info.json'), {
  [epicWin.app]: { game: { app_name: epicWin.app, title: epicWin.title }, manifest: { disk_size: 1048576, download_size: 1048576 } },
  __timestamp: { [epicWin.app]: new Date().toISOString() }
})

// One installed Amazon game, as nile and Heroic store them after a nile install: nile's installed.json, library.json and
// current_user.json (the display name nile's launcher reads) under <heroic>/nile_config/nile, an empty SDK folder (nile
// fetches Amazon's SDK on start unless it exists, and the check has no network), Heroic's library cache, and the game's
// settings (MacShack Play (D3DMetal), one environment variable). fuel.json is the install's launch description: the
// game, and a PostInstall step each for a file that is there and one that is not.
const nileConfig = path.join(heroic, 'nile_config', 'nile')
const amazon = { id: 'amzn1.adg.product.fake0001', title: 'Fake Amazon Game', sku: 'FAKE-SKU-0001', folder: 'FakeAmazonGame' }
amazon.path = path.join(games, amazon.folder)
fs.mkdirSync(path.join(amazon.path, 'Redist'), { recursive: true })
fs.writeFileSync(path.join(amazon.path, 'Game.exe'), 'MZ')
fs.writeFileSync(path.join(amazon.path, 'Redist', 'vc_redist.x64.exe'), 'MZ')
writeJson(path.join(amazon.path, 'fuel.json'), {
  SchemaVersion: 2,
  Main: { Command: 'Game.exe', Args: ['-x'] },
  PostInstall: [{ Command: 'Redist/vc_redist.x64.exe', Args: ['/quiet'] }, { Command: 'Redist/missing.exe' }]
})
const amazonLibrary = [{
  id: 'fakeentitlement0001',
  product: {
    id: amazon.id,
    title: amazon.title,
    sku: amazon.sku,
    productDetail: { iconUrl: '', details: { developer: 'Fake', genres: [], releaseDate: '2020-01-01', screenshots: [], shortDescription: amazon.title } }
  }
}]
writeJson(path.join(nileConfig, 'installed.json'), [{ id: amazon.id, version: '1', path: amazon.path, size: 1 }])
writeJson(path.join(nileConfig, 'library.json'), amazonLibrary)
writeJson(path.join(nileConfig, 'current_user.json'), { name: 'Fake Player', user_id: 'fakeuserid0001' })
fs.mkdirSync(path.join(nileConfig, 'SDK', 'Amazon Games Services'), { recursive: true })
writeJson(path.join(heroic, 'GamesConfig', `${amazon.id}.json`), {
  [amazon.id]: { enviromentOptions: [{ key: 'MACSHACK_AMAZON', value: 'yes' }], wineVersion: d3dmWine }
})
fs.mkdirSync(path.join(home, 'tmp'), { recursive: true })

const child = spawn(node, ['--jitless', 'main.js', '--console'], {
  cwd: `${kit}/backend`,
  stdio: ['ignore', 'pipe', 'pipe', 'pipe'],
  env: {
    PATH: '/usr/bin:/bin',
    HOME: home,
    TMPDIR: `${home}/tmp/`,
    MACSHACK_CHANNEL_FD: '3',
    MACSHACK_PLAY_WINE: '/macshack/play/wine',
    ...(d3dm ? { MACSHACK_PLAY_D3DM: '1' } : {})
  }
})
const channel = child.stdio[3]
const send = (msg) => channel.write(JSON.stringify(msg) + '\n')
let output = ''
child.stdout.on('data', (d) => (output += d))
child.stderr.on('data', (d) => (output += d))
child.on('exit', (code, signal) => finish(`Node ended (${signal ?? code})`))

function finish(failure) {
  child.removeAllListeners('exit')
  child.kill('SIGKILL')
  for (const tool of tools) tool.kill('SIGKILL')
  if (process.env.LAUNCH_CHECK_LOG) fs.writeFileSync(process.env.LAUNCH_CHECK_LOG, output)
  if (failure) {
    console.log(`Node's output (last 4000 characters):\n${output.slice(-4000)}`)
    console.log(`FAIL: ${failure}`)
    process.exit(1)
  }
  console.log('heroic kit launch ok')
  process.exit(0)
}

const tools = new Set()
const exits = []

// A store tool call, as MacShack's host runs it: the kit's Python, output and exit passed back.
function runTool(msg) {
  // -B: no __pycache__ in the kit's folder, which the test removes when it ends.
  const script = path.join(here, 'launch_check.py')
  const tool = spawn(python, ['-I', '-B', script, path.join(kit, 'python'), starts, macPackages], {
    stdio: ['pipe', 'pipe', 'pipe']
  })
  tools.add(tool)
  tool.on('exit', () => tools.delete(tool))
  tool.stdin.end(JSON.stringify({ id: msg.id, bin: msg.bin, args: msg.args, env: msg.env }))
  tool.stdout.on('data', (d) => send({ t: 'stdout', id: msg.id, data: d.toString('utf8') }))
  tool.stderr.on('data', (d) => send({ t: 'stderr', id: msg.id, data: d.toString('utf8') }))
  tool.on('close', (code) => {
    console.log(ts(), 'exit', msg.bin, msg.args.filter((a) => !a.startsWith('/')).join(' '), code ?? 1)
    exits.push({ bin: msg.bin, args: msg.args, code: code ?? 1 })
    send({ t: 'exit', id: msg.id, code: code ?? 1 })
  })
}

const results = new Map()
let buffer = ''
channel.on('data', (data) => {
  buffer += data
  for (let i; (i = buffer.indexOf('\n')) >= 0; ) {
    const msg = JSON.parse(buffer.slice(0, i))
    buffer = buffer.slice(i + 1)
    if (msg.t === 'call') {
      const value =
        msg.method === 'screen.size' ? { width: 1366, height: 1024 } : msg.method === 'dialog.message' ? { response: 0 } : null
      if (msg.method === 'dialog.message') console.log(ts(), 'dialog:', msg.params?.title, '-', msg.params?.message)
      send({ t: 'result', id: msg.id, ok: true, value })
      if (msg.method === 'page.load') void pressPlay()
    } else if (msg.t === 'spawn') {
      console.log(ts(), 'spawn', msg.bin, msg.args.filter((a) => !a.startsWith('/')).join(' '))
      if (msg.bin === 'gogdl' || msg.bin === 'legendary' || msg.bin === 'nile') runTool(msg)
      else {
        // What macshack_run answers for a store tool the kit does not carry.
        send({ t: 'stderr', id: msg.id, data: `MacShack does not include ${msg.bin} yet\n` })
        send({ t: 'exit', id: msg.id, code: 1 })
      }
    } else if (msg.t === 'ipc-result') {
      results.get(msg.id)?.(msg)
    }
  }
})

let nextInvoke = 1
function invoke(channelName, ...args) {
  const id = nextInvoke++
  return new Promise((resolve) => {
    results.set(id, resolve)
    send({ t: 'ipc-invoke', id, channel: channelName, args })
  })
}

const startsSoFar = () =>
  fs.existsSync(starts) ? fs.readFileSync(starts, 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line)) : []

function expect(ok, what) {
  if (!ok) finish(what)
}

async function pressPlay() {
  clearTimeout(deadline)
  deadline = setTimeout(() => finish('the launches did not end within 60 s'), 60000)
  const prefix = path.join(games, 'Prefixes', win.id, 'pfx')

  // The Wine tab's list: MacShack Play first, the default, and MacShack Play (D3DMetal) only with its engine.
  const wines = await invoke('getAlternativeWine')
  const names = JSON.stringify((wines.value ?? []).map((wine) => wine.name))
  console.log(ts(), 'getAlternativeWine', names)
  const wanted = JSON.stringify(d3dm ? ['MacShack Play', 'MacShack Play (D3DMetal)'] : ['MacShack Play'])
  expect(names === wanted, `getAlternativeWine names ${names}, not ${wanted}`)

  console.log(ts(), 'Play:', win.title)
  const first = await invoke('launch', { appName: win.id, runner: 'gog' })
  console.log(ts(), 'launch answered', JSON.stringify(first.value ?? first.error))
  let got = startsSoFar()
  expect(got.length === 1, `the Windows game reached host_start_game ${got.length} times, not once`)
  const w = got[0]
  console.log(ts(), 'host_start_game', JSON.stringify({ ...w, env: `(${Object.keys(w.env).length} variables)` }))
  expect(w.kind === 'windows', `kind ${w.kind}, not windows`)
  expect(w.exe === path.join(win.path, 'Bin', 'Game.exe'), `exe ${w.exe}`)
  expect(JSON.stringify(w.args) === '["-windowed"]', `args ${JSON.stringify(w.args)}`)
  expect(w.cwd === path.join(win.path, 'Bin'), `cwd ${w.cwd}`)
  expect(w.prefix === prefix, `prefix ${w.prefix}, not ${prefix}`)
  expect(w.env.WINEPREFIX === prefix, 'WINEPREFIX in the env')
  expect(typeof w.call === 'number', 'the request names its tool call')
  // The game's D3DMetal choice, or MacShack Play once the engine is gone.
  expect(w.engine === (d3dm ? 'd3dm' : ''), `engine ${JSON.stringify(w.engine)}, not ${d3dm ? 'd3dm' : '""'}`)
  expect(w.env.MACSHACK_FPS === '30' && w.env.MTL_HUD_ENABLED === '1', "the game's own environment and Show FPS reach the request")
  const setupFile = path.join(path.dirname(prefix), 'macshack-setup.json')
  expect(fs.existsSync(setupFile), `no ${setupFile}: Heroic's GOG setup step was not queued`)
  const queued = JSON.parse(fs.readFileSync(setupFile, 'utf8'))
  console.log(ts(), 'macshack-setup.json:', JSON.stringify(queued.map((entry) => entry.argv.map((a) => path.basename(a)))))
  expect(queued.some((entry) => entry.argv[0].endsWith('setup_fake.exe') && entry.argv.includes('/VERYSILENT')),
    "macshack-setup.json lacks the GOG setup step")
  // Heroic's Wine library folders mean nothing for MacShack Play (patch 0005): it logged this for every Wine command.
  expect(!output.includes("Couldn't find all library folders"), 'Heroic still looks for library folders of MacShack Play')

  console.log(ts(), 'Play:', mac.title)
  const second = await invoke('launch', { appName: mac.id, runner: 'gog' })
  console.log(ts(), 'launch answered', JSON.stringify(second.value ?? second.error))
  got = startsSoFar()
  expect(got.length === 2, `the Mac game did not reach host_start_game (${got.length} starts)`)
  const m = got[1]
  console.log(ts(), 'host_start_game', JSON.stringify({ ...m, env: `(${Object.keys(m.env).length} variables)` }))
  expect(m.kind === 'mac', `kind ${m.kind}, not mac`)
  expect(m.exe === path.join(mac.path, 'Contents', 'MacOS', 'FakeMac'), `exe ${m.exe}`)
  expect(m.prefix === null, 'a Mac game has no prefix')
  expect(!('engine' in m), 'a Mac game names no engine')

  // Epic: legendary launches the game with Epic's arguments and returns at once; the call lasts as long as the game.
  console.log(ts(), 'Play:', epicWin.title)
  const third = await invoke('launch', { appName: epicWin.app, runner: 'legendary' })
  console.log(ts(), 'launch answered', JSON.stringify(third.value ?? third.error))
  got = startsSoFar()
  expect(got.length === 3, `the Epic Windows game did not reach host_start_game (${got.length} starts)`)
  const e = got[2]
  const epicPrefix = path.join(games, 'Prefixes', epicWin.app, 'pfx')
  console.log(ts(), 'host_start_game', JSON.stringify({ ...e, env: `(${Object.keys(e.env).length} variables)` }))
  expect(e.kind === 'windows', `kind ${e.kind}, not windows`)
  expect(e.exe === epicWin.exe, `exe ${e.exe}, not ${epicWin.exe}`)
  expect(e.root === epicWin.path, `root ${e.root}, not ${epicWin.path}`)
  expect(e.prefix === epicPrefix, `prefix ${e.prefix}, not ${epicPrefix}`)
  for (const arg of ['-AUTH_LOGIN=unused', '-AUTH_TYPE=exchangecode', `-epicapp=${epicWin.app}`, '-epicenv=Prod', '-EpicPortal',
    `-epicsandboxid=${epicWin.namespace}`])
    expect(e.args.includes(arg), `the Epic game's arguments lack ${arg}: ${JSON.stringify(e.args)}`)
  expect(e.args.includes('-AUTH_PASSWORD='), 'offline: an empty exchange code')
  const epicSetup = path.join(path.dirname(epicPrefix), 'macshack-setup.json')
  expect(fs.existsSync(epicSetup), `no ${epicSetup}: Heroic's Epic setup step was not queued`)
  const epicQueued = JSON.parse(fs.readFileSync(epicSetup, 'utf8'))
  console.log(ts(), 'macshack-setup.json:', JSON.stringify(epicQueued.map((entry) => entry.argv)))
  expect(epicQueued.some((entry) => entry.argv.join(' ') === 'reg add HKEY_CLASSES_ROOT\\com.epicgames.launcher /f'),
    "macshack-setup.json lacks Heroic's Epic registry step")

  console.log(ts(), 'Play:', epicMac.title)
  const fourth = await invoke('launch', { appName: epicMac.app, runner: 'legendary' })
  console.log(ts(), 'launch answered', JSON.stringify(fourth.value ?? fourth.error))
  got = startsSoFar()
  expect(got.length === 4, `the Epic Mac game did not reach host_start_game (${got.length} starts)`)
  const em = got[3]
  console.log(ts(), 'host_start_game', JSON.stringify({ ...em, env: `(${Object.keys(em.env).length} variables)` }))
  expect(em.kind === 'mac', `kind ${em.kind}, not mac`)
  expect(em.exe === epicMac.exe && em.exe.includes('.app/Contents/MacOS/'), `exe ${em.exe}, not ${epicMac.exe}`)
  expect(em.args.includes(`-epicapp=${epicMac.app}`), `the Epic Mac game's arguments: ${JSON.stringify(em.args)}`)

  // Amazon: nile launches the game through Wine as one call that lasts until the game ends.
  console.log(ts(), 'Play:', amazon.title)
  const fifth = await invoke('launch', { appName: amazon.id, runner: 'nile' })
  console.log(ts(), 'launch answered', JSON.stringify(fifth.value ?? fifth.error))
  got = startsSoFar()
  expect(got.length === 5, `the Amazon game did not reach host_start_game (${got.length} starts)`)
  const a = got[4]
  const amazonPrefix = path.join(games, 'Prefixes', amazon.id, 'pfx')
  console.log(ts(), 'host_start_game', JSON.stringify({ ...a, env: `(${Object.keys(a.env).length} variables)` }))
  expect(a.kind === 'windows', `kind ${a.kind}, not windows`)
  expect(a.exe === path.join(amazon.path, 'Game.exe'), `exe ${a.exe}`)
  expect(a.args.includes('-x'), `the Amazon game's arguments lack fuel.json's -x: ${JSON.stringify(a.args)}`)
  expect(a.root === amazon.path, `root ${a.root}, not ${amazon.path}`)
  expect(a.prefix === amazonPrefix, `prefix ${a.prefix}, not ${amazonPrefix}`)
  expect(a.env.WINEPREFIX === amazonPrefix, 'WINEPREFIX in the env')
  expect(a.engine === (d3dm ? 'd3dm' : ''), `engine ${JSON.stringify(a.engine)}`)
  expect(a.env.MACSHACK_AMAZON === 'yes', "the game's own environment reaches the request")
  const sdk = path.join(nileConfig, 'SDK', 'Amazon Games Services')
  const amazonEnv = {
    FUEL_DIR: path.join(sdk, 'Legacy'),
    AMAZON_GAMES_SDK_PATH: path.join(sdk, 'AmazonGamesSDK'),
    AMAZON_GAMES_FUEL_ENTITLEMENT_ID: 'fakeentitlement0001',
    AMAZON_GAMES_FUEL_PRODUCT_SKU: amazon.sku,
    AMAZON_GAMES_FUEL_DISPLAY_NAME: 'Fake Player'
  }
  for (const [key, value] of Object.entries(amazonEnv)) expect(a.env[key] === value, `${key} ${a.env[key]}, not ${value}`)
  const amazonSetup = path.join(path.dirname(amazonPrefix), 'macshack-setup.json')
  expect(fs.existsSync(amazonSetup), `no ${amazonSetup}: Heroic's Amazon setup steps were not queued`)
  const amazonQueued = JSON.parse(fs.readFileSync(amazonSetup, 'utf8'))
  console.log(ts(), 'macshack-setup.json:', JSON.stringify(amazonQueued.map((entry) => entry.argv.map((x) => path.basename(x)))))
  for (const [file, args] of [['Redist/vc_redist.x64.exe', ['/quiet']], ['Redist/missing.exe', []]]) {
    const step = amazonQueued.find((entry) => entry.argv[0] === file || entry.argv[0] === path.join(amazon.path, file))
    expect(step, `macshack-setup.json lacks the PostInstall step ${file}: ${JSON.stringify(amazonQueued)}`)
    expect(JSON.stringify(step.argv.slice(1)) === JSON.stringify(args), `${file}'s arguments ${JSON.stringify(step.argv)}`)
    expect(step.cwd === amazon.path, `${file}'s cwd ${step.cwd}, not ${amazon.path}`)
  }
  // nile's call returned with the game: its exit was reported (the recorded game ends at once, with 0).
  expect(exits.some((x) => x.bin === 'nile' && x.args.includes('launch') && x.code === 0), 'the nile launch call did not exit 0')
  finish(null)
}

let deadline = setTimeout(() => finish('no page.load within 30 s'), 30000)
