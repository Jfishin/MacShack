// SPDX-License-Identifier: GPL-3.0-or-later
// Starts an unpacked kit's backend the way MacShack's host does and checks that it gets as far as asking for Heroic's
// page. A fake host: it runs backend/main.js on the given Node with --jitless (MacShack's Node always has it on iOS,
// which turns WebAssembly off), gives it the channel on fd 3 and the host's environment, answers its calls (a screen
// size, an empty Keychain, dialogs dismissed), and answers every spawn of gogdl, legendary or nile with exit 1. It
// passes when `call page.load` arrives within the time allowed, Node then stays up and goes quiet (an uncaughtException
// loop holds a whole core for good), and Node's output has no WebAssembly failure beyond the one-line note of
// heroic-kit/shell/early.ts. The screen is an iPhone's in landscape (iphone), or an iPad 11"'s in portrait
// (ipad-portrait). Heroic, with no Zoom setting yet, must also ask for its page zoom: on the iPhone at 80% (the
// stand-in's iPhone default) through Heroic's rule for screens under 1200 points, on the iPad at 1 (the stand-in reports
// the screen in landscape, 1210 points wide).
// Run by heroic-kit/test_start.sh:   node start_check.mjs <node> <kitDir> <homeDir> <iphone|ipad-portrait> [seconds, default 20]
import { execFileSync, spawn } from 'node:child_process'
import fs from 'node:fs'

const [node, kit, home, device, allowed = '20'] = process.argv.slice(2)
if (!node || !kit || !home || !['iphone', 'ipad-portrait'].includes(device)) {
  console.error('usage: node start_check.mjs <node> <kitDir> <homeDir> <iphone|ipad-portrait> [seconds]')
  process.exit(2)
}
fs.mkdirSync(`${home}/tmp`, { recursive: true })
const t0 = Date.now()
const ts = () => `${((Date.now() - t0) / 1000).toFixed(1)}s`
const child = spawn(node, ['--jitless', 'main.js', '--console'], {
  cwd: `${kit}/backend`,
  stdio: ['ignore', 'pipe', 'pipe', 'pipe'],
  env: {
    PATH: '/usr/bin:/bin',
    HOME: home,
    TMPDIR: `${home}/tmp/`,
    MACSHACK_CHANNEL_FD: '3',
    MACSHACK_PLAY_WINE: '/macshack/play/wine'
  }
})
const channel = child.stdio[3]
const send = (msg) => channel.write(JSON.stringify(msg) + '\n')
let output = ''
let exited = null
child.stdout.on('data', (d) => (output += d))
child.stderr.on('data', (d) => (output += d))
child.on('exit', (code, signal) => {
  exited = signal ?? code
  console.log(ts(), 'node ended', exited)
  if (!settling) finish(`Node ended (${exited}) before page.load`)
})

function finish(failure) {
  child.kill('SIGKILL')
  if (failure) {
    console.log(`Node's output (last 3000 characters):\n${output.slice(-3000)}`)
    console.log(`FAIL: ${failure}`)
    process.exit(1)
  }
  console.log('heroic kit start ok')
  process.exit(0)
}

// Node's CPU time so far in seconds, from ps (m:ss.cc, or h:mm:ss.cc).
function cpuSeconds() {
  const text = execFileSync('ps', ['-o', 'time=', '-p', String(child.pid)], { encoding: 'utf8' }).trim()
  return text.split(':').reduce((total, part) => total * 60 + Number(part), 0)
}

// An iPhone 17 in landscape, and the factor Heroic's 80% comes to there: its zoom level is (0.8 * 874 / 1200 - 1) / 0.2
// (main.ts, processZoomForScreen), which Electron makes 1.2 to the power of the level. An iPad 11" in portrait, as the
// host reports it then: Heroic's 100% on 1210 points is level 0, a factor of 1.
const screen = device === 'iphone' ? { width: 874, height: 402, phone: true } : { width: 834, height: 1210, phone: false }
const expectedFactor = device === 'iphone' ? 1.2 ** ((0.8 * (874 / 1200) - 1) / 0.2) : 1
const zooms = []

let buffer = ''
channel.on('data', (data) => {
  buffer += data
  for (let i; (i = buffer.indexOf('\n')) >= 0; ) {
    const msg = JSON.parse(buffer.slice(0, i))
    buffer = buffer.slice(i + 1)
    if (msg.t === 'call') {
      console.log(ts(), 'call', msg.method)
      if (msg.method === 'page.zoom') zooms.push(msg.params?.factor)
      const value =
        msg.method === 'screen.size' ? screen : msg.method === 'dialog.message' ? { response: 0 } : null
      send({ t: 'result', id: msg.id, ok: true, value })
      if (msg.method === 'page.load') settle()
    } else if (msg.t === 'spawn') {
      console.log(ts(), 'spawn', msg.bin)
      setTimeout(() => send({ t: 'exit', id: msg.id, code: 1 }), 50)
    }
  }
})

// After page.load Heroic still has start-up work (without the JIT, its first logged error parses the bundle's source
// map for seconds), so Node only has to go quiet at some point: a 2-second stretch at under half a core within 20 s.
// An uncaughtException loop never does.
let settling = false
const windowMs = 2000
const quietWithinMs = 20000
function settle() {
  if (settling) return
  settling = true
  clearTimeout(deadline)
  const start = Date.now()
  let before = cpuSeconds()
  const check = setInterval(() => {
    if (exited !== null) return finish(`Node ended (${exited}) after page.load`)
    const now = cpuSeconds()
    const used = now - before
    before = now
    console.log(ts(), `Node used ${used.toFixed(2)} s of CPU in ${windowMs / 1000} s`)
    if (used < windowMs / 1000 / 2) {
      clearInterval(check)
      if (output.includes('Unhandled promise rejection: ReferenceError: WebAssembly is not defined')) {
        return finish("something other than undici's llhttp needs WebAssembly")
      }
      if (zooms.length === 0 || zooms.some((f) => Math.abs(f - expectedFactor) >= 0.001)) {
        return finish(`not page.zoom ${expectedFactor.toFixed(4)} on the ${device}'s first start (page.zoom asked: ${JSON.stringify(zooms)})`)
      }
      console.log(ts(), `${device}: page.zoom ${zooms.map((f) => f.toFixed(4)).join(', ')}`)
      return finish(null)
    }
    if (Date.now() - start >= quietWithinMs) {
      finish(`Node kept a core busy for ${quietWithinMs / 1000} s after page.load (an uncaughtException loop?)`)
    }
  }, windowMs)
}

const deadline = setTimeout(() => {
  let busy = ''
  if (exited === null) busy = ` (Node used ${cpuSeconds().toFixed(1)} s of CPU in ${allowed} s)`
  finish(`no page.load within ${allowed} s${busy}`)
}, Number(allowed) * 1000)
