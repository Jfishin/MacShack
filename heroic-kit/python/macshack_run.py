# SPDX-License-Identifier: GPL-3.0-or-later
"""Runs a store tool's command line (gogdl, legendary and nile) inside this process, on threads.

The host (Objective-C) calls run() from a thread of its own, one call per tool command. install() makes the tool's
imports find the stand-ins for multiprocessing and subprocess, and makes what a command line does to the process
(stdout, chdir, signal handlers, the root logger) belong to the call instead, so calls can run at once.
"""
import collections.abc
import importlib
import logging
import os
import re
import signal
import sys
import threading
import time
import traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # the stand-ins and the xdelta3 stub sit beside this file

# A tool is a known name or "module:function" (for tests and probes).
TOOLS = {"gogdl": "gogdl.cli:main", "legendary": "legendary.cli:main", "nile": "nile.cli:main"}

CANCELLED_STATUS = 130   # what a shell reports for an interrupted command

# Bytes free on HOME's volume for a download a person asked for, which the host (host/ShackHeroic.m) puts in each
# call's env: iOS's volumeAvailableCapacityForImportantUsage, the figure Settings shows. statvfs counts only what is
# free right now, without what iOS would purge (caches) to make room, so gogdl refused a 2.9 GB game with 14 GB shown.
HOME_FREE_VARIABLE = "MACSHACK_HOME_FREE_IMPORTANT"

# legendary's commands that download, and its global options that take a value (so a value is not read as a command).
LEGENDARY_DOWNLOADS = {"install", "download", "update", "repair"}
LEGENDARY_VALUED_OPTIONS = {"-A", "--api-timeout", "-c", "--config-file"}


def host_start_game(request):
    """Starts a game for the stand-in subprocess and returns its exit status. The host replaces this."""
    raise NotImplementedError("the host has not provided host_start_game")


_REGISTER_ID = re.compile(rb"(Registerring a device\. ID:\s*)[^\s\"']+")


class Call:
    def __init__(self, call_id, tool, argv, env, out_fd, err_fd):
        self.id, self.tool, self.env = call_id, tool, dict(env)
        self.environ = dict(env)   # what this call has set over the process's environment (None: removed)
        self.argv = [tool, *argv]
        self.out_fd, self.err_fd = out_fd, err_fd
        self.cwd = os.getcwd()   # a call's own working folder: it starts where the process is and chdir moves only it
        self.cancelled = False
        self.ended = False   # set when run() returns: its fds may be closed and reused after that
        self.thread = threading.current_thread()   # the call's main thread, which a signal's handler runs on
        self.handlers = {}   # signum -> handler the tool registered with signal.signal
        self.signalled = False
        self.out_lock = threading.Lock()
        self.hide_register = False   # nile register: its stdout is Amazon's token response, not passed on
        self.segments = []   # shared memory the call's threads created, released when the call ends
        self.games = []   # the threads waiting on the host for the games the call started (macshack_subprocess.Popen)


_calls = {}
_calls_lock = threading.Lock()
_installed = False
_install_lock = threading.Lock()
_os_getcwd = os.getcwd   # before install() replaces it
_real = {}   # the functions install() replaces


def current_call():
    return getattr(threading.current_thread(), "_macshack_call", None)


def getcwd():
    call = current_call()
    return call.cwd if call else _real.get("getcwd", _os_getcwd)()


def _chdir(path):
    call = current_call()
    if call is None:
        return _real["chdir"](path)
    full = os.path.abspath(os.path.join(call.cwd, os.fsdecode(path)))
    if not os.path.isdir(full):
        raise FileNotFoundError(2, "No such file or directory", os.fsdecode(path))
    call.cwd = full


def _check_cancel():
    """At a wait: a cancel is the Stop signal. The tool's main thread runs the tool's own SIGINT (else SIGTERM) handler,
    as gogdl's shutdown expects, and the tool's other threads are left to that shutdown. With no handler registered, or
    once the call has ended, the waiting thread gets KeyboardInterrupt."""
    call = current_call()
    if not (call and call.cancelled):
        return
    handler = call.handlers.get(signal.SIGINT) or call.handlers.get(signal.SIGTERM)
    handler = handler if callable(handler) else None
    if handler and not call.ended:
        if threading.current_thread() is call.thread and not call.signalled:
            call.signalled = True
            handler(signal.SIGINT if call.handlers.get(signal.SIGINT) else signal.SIGTERM, None)
        return
    raise KeyboardInterrupt


def _segment_created(name):
    call = current_call()
    if call:
        call.segments.append(name)


