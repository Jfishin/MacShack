# heroic-kit (GPL-3.0; see LICENSE)

This folder is not under MacShack's MIT license (../LICENSE): it is GPL-3.0 (`LICENSE`, the text of Heroic's
`COPYING`), and so is the zip it builds. It builds `heroic-kit-<KIT_VERSION>.zip`, which lets MacShack run
[Heroic Games Launcher](https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher)'s own code: its Node backend on
the in-process Node, its React frontend in a web view, and the stores' downloaders (gogdl for GOG, legendary for Epic, nile for Amazon)
on the embedded Python. MacShack downloads the zip separately; nothing in this folder is compiled into or shipped with
the app. Only the maintainer runs the build; people who build MacShack never need it.

Credit: Heroic Games Launcher and heroic-gogdl are by the Heroic Games Launcher team and contributors (GPL-3.0);
[legendary](https://github.com/legendary-gl/legendary), Epic's downloader, is by its authors (GPL-3.0-or-later), and
filelock, which it uses, by its authors (MIT); [nile](https://github.com/imLinguin/nile), Amazon's downloader, is by
imLinguin and contributors (GPL-3.0), with protobuf (BSD-3-Clause), json5 (Apache-2.0) and platformdirs (MIT). The kit builds them unmodified at the pins in `VERSIONS`, apart from
MacShack's changes (`patches/heroic/`). Three are build changes: the backend becomes one file, `backend/main.js`, with
Electron, electron-updater and `child_process`, which cannot exist on iOS, resolved to MacShack's stand-ins in `shell/`;
each build lists the npm files it bundled, for their licenses; and Heroic's preload is built for MacShack's web view
(`macshack/preload.js`, below). The fourth, `0004-macshack-strip.patch`, turns off what cannot work in MacShack and
deletes nothing: Wine search and downloads (GPTK, CrossOver, DXVK, DXMT, winetricks), the Rosetta check, the Wine
manager, the Steam store, non-Steam shortcuts, the tray, the updater, Discord presence, comet and GOG's
GalaxyCommunication. Zoom, Humble Bundle and itch.io are hidden until MacShack runs their games. Each game
gets its own prefix, `<HOME>/Games/Heroic/Prefixes/<game>/pfx`, and first open and About say who packaged it. The fifth,
`0005-macshack-play-runner.patch`, makes MacShack Play's engines Heroic's only Wines: "MacShack Play" at
`/macshack/play/wine`, the default (DXMT), and "MacShack Play (D3DMetal)" at `/macshack/play/d3dm/wine` while MacShack
has installed the D3DMetal engine (it starts Node with `MACSHACK_PLAY_D3DM=1` then). A Windows game's own settings show
the Wine tab with only the engine picker (Wine version), those two entries; a game keeps its choice while it is offered,
and any other stored Wine ("Default Wine - Not Found" included), or D3DMetal once its engine is gone, is MacShack Play.
Heroic's checks for a Wine binary and a prefix folder accept them (patched checks rather than placeholder files:
`/macshack` cannot exist on iOS); DXVK is never installed into a prefix, and the game page offers no prefix browsing.
The sixth, `0006-macshack-play-settings.patch`, puts MacShack Play's settings, the ones MacShack's Steam shows on a game's
Properties > Compatibility, at the top of a Windows game's Advanced tab, above Launch options: three of Heroic's own
cards ("MacShack Play: display", "MacShack Play: compatibility", "MacShack Play: controls") with its own fields, so
every theme styles them. Each setting is one or two of the game's environment variables (the list Wrapper &
environment edits), written by Steam's rules (`shell/play-options.ts`, which a test holds equal to
`host/steam-compat-panel.js`), and they reach MacShack Play with the game as Steam's launch options do. Mac games and
Heroic's global settings show none of it.
`0007-console-top-bar-fits.patch` keeps Console Mode's top bar on screen: one-line labels, the store filters on a row of
their own under Heroic's wide breakpoint, and buttons that wrap rather than run past the edge.
`0008-iphone-edges-and-credit.patch` runs the page under an iPhone's rounded corners and notch (MacShack's web view is
edge to edge) with Heroic's controls kept clear of them by the safe-area insets, and sets MacShack's sidebar credit as
the version line is set.
`0009-macshack-no-winetricks.patch`: Heroic's known fixes (its online list of per-game tweaks) name winetricks
packages for some games (Visual C++ runtimes, d3dcompiler, .NET), which Heroic installs with winetricks before the
game starts. Winetricks is a shell script that needs a Wine binary, cabextract and 7z, none of which exist on iOS, so
Heroic logs the packages it would have installed and starts the game, with no error box. A game that needs one is a
per-game fix in MacShack Play.
`0010-macshack-amazon-log.patch`: when a user signs in to Amazon, Heroic logs nile's sign-in data (the code, its
verifier, the device serial, the client id) in its own log files, which the host does not mask, three times: the
"Running command:" line (its redaction list lacks `--code-verifier`, `--serial` and `--client-id`), "Register data is:"
(info) and "Got register data:" (debug). In MacShack the options' values are redacted in the command line and the two data
lines keep the keys and log `<redacted by MacShack>` for each value. nile's own stderr line naming the client id is
rewritten in `python/macshack_run.py`, so it never reaches Heroic's log.
`0011-webview-fits-screen.patch` fits the store and sign-in pages to the screen. MacShack lays a native web view over
the `<webview>` element at the element's size; in WebKit, Heroic's `height: 100%` there kept the height of the screen
shown before (a long library), so the page's bottom was far below the screen and could not be scrolled to. The page is
now no taller than the screen while one is shown, and the element takes the space left by flex.

