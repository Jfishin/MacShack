# SPDX-License-Identifier: GPL-3.0-or-later
"""A stand-in for `subprocess`: the one thing a store tool starts is a game, which MacShack starts itself.

A command is a game start when its program is the MacShack Play wine (`MACSHACK_PLAY_WINE` in the call's env, or the
fixed paths /macshack/play/wine and /macshack/play/wine64 gogdl can be told to use, or their /macshack/play/d3dm/ twins
for MacShack Play (D3DMetal), which ask Play for the D3DMetal engine) or an executable inside a `.app`.
The start goes to `macshack_run.host_start_game(request)`, whose return value is the game's exit status. Any other
program (`mdfind`, `defaults`, `flatpak-spawn`) does not exist on iOS and is FileNotFoundError, as it would be there.
A game started inside a tool call belongs to that call: macshack_run.run returns only once it has ended.
"""
import json
import os
import threading

PIPE = -1
STDOUT = -2
DEVNULL = -3

PLAY_D3DM_WINE_PATHS = ("/macshack/play/d3dm/wine", "/macshack/play/d3dm/wine64")
PLAY_WINE_PATHS = ("/macshack/play/wine", "/macshack/play/wine64") + PLAY_D3DM_WINE_PATHS


class SubprocessError(Exception):
    pass


class CalledProcessError(SubprocessError):
    def __init__(self, returncode, cmd, output=None, stderr=None):
        super().__init__(f"Command '{cmd}' returned non-zero exit status {returncode}.")
        self.returncode, self.cmd, self.output, self.stderr = returncode, cmd, output, stderr
    stdout = property(lambda self: self.output)


class TimeoutExpired(SubprocessError):
    def __init__(self, cmd, timeout, output=None, stderr=None):
        super().__init__(f"Command '{cmd}' timed out after {timeout} seconds")
        self.cmd, self.timeout, self.output, self.stderr = cmd, timeout, output, stderr


class CompletedProcess:
    def __init__(self, args, returncode, stdout=None, stderr=None):
        self.args, self.returncode, self.stdout, self.stderr = args, returncode, stdout, stderr

    def check_returncode(self):
        if self.returncode:
            raise CalledProcessError(self.returncode, self.args, self.stdout, self.stderr)


def _install_root(exe, env):
    """The install folder the store tool recorded for the game whose exe this is, else None: legendary's installed.json
    (a dict by app name, install_path, in the env's LEGENDARY_CONFIG_PATH) or nile's (a list, path, in nile/ below the
    env's NILE_CONFIG_PATH). An Epic or Amazon game can start in a folder below its own (Bin/Win64), and MacShack Play
    links the whole install folder into the prefix, as the game's paths up from there are still the game's."""
    env = env or {}
    exe = os.path.normpath(exe)
    for config, name, key in ((env.get("LEGENDARY_CONFIG_PATH"), "installed.json", "install_path"),
                              (env.get("NILE_CONFIG_PATH"), os.path.join("nile", "installed.json"), "path")):
        if not config:
            continue
        try:
            with open(os.path.join(config, name)) as f:
                installed = json.load(f)
        except (OSError, ValueError):
            continue
        for game in installed.values() if isinstance(installed, dict) else installed if isinstance(installed, list) else ():
            path = game.get(key) if isinstance(game, dict) else None
            if isinstance(path, str) and path and exe.startswith(os.path.normpath(path) + os.sep):
                return os.path.normpath(path)
    return None


def _request(args, env, cwd, call_id=None):
    """The host_start_game request for a command, or None when the command is not a game start. call is the id of the
    tool call that starts it (None outside a call): Heroic stops a game by killing that call, which the host turns into
    quitting the game."""
    if isinstance(args, (str, bytes, os.PathLike)):
        args = [args]
    args = [os.fsdecode(a) for a in args]
    if not args:
        return None
    program = args[0]
    wine = (env or {}).get("MACSHACK_PLAY_WINE")
    if program in PLAY_WINE_PATHS or (wine and program == wine):
        if len(args) < 2:
            return None   # wine alone starts no game
        return {"kind": "windows", "exe": args[1], "args": args[2:], "env": env, "cwd": cwd,
                "prefix": (env or {}).get("WINEPREFIX"), "call": call_id,
                "engine": "d3dm" if program in PLAY_D3DM_WINE_PATHS else "", "root": _install_root(args[1], env)}
    if ".app/" in program:
        return {"kind": "mac", "exe": program, "args": args[1:], "env": env, "cwd": cwd, "prefix": None, "call": call_id,
                "root": _install_root(program, env)}
    return None


class Popen:
    def __init__(self, args, env=None, cwd=None, **kw):
        import macshack_run   # not at the top: macshack_run imports this module
        if env is None:   # a child inherits its parent's environment: the call's
            env = dict(os.environ)   # inside a call that is the call's view
        if cwd is None:
            cwd = macshack_run.getcwd()
        call = macshack_run.current_call()
        request = _request(args, env, os.fsdecode(cwd), call.id if call else None)
        if request is None:
            raise FileNotFoundError(2, "No such file or directory (MacShack cannot start other programs)",
                                    os.fsdecode(args if isinstance(args, (str, bytes, os.PathLike)) else args[0]))
        self.args = args
        self.pid = 0
        self.returncode = None
        self.stdin = self.stdout = self.stderr = None
        self._done = threading.Event()
        # The host call blocks until the game ends, so it runs on a thread: poll() and wait(timeout) need to ask.
        self._thread = threading.Thread(target=self._start, args=(macshack_run, request), daemon=True)
        if call:   # legendary's launch returns without waiting for the game: its call waits instead (macshack_run.run)
            call.games.append(self._thread)
        self._thread.start()

    def _start(self, macshack_run, request):
        try:
            self.returncode = int(macshack_run.host_start_game(request))
        except BaseException:
            self.returncode = 1
            raise
        finally:
            self._done.set()

    def poll(self):
        return self.returncode if self._done.is_set() else None

    def wait(self, timeout=None):
        if not self._done.wait(timeout):
            raise TimeoutExpired(self.args, timeout)
        return self.returncode

    def communicate(self, input=None, timeout=None):
        self.wait(timeout)
        return b"", b""

    # A started game is the host's; these cannot reach it.
    def send_signal(self, sig):
        pass

    terminate = kill = send_signal

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.wait()


def run(*popenargs, input=None, capture_output=False, timeout=None, check=False, **kw):
    with Popen(*popenargs, **{k: v for k, v in kw.items() if k in ("env", "cwd")}) as p:
        status = p.wait(timeout)
    piped = capture_output or kw.get("stdout") == PIPE
    result = CompletedProcess(popenargs[0] if popenargs else kw.get("args"), status, b"" if piped else None,
                              b"" if capture_output or kw.get("stderr") == PIPE else None)
    if check:
        result.check_returncode()
    return result


def call(*popenargs, **kw):
    return run(*popenargs, **kw).returncode


def check_call(*popenargs, **kw):
    return run(*popenargs, check=True, **kw).returncode


def check_output(*popenargs, **kw):
    return run(*popenargs, check=True, stdout=PIPE, **kw).stdout