def _sleep(seconds):
    """time.sleep that a cancel ends within a tenth of a second."""
    deadline = time.monotonic() + seconds
    while True:
        _check_cancel()
        left = deadline - time.monotonic()
        if left <= 0:
            return
        _real["sleep"](min(left, 0.1))


def _disk_usage(path):
    """shutil.disk_usage with the host's figure for free space when the path is on HOME's volume and the figure is
    larger: the space iOS would purge counts as free, and so no longer as used."""
    usage = _real["disk_usage"](path)
    call = current_call()
    if call is None:
        return usage
    figure, home = call.env.get(HOME_FREE_VARIABLE), call.env.get("HOME")
    try:
        extra = int(figure) - usage.free
        if extra <= 0 or os.stat(path).st_dev != os.stat(home).st_dev:
            return usage
    except (TypeError, ValueError, OSError):   # no figure, no HOME, or one that cannot be read: statvfs as it is
        return usage
    return usage._replace(used=max(0, usage.used - extra), free=usage.free + extra)


class _Environ(collections.abc.MutableMapping):
    """os.environ: the process's, overlaid inside a call with the call's env; writes in a call stay in the call."""

    def __init__(self, real):
        self._real = real

    def _overlay(self):
        call = current_call()
        return call.environ if call else None

    def __getitem__(self, key):
        overlay = self._overlay()
        if overlay is not None and key in overlay:
            if overlay[key] is None:
                raise KeyError(key)
            return overlay[key]
        return self._real[key]

    def __setitem__(self, key, value):
        overlay = self._overlay()
        if overlay is None:
            self._real[key] = value
        else:
            overlay[key] = str(value)

    def __delitem__(self, key):
        overlay = self._overlay()
        if overlay is None:
            del self._real[key]
        else:
            self[key]   # KeyError if absent
            overlay[key] = None   # hides the process's value from this call

    def __iter__(self):
        overlay = self._overlay() or {}
        return iter([k for k in self._real if k not in overlay] + [k for k, v in overlay.items() if v is not None])

    def __len__(self):
        return len(list(iter(self)))

    def copy(self):
        return dict(self)

    def __getattr__(self, name):   # encodekey, putenv and the rest of os._Environ
        return getattr(self._real, name)


class _LogView:
    """The root logger's handlers and level as one thread of a call sees them; None in either is the process's."""

    def __init__(self, call, handlers=None, level=None):
        self.call, self.handlers, self.level = call, handlers, level

    def inherited(self):
        """A new thread's view: what its starter sees now, with a list of its own if the starter had one."""
        return _LogView(self.call, None if self.handlers is None else list(self.handlers), self.level)


_process_logging = threading.local()   # set on a thread while basicConfig configures the process from it


def _log_view():
    """This thread's view of the root logger while its call runs; None for the process's."""
    view = getattr(threading.current_thread(), "_macshack_log", None)
    if view is None or view.call.ended or getattr(_process_logging, "on", False):
        return None
    return view


_tool_formats = {}   # tool -> (format, datefmt, style) its basicConfig asked for


class _ToolFormatter(logging.Formatter):
    """The formatter on the process's handlers: a record logged in a call comes out in the format its tool's own
    basicConfig asked for, as in a process of its own, not the first configuring tool's. Heroic reads each tool's lines
    in that tool's format (nile's sign-in and import checks match "LEVEL [NAME]:\t", gogdl's progress "[NAME] LEVEL:").
    A tool that asked for none gets the handler's own."""

    def __init__(self, default):
        super().__init__()
        self._default, self._made = default, {}

    def format(self, record):
        call = current_call()
        asked = _tool_formats.get(call.tool) if call else None
        if asked is None:
            return self._default.format(record)
        if asked not in self._made:
            fmt, datefmt, style = asked
            self._made[asked] = logging.Formatter(fmt, datefmt, style)
        return self._made[asked].format(record)