Pins (`VERSIONS`, which the zip carries): Heroic v3.0.0-beta.3, heroic-gogdl v1.4.1, nile v1.2.0, legendary 0.21.1 (its wheel,
checked against its tag), filelock, requests, urllib3, idna, charset-normalizer, certifi, protobuf, json5 and platformdirs by hash
(`python/fetch_tools.sh`), Node 22.24.0 (`prep/node/fetch_node.sh`). Each is public and fetched at build time, never copied here. legendary's pycryptodomex is native, so MacShack
embeds it in the app rather than the kit; `fetch_tools.sh` puts the Mac's wheel in `build/heroic-kit/python-mac` for the
Mac's tests only. nile imports `Crypto` (PyCrypto's name) and `zstandard`, both native, so two stand-ins in `python/`
cover them with no native build: `Crypto/` registers the `Cryptodome` modules nile uses (AES, Padding, RSA,
PKCS1_v1_5, SHA256) under the old names, and `zstandard.py` is `ZstdDecompressor().stream_reader()` over CPython's
`compression.zstd`.

Needs: git, curl, Python 3.14 or later with pip (`compression.zstd`), rsync, zip. Node and pnpm are fetched: the build uses the pinned official Node and
the pnpm Heroic names, through that Node's corepack, never the Mac's own node.

    heroic-kit/build.sh [--out DIR]   the zip (default build/heroic-kit/heroic-kit-<KIT_VERSION>.zip), its sha256 last
    heroic-kit/test_build.sh          builds into a temporary folder and checks the zip, then runs test_start.sh and
                                      test_launch.sh on it (expect "heroic kit build ok")
    heroic-kit/test_start.sh [zip]    starts the zip's backend (default: build.sh's zip) on the pinned Node with
                                      --jitless against a fake host (start_check.mjs) and checks that it asks for
                                      Heroic's page within 20 s and does not spin, and that a first start asks
                                      for an 80% page zoom on an iPhone's screen and for 1 on an iPad's screen in
                                      portrait (expect "heroic kit start ok", once per screen)
    heroic-kit/test_launch.sh [zip]   presses Play on a fake installed GOG Windows game, a fake GOG Mac game, and a
                                      fake Epic Windows and Mac game in the zip's backend (launch_check.mjs, its store
                                      tools on the kit's Python stand-ins through launch_check.py; no network, no
                                      credentials, Epic's games in offline mode) and checks what reaches
                                      host_start_game: kind, exe, cwd, prefix, an Epic game's install folder (root) and
                                      Epic's arguments, and each store's setup step queued for Play
                                      (expect "heroic kit launch ok")
    heroic-kit/test_shell.sh          the stand-ins' tests: installs shell/'s test tools from shell/pnpm-lock.yaml,
                                      type-checks shell/, runs vitest (arguments go to vitest)
    heroic-kit/epic_test_signin.sh    saves a test sign-in with your own Epic account (legendary.gl/epiclogin in your
                                      browser; you paste the authorizationCode, which is never shown) in
                                      ~/.macshack-epic-test/legendary, for test_epic_mac.sh
    heroic-kit/test_epic_mac.sh [app] with that sign-in, runs legendary as MacShack runs it (epic_mac_check.py): lists
                                      your library, then downloads app (else EPIC_TEST_APP), a free Windows game under
                                      2 GiB, into a temporary folder, stops it at 20 MB, resumes it, checks
                                      installed.json, and launches it with MacShack Play's wine: the game reaches the
                                      host with its install folder and Epic's exchange code, checked for length only
                                      (expect "epic mac ok"; with no app it lists the games to choose from; with no
                                      sign-in it says "epic mac skipped")
    heroic-kit/amazon_test_signin.sh  saves a test sign-in with your own Amazon account in ~/.macshack-amazon-test/nile_config,
                                      for test_amazon_mac.sh: its login page opens in your browser; when it ends on an
                                      amazon.com page, copy the address and press Return (it is read from the clipboard,
                                      which is then cleared; nothing is shown)
    heroic-kit/test_amazon_mac.sh [id] with that sign-in, runs nile as MacShack runs it (amazon_mac_check.py): lists
                                      your library, then downloads id (else AMAZON_TEST_APP), a free game under 2 GiB,
                                      into a temporary folder, stops it at 20 MB, resumes it, checks installed.json, and
                                      launches it with MacShack Play's wine: the request to the host is checked to hold its
                                      install folder and the five Amazon variables, never printed (Play puts them in the
                                      game prefix's registry, HKCU\Environment, the folders under C:\macshack\amazon,
                                      and removes them when the game ends or at the next start; untested with a game
                                      that uses Amazon's game SDK)
                                      (expect "amazon mac ok"; with no id it lists the games to choose from; with no
                                      sign-in it says "amazon mac skipped")

`test_shell.sh` amounts to `cd heroic-kit/shell && pnpm install --frozen-lockfile && pnpm exec vitest run`, with the
pinned Node and corepack's pnpm first on PATH (`build/heroic-kit/bin`, which it links as build.sh does).

The zip's root is Heroic's renderer build (index.html, assets, locales, icons, presets): packaged Heroic looks for its
public files in the folder above its `main.js`, as in Heroic's own `build/`. Beside it are `backend/main.js`, `macshack/`
(the page's bridge and preload, below), `python/`
(the stand-ins in `python/` with gogdl, nile, legendary and their dependencies), `LICENSES/` (Heroic, gogdl, nile, Node, legendary
and the Python dependencies, and in `LICENSES/npm/` every npm package bundled into the backend or frontend, listed by
`npm_licenses.js` from the builds' own module lists), `VERSIONS` and `SOURCE` (heroic-kit/'s git tree id in this
repository and every pin: the kit's complete source). Commit before building a release: SOURCE names the committed
folder, and build.sh refuses uncommitted changes unless `DIRTY_OK=1` (for a try, never a release). The same inputs give the same zip, byte for byte.

## No WebAssembly

MacShack's Node always runs with `--jitless` on iOS (`host/ShackNode.m`), which turns WebAssembly off, so every run of
the backend here uses it too (`test_start.sh`); a plain Node run misses what it breaks. Node's own `fetch` parses HTTP
with llhttp compiled to WebAssembly: its first request fails, and merely loading it (any use of `fetch`, `Headers`,
`Request`, `Response` or `FormData`) leaves a rejected promise unhandled. `shell/early.ts`, the first module of the
backend bundle (the electron stand-in imports it first, and Heroic's `main.ts` imports electron first), so before any of
Heroic's code:

- makes the global `fetch` the kit's (`shell/fetch.ts`) when WebAssembly is missing: node:http and node:https under
  Node's own `Request`, `Response` and `Headers` (which need no WebAssembly), with redirects, AbortSignal, gzip, deflate
  and br, and streamed bodies. `electron.net.fetch` and `session.fetch` are the same function. With WebAssembly there
  (the vitest tests), Node's fetch stays.
- reports unhandled promise rejections on stderr (in each 5-second window the first 10 in full, then a count of the
  rest; llhttp's as one line, once)
  and never ends the process, as Electron's main process does. Without a listener Node turns each into an
  uncaughtException, and Heroic's async uncaughtException handler, failing before its logger exists, made another
  rejection each time: a loop that held a core and never asked for the page.

The bundle's only other WebAssembly user is the copy of undici inside `@discordjs/rest`, which Heroic's Discord presence
(`@xhayper/discord-rpc`) loads at start: its llhttp rejection is that one line too, and it would only be needed for
Discord's web API, which the strip turns off.

## The channel

Heroic's backend talks to MacShack's host over one socketpair (`shell/channel.ts`): JSON, one object per line; Node's
end is the fd in `MACSHACK_CHANNEL_FD`, and the electron stand-in attaches it when the bundle loads. Every request has
a numeric `id` unique to its sender; its reply carries the same `id`.

| `t` | direction | fields |
|---|---|---|
| `ipc-invoke` | page → Node | `id, channel, args` → reply `ipc-result {id, ok, value \| error}` |
| `ipc-send` | page → Node | `channel, args` |
| `ipc-event` | Node → page | `channel, args` |
| `call` | Node → host | `id, method, params` → reply `result {id, ok, value \| error}` |
| `protocol` | host → Node | `id, scheme, url, method, headers` → reply `response {id, status, headers, body}` (body base64) |
| `spawn` | Node → host | `id, bin, args, env, cwd`: `bin` is `gogdl`, `legendary` or `nile` (the basename, whatever folder Heroic resolved); `env` is Heroic's env over Node's, strings only; `cwd` is null when Heroic gave none |
| `stdout` / `stderr` | host → Node | `id, data` (UTF-8 text) |
| `exit` | host → Node | `id, code` (after a `kill`, 130 is reported to Heroic as the signal, as Node reports a killed process) |
| `kill` | Node → host | `id, signal` (`SIGTERM` unless Heroic named another) |

The host sends all of a run's `stdout`/`stderr` before its `exit`; output for an `id` that comes after its `exit` is
dropped.

Free space: iOS's statvfs, which Python's `shutil.disk_usage` and a real `df` read, counts only what is free right now;
Settings shows `volumeAvailableCapacityForImportantUsage`, which adds what iOS purges on demand (caches) for something
the person asked for, and Apple advises that figure for such downloads. gogdl refused a 2.9 GB game on an iPad whose
Settings showed 14 GB free. So the host puts that figure (bytes, the larger of it and statvfs's) for the call's `HOME`
volume in every `spawn`'s env as `MACSHACK_HOME_FREE_IMPORTANT`, replacing any value Heroic passed, computed as the call
begins; `python/macshack_run.py` makes `shutil.disk_usage(path)` report it as `free` (and `used` smaller by as much) for
a path on that volume when it is larger, so gogdl's own check passes unpatched. It is MacShack's own variable: Play's
options for a game leave it out, as they do `MACSHACK_CHANNEL_FD`, `MACSHACK_PLAY_WINE` and `MACSHACK_PLAY_D3DM`. Heroic's install dialog
reads `df -P -k`, which the child_process stand-in answers from the host call `disk.space`, the same figure.

Two reserved `ipc-event` channels carry Heroic's controller navigation to the page, whose bridge turns them into DOM
events: `macshack:input` (args: the Electron input event Heroic passed to `webContents.sendInputEvent`) and
`macshack:goBack` (no args, from `webContents.goBack`). An `ipc-invoke` with no handler is answered with `ok: false`. When the channel closes, Node's pending calls fail.
Values cross as JSON, so `undefined` drops out of a reply.

Host `call` methods (`params` is always an object, `{}` when there is nothing to pass):

| method | params | value |
|---|---|---|
| `dialog.open` | `{properties, defaultPath}` (Electron's `properties`, such as `openDirectory`) | `{canceled, filePaths}` |
| `dialog.message` | `{type, title, message, buttons}` (`type`: none, info, error, question, warning; Electron's detail is under the message) | `{response}`, the index of the button chosen |
| `shell.openExternal` | `{url}` | |
| `notify` | `{title, body}` | |
| `keychain.set` | `{key, value}` | |
| `keychain.get` | `{key}` | the string, or null |
| `idle.block` | `{on}` | |
| `clipboard.write` | `{text}` | |
| `clipboard.read` | `{}` | the string |
| `screen.size` | `{}` | `{width, height}` in points, as held (the stand-in takes the long side as the width), and `phone`, true on an iPhone |
| `app.quit` | `{}` | (the host closes Heroic's view and treats Node's end as normal) |
| `page.load` | `{}` | (the host loads Heroic's page now: Heroic's backend is ready for it) |
| `page.zoom` | `{factor}`, Electron's zoom factor (1.2 to the power of the zoom level Heroic sets from Accessibility > Zoom) | (the host sets its web view's page zoom: the page is laid out again at that size) |
| `game.start` | `{kind, exe, args, env, cwd, prefix, engine}`, as `host_start_game`'s request (`kind` "windows"; `engine` "d3dm" for MacShack Play (D3DMetal), else "") | `{status}`, once the game in MacShack Play ends (1 when it did not start, or another game is out) |
| `game.quit` | `{}` | (the host asks the game in MacShack Play to quit) |
| `disk.space` | `{path}` | `{total, free}` in bytes for the path's volume, free as iOS's Settings counts it (below) |
| `session.clear` | `{partition}` (Electron's partition name, such as `persist:epic`) | (the host empties that sign-in web view's cookies, storage and caches; a session's clearStorageData, clearData, clearCache and clearAuthCache each ask) |

At start, before `app.whenReady()` resolves, the stand-in calls `screen.size` and `keychain.get {key: "safeStorage"}`
(and `keychain.set` the first time, with a new random key that encrypts what Heroic seals with safeStorage). A failed
call is logged and Heroic carries on: a dialog counts as dismissed, the clipboard as empty, and without a Keychain
safeStorage reports encryption unavailable. On an iPhone (`phone`), a Heroic with no Zoom setting yet gets 80%, written
to its configStore (`store/config.json`) before Heroic reads it; Heroic's own rule for screens under 1200 points wide
zooms a phone out further, so its page shows whole game cards. Moving the slider replaces it as any setting.

Beside the host calls, the host puts one value on the page before Heroic's scripts run: `window.macshackPlayFacts`, this
screen's sizes and refresh rate (`host/HeroicView.swift`, from the same function that gives Steam's Compatibility panel
its facts), which MacShack Play's settings (0006) offer as choices. Without it they offer Steam's fixed sizes and 60 Hz.

## child_process

`shell/child_process/` gives Heroic a `spawn`, `exec`, `execFile` and `spawnSync` that never throw: each asynchronous
call reports on the next tick, as Node does, because a throw or an unheard `error` would crash Node, and Node shares
MacShack's process. Only `execSync` and `execFileSync` throw, as Node's do. By binary:

- `gogdl`, `legendary`, `nile` (any folder): the host runs them (`spawn` above), with fake pids from 1000100 up. A
  spawn when the channel is closed, or a run the channel's end cuts short, ends with an `error` and exit -2.
- MacShack Play's Wine, the literal paths `/macshack/play/wine`, `wine64` and `wineserver`, and the same three under
  `/macshack/play/d3dm/` for MacShack Play (D3DMetal) (`shell/wine.ts`):
  `wineboot` and `wineserver` exit 0 at once; `winepath -u|-w` (also as `cmd /c winepath`) is answered here, with
  `C:\` at `<prefix>/drive_c/` and `Z:\` at `/` (each folder that exists found whatever its case, as Wine does), after expanding `%USERPROFILE%` (`C:\users\steamuser`),
  `%APPDATA%`, `%LOCALAPPDATA%`, `%PUBLIC%` and `%PROGRAMDATA%` as cmd would (an unknown `%NAME%` gives no answer). A
  game start (Heroic sets `PROTON_VERB=waitforexitandrun` only to start a game, a sideloaded `.exe`) is the host call
  `game.start`, and its exit is the game's; a kill sends `game.quit`. GOG's redistributables (anything in Heroic's
  `tools/redist/gog`: the ISI script interpreter, VC++, DirectX, PhysX) exit 0 and are not run: Play sets up its own VC++
  runtime and has no equivalent of the others. Every other Wine command (`reg add`, a game's own installer
  `.exe`, `.bat` or `.msi`) exits 0 and is appended to `<prefix>/../macshack-setup.json` for MacShack Play to run
  before the game (`play/PlaySetup.h`): a JSON list of `{argv, env, cwd}`, where `argv` starts at the Windows program,
  `env` is what Heroic set beyond Node's own environment (always with `WINEPREFIX`), and `cwd` may be null. The file is
  rewritten whole and renamed into place; an empty one counts as `[]`, which is what Play leaves once every step
  worked (a failed step stays with `"done": false` and is not tried again). These steps are recorded but cannot run yet:
  Madeira 0.2.0 has no x86_64 `cmd.exe`, so Play marks each failed and starts the game directly, and GOG's install
  scripts and registry keys do not take effect.
- Python's `subprocess` (`python/macshack_subprocess.py`): gogdl's game start, `/macshack/play/wine` or `wine64` (or
  either under `/macshack/play/d3dm/`) with the game, or a Mac game's executable, is
  `macshack_run.host_start_game(request)`: kind ("windows" or "mac"), exe, args, env, cwd, prefix, and call, the store
  tool call that started it (a kill of that call quits the game), and for a Windows game engine, "d3dm" under
  `/macshack/play/d3dm/`, else "", and root, the install folder of an Epic game (legendary's `installed.json` entry
  that holds the exe, else null), which Play uses as the game's install folder. A call that started a game ends when
  the game does, so Heroic shows it playing and its Stop (a kill of the call) quits it. A store tool the kit does not
  carry answers in one line of stderr and exit 1.
- `df` (any folder): one line for the last argument's volume in `df -P` format (512-byte blocks, 1024 with `-k`), from
  the host call `disk.space`, so Heroic's install dialog shows free space as Settings does; a failed call is exit 1 with
  `df: <path>: <error>` on stderr.
- Anything else: an `ENOENT` error, then exit and close with -2. The synchronous calls answer only Wine; for
  anything else `spawnSync` returns status 1, `error` (the ENOENT error) and stderr `not available on iOS` without
  throwing, and `execSync`/`execFileSync` throw that error, as Node's do on failure (Heroic's only caller catches it).

## Store tools on Python

gogdl, legendary and nile run in MacShack's own process on its embedded Python (`python/macshack_run.py`), each command line a
call on threads of its own, since iOS starts no child process. Their imports of `multiprocessing` and `subprocess` find
the stand-ins beside it: `macshack_mp.py` runs workers as threads, and `macshack_subprocess.py` turns a game start into
`host_start_game` (above). What a command line does to the process (stdout, the working folder, signal handlers, the
root logger) belongs to its call. A kill of a call cancels it: its waits raise as a Ctrl-C would, so a stopped download
ends without being recorded as installed.

Epic (legendary): Heroic's own sign-in page hands legendary the code (`legendary auth --code`), and its sign-out empties
the `persist:epic` web view (`session.clear`). legendary plans a download's buffer as shared memory, which the stand-in
gives out at most `MACSHACK_SHM_MAX_MB` (256 unless set) of per segment, so a download (`install`, `download`, `update`,
`repair`) gets `--max-shared-memory` at that cap. A game whose plan needs more fails with `MemoryError`, which Heroic
retries with 5000: a value above the cap is allowed up to `MACSHACK_SHM_RETRY_MB` (1024 unless set) for that download
alone, its segment as big, and a larger one is lowered to that with a line in the log (KILL KNIGHT's plan needs 471
MiB). Heroic's retry so gets the full 1 GiB segment, all of it in memory while that download runs, however little the
plan needs. The segments a call created are released when it ends, as a real process's exit frees them. legendary's AES
comes from pycryptodomex, which is native and so is built for iOS and embedded in MacShack
(`prep/python/fetch_pycryptodomex.sh`, BSD-2-Clause), not carried in the kit; filelock, which legendary also needs, is
pure Python and is in the kit.

The tools' output goes to `Documents/Logs/heroic-tools.log` with secrets masked (`host/ShackMask.h`): GOG's and Epic's
tokens, CDN signatures, and the exchange code and account legendary passes a game as `-AUTH_PASSWORD`, `-epicuserid` and
`-epicusername` (a display name with spaces too), which are also masked in Play's reports and a game's log.
`epic_mac_check.py` masks its output with a copy of the same rules.

Amazon (nile): Heroic's own Amazon login page, in its web view, ends on an amazon.com address that holds the sign-in code;
Heroic then runs `nile register` with it (patch 0010 keeps the code, verifier, serial and client id out of Heroic's logs).
`nile register` prints the account's tokens on stdout: `python/macshack_run.py` drops that output, and rewrites the
device id on its stderr to `ID: <hidden>`, so neither reaches Heroic's log or `heroic-tools.log`. Sign-out empties the
`persist:amazon` web view. On the Mac, `amazon_test_signin.sh` saves a test sign-in (copy the address, press Return) and
`test_amazon_mac.sh` runs the checks above. The five Amazon variables nile sets are handed to MacShack Play in a 0600 file: Play deletes it when it reads it, and the host removes it when the game ends as a backstop. Play sets them in the game prefix's registry (HKCU\Environment), with the two folders as Windows paths under `C:\macshack\amazon`, just before the prefix's Wine server starts; the account's display name and entitlement id stay out of MacShack's logs and the engine's. The values are removed when the game ends or is stopped. After a killed run they usually stay in the prefix until that game's next start, and a registry save Wine makes right at exit can also put them back until then. Not yet tried on a device, and no game that checks its entitlement through Amazon's game SDK (Fuel) has been tried; games that don't use it (Afterimage) play. Each store tool's log lines keep the format its own `logging.basicConfig` asked
for (the tools share one Python), which Heroic's sign-in check for nile reads.

## The page

MacShack's host shows the zip's root in a web view at `heroic-app://app/index.html` (its own scheme, serving the zip's
root) once Node calls `page.load`, and injects `window.macshackPlayFacts` (above) and two scripts at document start,
main frame only, in this order:

- `macshack/heroic-bridge.js` (`shell/bridge/`): `window.__macshackIpc` over the host's script message handler
  `heroic`. The page posts `ipc-invoke` and `ipc-send` (forwarded to Node as in the channel table) and `webview`
  messages (below); the host calls `window.__macshackDeliver(message)` with Node's `ipc-result` and `ipc-event`
  messages and its own `webview-event` messages. Arguments cross as JSON, trailing `undefined` ones dropped. The
  reserved channels `macshack:input` and `macshack:goBack` become DOM events (keydown/keyup on the focused element,
  with the browser's default actions a synthetic event lacks: Tab moves focus, Return activates a button or link, the
  arrows move focus as Chromium's spatial navigation, which Heroic turns on, would; right click as contextmenu; wheel
  as scrolling; `history.back()`).
- `macshack/preload.js`: Heroic's own `src/preload` (which exposes `window.api` and its flags), built by
  `shell/vite.preload.ts` with `electron` resolved to `shell/renderer/electron.ts` (ipcRenderer over the bridge;
  contextBridge puts values on `window`), and with MacShack's `<webview>` stand-in (`shell/webview/`) registered first.
  Heroic's page reads and writes its electron-store files synchronously from the preload; `shell/renderer/store.ts`
  does that with synchronous requests for `heroic-app://app/__macshack/store/<cwd>/<name>.json` (GET: the file, or
  404; PUT: the new contents), which the host answers from `<HOME>/Library/Application Support/heroic`, the backend's
  userData folder, where the backend reads and writes the same files.

Images and requests for `heroic://` and `imagecache://` go to Node's protocol handler (the channel's `protocol`).

`<webview>`: the host shows a native web view at the element's place, one website data store per partition
(`persist:gog`, `persist:epic` and so on; Node's `session.clear` empties one). Page to host, `{t: "webview", view, op, args}`: `create [{src, partition, useragent,
rect}]`, `rect [{x, y, width, height, visible}]` (CSS pixels; not visible when hidden, empty or covered at its centre),
`loadURL [url]`, `reload`, `stop`, `goBack`, `goForward`, `setUserAgent [ua]`, `executeJavaScript [id, code]`,
`focus`, `destroy`. Host to page, `{t: "webview-event", view, event, detail}`, dispatched on the element as Electron's
event of that name with detail's fields (`did-start-loading`, `did-start-navigation`, `will-navigate`,
`did-redirect-navigation`, `did-navigate`, `did-navigate-in-page`, `page-title-updated`, `dom-ready`,
`did-stop-loading`, `did-fail-load`), any of them with `canGoBack` and `canGoForward`; and the host's own `new-window
{url}` (a pop-up: the element loads it in the same view) and `js-result {id, ok, value, error}`. A main-frame navigation
to localhost (Epic's sign-in redirect) or to a scheme a web view cannot load (itch.io's `itch://`) is reported
(`will-navigate`, `did-start-navigation`, then for localhost `did-navigate` and `dom-ready`, otherwise `did-fail-load`)
and then cancelled, so Heroic reads the sign-in code from the URL as it does in Electron.