class _CallRootLogger(logging.RootLogger):
    """logging.root, whose handlers and level a thread of a call makes its own by assigning them (copy on write), as a
    process of its own would have them. legendary's download manager and each of its workers set
    `root.handlers = [QueueHandler(queue)]` and a level as if alone in a process; in one process that would take every
    other call's log lines, and every later call's, into that queue, and workers resetting one shared list at once
    would leave two handlers on it. A thread starts with its starter's view, and a call's main thread with the
    process's, which it shares until it assigns: addHandler then adds to the process's list. logging.basicConfig
    always configures the process (see install), so the first call's, gogdl's or nile's, or legendary's at its first
    import, sets the handlers and level every call shares; each tool's line format stays its own (_ToolFormatter)."""

    @property
    def handlers(self):
        view = _log_view()
        return view.handlers if view and view.handlers is not None else self.__dict__["handlers"]

    @handlers.setter
    def handlers(self, value):
        view = _log_view()
        if view:
            view.handlers = value
        else:
            self.__dict__["handlers"] = value

    @property
    def level(self):
        view = _log_view()
        return view.level if view and view.level is not None else self.__dict__["level"]

    @level.setter
    def level(self, value):
        view = _log_view()
        if view:
            view.level = value
        else:
            self.__dict__["level"] = value


class _Stream:
    """sys.stdout / sys.stderr: writes go to the fd of the call that owns the thread, else to the stream it replaced."""

    def __init__(self, original, which):
        self._original, self._which = original, which
        self.encoding, self.errors = "utf-8", "replace"
        self.buffer = _Buffer(self)

    def _target(self):
        call = current_call()
        return (call, call.out_fd if self._which == "out" else call.err_fd) if call else (None, None)

    def write(self, text):
        call, fd = self._target()
        if call is None:
            return self._original.write(text)
        if call.ended:
            return len(text)
        self.buffer.write(text.encode(self.encoding, self.errors))
        return len(text)

    def flush(self):
        if self._target()[0] is None:
            self._original.flush()

    def fileno(self):
        call, fd = self._target()
        return self._original.fileno() if call is None else fd

    def isatty(self):
        return False

    def writable(self):
        return True

    def __getattr__(self, name):   # anything else a caller asks of a stream, from the one replaced
        return getattr(self._original, name)


class _Buffer:
    def __init__(self, stream):
        self._stream = stream

    def write(self, data):
        call, fd = self._stream._target()
        if call is None:
            return self._stream._original.buffer.write(data)
        size = len(data)
        view = memoryview(data)
        with call.out_lock:   # one lock per call keeps a line from two threads whole, and ends writes once it is over
            if call.ended:   # its fds may be closed, or reused by another call: a late thread's output goes nowhere
                return len(data)
            if call.hide_register:
                if self._stream._which == "out":
                    return len(data)
                # nile logs the client id (the hex of the serial) on stderr, which Heroic copies into its own log files.
                data = _REGISTER_ID.sub(rb"\1<hidden>", data)
                view = memoryview(data)
            while view:
                view = view[os.write(fd, view):]
        return size

    def flush(self):
        pass


def _excepthook_factory(original):
    def hook(args):
        # A thread of a cancelled call that stops with the cancel is not an error.
        call = getattr(args.thread, "_macshack_call", None)
        if args.exc_type is KeyboardInterrupt and call and call.cancelled:
            return
        original(args)
    return hook


def install():
    """Once per interpreter: the stand-ins into sys.modules, and the process-wide hooks calls rely on."""
    with _install_lock:   # two first calls at once must not both patch
        if not _installed:
            _install()


def _install():
    global _installed
    if sys.platform == "ios":
        # The tools know linux, win32 and darwin: on iOS gogdl's constants.py leaves its config folder unset (gogdl does
        # not even import) and its launch code has no "ios" key. Heroic itself runs as darwin (process.platform), so
        # the tools take their Mac paths too. urllib.request is imported first, as iOS: as darwin it would import
        # _scproxy, macOS's proxy settings module, which iOS does not have (requests imports urllib.request).
        import urllib.request  # noqa: F401
        sys.platform = "darwin"
    import macshack_mp
    import macshack_subprocess
    import gogdl_xdelta3

    sys.modules["multiprocessing"] = macshack_mp
    sys.modules["multiprocessing.shared_memory"] = macshack_mp.shared_memory
    sys.modules["multiprocessing.dummy"] = macshack_mp.dummy
    sys.modules["subprocess"] = macshack_subprocess
    sys.modules["gogdl_xdelta3"] = gogdl_xdelta3
    macshack_mp.check_cancel = _check_cancel
    macshack_mp.segment_created = _segment_created

    real_start = threading.Thread.start

    def start(self):   # a thread started in a call belongs to it, and starts with its starter's view of the root logger
        self._macshack_call = call = current_call()
        view = _log_view()
        self._macshack_log = view.inherited() if view else _LogView(call) if call else None
        return real_start(self)
    threading.Thread.start = start
    threading.excepthook = _excepthook_factory(threading.excepthook)

    # Each logger caches what its effective level allows, and that cache is the process's: a thread with a root level
    # of its own neither reads nor fills it, or one call's level would decide another's.
    logging.root.__class__ = _CallRootLogger
    real_enabled = logging.Logger.isEnabledFor

    def is_enabled_for(self, level):
        view = _log_view()
        if view is None or view.level is None:
            return real_enabled(self, level)
        return not self.disabled and self.manager.disable < level and level >= self.getEffectiveLevel()
    logging.Logger.isEnabledFor = is_enabled_for

    # basicConfig is a process's one-time setup: gogdl runs it at every call (level INFO, which Heroic's progress
    # parsing needs) and legendary at its first import. The first configures the process and later ones find it
    # configured, as in a process of their own; a call that set handlers of its own configures those instead.
    real_basic_config = logging.basicConfig

    def basic_config(**kwargs):
        view = _log_view()
        if view is None or view.handlers is not None:
            return real_basic_config(**kwargs)
        call = current_call()
        if call and "format" in kwargs:
            _tool_formats.setdefault(call.tool, (kwargs["format"], kwargs.get("datefmt"), kwargs.get("style", "%")))
        _process_logging.on = True
        try:
            return real_basic_config(**kwargs)
        finally:
            _process_logging.on = False
            for handler in logging.root.handlers:   # the process's: this call has none of its own
                if not isinstance(handler.formatter, _ToolFormatter):
                    handler.setFormatter(_ToolFormatter(handler.formatter or logging.Formatter()))
    logging.basicConfig = basic_config

    import shutil
    _real.update(chdir=os.chdir, getcwd=os.getcwd, sleep=time.sleep, signal=signal.signal, disk_usage=shutil.disk_usage)
    os.chdir, os.getcwd, time.sleep, shutil.disk_usage = _chdir, getcwd, _sleep, _disk_usage
    os.environ = _Environ(os.environ)

    def signal_signal(signum, handler):
        # Python only lets the main thread set handlers, and a call never runs on it; the call keeps its handlers for
        # cancel() to run, since a Stop reaches the real tool as SIGINT or SIGTERM.
        call = current_call()
        if call:
            previous = call.handlers.get(signum, signal.SIG_DFL)
            call.handlers[signum] = handler
            return previous
        return _real["signal"](signum, handler)
    signal.signal = signal_signal

    import argparse
    real_parse = argparse.ArgumentParser.parse_known_args

    def parse_known_args(self, args=None, namespace=None):   # sys.argv is shared by calls running at once; this is not
        call = current_call()
        if args is None and call:
            args = call.argv[1:]
        return real_parse(self, args, namespace)
    argparse.ArgumentParser.parse_known_args = parse_known_args

    sys.stdout = _Stream(sys.stdout, "out")
    sys.stderr = _Stream(sys.stderr, "err")
    _installed = True


def _legendary_download(argv):
    """legendary's argv for a download, with --max-shared-memory at MACSHACK_SHM_MAX_MB (256 unless set) when not set.
    legendary plans its download buffer from that size (else its config's max_memory, 2048 MiB), but the stand-in's
    SharedMemory hands out at most MACSHACK_SHM_MAX_MB, the same variable read the same way (see macshack_mp): told the
    cap, legendary plans within the memory it gets. A game whose plan needs more fails with MemoryError, and Heroic
    retries it with 5000: a value above the cap is allowed up to MACSHACK_SHM_RETRY_MB (1024 unless set, or set to
    something that is not a number), lowered to that, and becomes the call's segment size; a game needing more still
    refuses cleanly with MemoryError instead of indexing past the buffer. Reads the call's env and changes nothing.
    Returns (argv, the MiB to set as the call's MACSHACK_SHM_MAX_MB or None, a line for the log when a value was
    lowered or None)."""
    i = 0
    while i < len(argv) and argv[i].startswith("-"):
        i += 2 if argv[i] in LEGENDARY_VALUED_OPTIONS else 1
    if i >= len(argv) or argv[i] not in LEGENDARY_DOWNLOADS:
        return argv, None, None
    cap = os.environ.get("MACSHACK_SHM_MAX_MB", "256")
    argv = list(argv)
    for j in range(i + 1, len(argv)):
        if argv[j] == "--max-shared-memory" and j + 1 < len(argv):
            at, value, form = j + 1, argv[j + 1], "{}"
        elif argv[j].startswith("--max-shared-memory="):
            at, value, form = j, argv[j].split("=", 1)[1], "--max-shared-memory={}"
        else:
            continue
        try:
            asked, cap_mb = int(value), int(cap)
        except ValueError:   # not a number: legendary's own argparse says so
            return argv, None, None
        if asked <= cap_mb:
            return argv, None, None
        try:
            retry_mb = int(os.environ.get("MACSHACK_SHM_RETRY_MB", "1024"))
        except ValueError:   # the default, never the figure asked, which the segment would not match
            retry_mb = 1024
        retry = max(cap_mb, retry_mb)
        if asked <= retry:
            return argv, asked, None
        argv[at] = form.format(retry)
        return argv, retry, (f"legendary asked for {value} MiB shared memory; "
                             f"MacShack allows {retry} (MACSHACK_SHM_RETRY_MB)")
    return [*argv, "--max-shared-memory", cap], None, None


def _load(tool):
    spec = TOOLS.get(tool, tool)
    if ":" not in spec:
        raise ValueError(f"unknown tool {tool!r}")
    module, _, function = spec.partition(":")
    return getattr(importlib.import_module(module), function)


def run(tool, argv, env, out_fd, err_fd, call_id):
    """Runs the tool's main() with sys.argv = [tool, *argv] and returns its exit status."""
    install()
    call = Call(call_id, tool, argv, env, out_fd, err_fd)
    thread = threading.current_thread()
    previous = getattr(thread, "_macshack_call", None)
    with _calls_lock:
        _calls[call_id] = call
    thread._macshack_call = call
    previous_log, thread._macshack_log = getattr(thread, "_macshack_log", None), _LogView(call)
    try:
        if tool == "legendary":   # the call is the thread's: os.environ is the call's env, as macshack_mp sees it
            argv, segment_mb, note = _legendary_download(call.argv[1:])
            call.argv = [tool, *argv]
            if segment_mb:   # the call's own env: only this download's segment (and its Process threads')
                os.environ["MACSHACK_SHM_MAX_MB"] = str(segment_mb)
            if note:   # to the call's stderr, the tools log: a big install that then fails says why
                print(note, file=sys.stderr)
        if tool == "nile" and next((a for a in argv if not a.startswith("-")), None) == "register":
            # nile prints Amazon's whole token response (a Python dict) to stdout; Heroic reads only register's stderr
            # (its success line), and the host's tools log would keep the tokens. Nile's global options take no value.
            call.hide_register = True
            print("MacShack: nile register's output (the account's tokens) is not shown", file=sys.stderr)
        sys.argv = call.argv   # for tools that read it; argparse is told per call (see install): this is process-wide
        status = _status(tool)
        _wait_for_games(call)
        return CANCELLED_STATUS if call.cancelled else status
    finally:
        with call.out_lock:
            call.ended = True
        # Ended, failed or cancelled: what the call created goes, as with a real tool process's exit. A late thread of
        # a cancelled call still holding its SharedMemory keeps the memory only until that thread ends.
        import macshack_mp
        macshack_mp.release_segments(call.segments)
        thread._macshack_call = previous
        thread._macshack_log = previous_log
        with _calls_lock:
            _calls.pop(call_id, None)


def _wait_for_games(call):
    """Until every game the call started has ended. legendary's launch starts the game and returns at once, and Heroic
    takes the tool's end for the game's: it would show the game as stopped, and its Stop (a kill of this call, which the
    host turns into quitting the game) would reach nothing. A cancel does not end the wait: the host quits the game,
    and the call ends with it."""
    while True:
        running = [t for t in call.games if t.is_alive()]
        if not running:
            return
        running[0].join()


def _status(tool):
    call = current_call()
    try:
        _load(tool)()
        code = 0
    except SystemExit as e:
        code = e.code
        if code is None:
            code = 0
        elif not isinstance(code, int):
            print(code, file=sys.stderr)   # as the interpreter does for SystemExit("message")
            code = 1
    except KeyboardInterrupt:
        code = 1
    except ModuleNotFoundError as e:
        # Heroic asks every store tool for its version at start; one the kit does not carry says
        # so in one line rather than a traceback each time. A module missing inside a tool is still a traceback.
        if tool in TOOLS and e.name == TOOLS[tool].split(".")[0]:
            print(f"MacShack does not include {tool} yet", file=sys.stderr)
        else:
            traceback.print_exc(file=sys.stderr)
        code = 1
    except BaseException:
        traceback.print_exc(file=sys.stderr)
        code = 1
    return CANCELLED_STATUS if call.cancelled else code


def cancel(call_id):
    """Stops a call as Ctrl-C would stop the real tool: see _check_cancel. The call then returns 130."""
    with _calls_lock:
        call = _calls.get(call_id)
    if call:
        call.cancelled = True
