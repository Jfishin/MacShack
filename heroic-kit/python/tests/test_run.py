# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests for the stand-ins that let gogdl and legendary run on threads in one process. Run:
python3 -I -m unittest discover -s tests -v (after fetch_tools.sh, which puts gogdl, legendary and their dependencies in
build/heroic-kit/python, and the Mac's pycryptodomex in build/heroic-kit/python-mac)."""
import gc
import hashlib
import io
import json
import logging
import logging.handlers
import os
import queue
import shutil
import socket
import subprocess   # the real one, bound before install() puts the stand-in in sys.modules
import sys
import tempfile
import textwrap
import threading
import time
import unittest
import warnings
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
KIT = os.path.join(HERE, "..")
DEPS = os.path.join(HERE, "..", "..", "..", "build", "heroic-kit", "python")
# legendary's AES (pycryptodomex) is native: on iOS MacShack embeds its own build, so the kit lacks it and the Mac's
# wheel stands in here, last on the path as the app's would be.
MAC_DEPS = os.path.join(HERE, "..", "..", "..", "build", "heroic-kit", "python-mac")
sys.path[:0] = [KIT, DEPS]
sys.path.append(MAC_DEPS)

import fake_cdn  # noqa: E402
import macshack_mp  # noqa: E402
import macshack_run  # noqa: E402
import macshack_subprocess  # noqa: E402

_ids = iter(range(1, 1000))
both_started = threading.Barrier(2, timeout=10)
interrupted = []
worker_waiting = threading.Event()


def call(tool, argv=(), env=None, call_id=None):
    """Runs a tool the way the host does, with pipes for stdout and stderr; returns (status, stdout, stderr)."""
    out_r, out_w = os.pipe()
    err_r, err_w = os.pipe()
    # Read while the tool runs, as the host's pumps do: a tool that writes more than a pipe holds (a stalled download's
    # retries) would otherwise block in its write and never return.
    got = {out_r: b"", err_r: b""}

    def drain(fd):
        with os.fdopen(fd, "rb") as f:
            got[fd] = f.read()
    readers = [threading.Thread(target=drain, args=(fd,)) for fd in got]
    [r.start() for r in readers]
    try:
        status = macshack_run.run(tool, list(argv), env or {}, out_w, err_w, call_id or next(_ids))
    finally:
        os.close(out_w)
        os.close(err_w)
    [r.join() for r in readers]
    return status, got[out_r].decode(), got[err_r].decode()


# Fake tools, named to run() as "test_run:<name>".
def exit_two():
    raise SystemExit(2)


def boom():
    raise ValueError("boom")


def start_play_game():
    import subprocess as stand_in   # inside a call: the stand-in
    raise SystemExit(stand_in.call(["/macshack/play/wine", "C:/g.exe"], env={"WINEPREFIX": "/p/pfx"}))


def launches_and_returns():
    """Shaped like legendary's launch: the game is started and the tool returns without waiting for it."""
    import subprocess as stand_in
    stand_in.Popen(["/macshack/play/wine", "/g/x.exe"], env={})


def downloader():
    """Shaped like gogdl's: Process workers fed by Queues, a shared segment, a Manager dict, an Event."""
    import multiprocessing
    from multiprocessing import Event, Manager, Process, Queue
    from multiprocessing.shared_memory import SharedMemory

    shm = SharedMemory(create=True, size=1024)

    class Worker(Process):
        def __init__(self, name, tasks, results):
            self.shm = SharedMemory(name=name)
            self.tasks, self.results = tasks, results
            super().__init__()

        def run(self):
            offset = self.tasks.get(timeout=5)
            self.shm.buf[offset:offset + 5] = b"hello"
            self.results.put(offset)
            self.shm.close()

    tasks, results, stop = Queue(), Queue(), Event()
    secure = Manager().dict()
    secure["k"] = "v"
    worker = Worker(shm.name, tasks, results)
    worker.start()
    tasks.put(7)
    assert results.get(timeout=5) == 7
    worker.join(timeout=5)
    assert worker.exitcode == 0 and not worker.is_alive()
    assert bytes(shm.buf[7:12]) == b"hello" and secure["k"] == "v" and not stop.is_set()
    assert multiprocessing.cpu_count() >= 1
    shm.close()
    shm.unlink()
    print("downloaded")


def _args(*names):
    """The tool's arguments the way gogdl reads them: argparse, which gets sys.argv unless told otherwise."""
    import argparse
    parser = argparse.ArgumentParser()
    for name in names:
        parser.add_argument(name)
    return parser.parse_args()


def chatty():
    a = _args("tag", "n")
    tag, n = a.tag, a.n
    def say():
        for i in range(int(n)):
            print(f"{tag} thread {i}", flush=True)
            print(f"{tag} err {i}", file=sys.stderr, flush=True)
    both_started.wait()
    t = threading.Thread(target=say)
    t.start()
    t.join()
    print(f"{tag} main")


def read_env():
    """Prints the config folder as os.environ, os.getenv and a thread see it, and writes a variable of its own."""
    seen = []
    both_started.wait()
    t = threading.Thread(target=lambda: seen.append(os.getenv("GOGDL_CONFIG_PATH")))
    t.start()
    t.join()
    print(os.environ["GOGDL_CONFIG_PATH"], os.getenv("GOGDL_CONFIG_PATH"), seen[0], os.environ.get("ONLY_MINE"))
    os.environ["ONLY_MINE"] = os.environ["GOGDL_CONFIG_PATH"]
    print("HOME" in os.environ, "GOGDL_CONFIG_PATH" in os.environ.copy())


def change_dir():
    os.chdir(_args("path").path)
    print(os.getcwd())


def free_space():
    """Prints shutil.disk_usage of a folder, and gogdl's own free-space check for a size, as a download runs them."""
    import shutil
    from gogdl.dl import dl_utils
    a = _args("path", "size")
    print(*shutil.disk_usage(a.path), dl_utils.check_free_space(int(a.size), a.path))


def waits():
    from multiprocessing import Process, Queue
    q = Queue()

    def work():
        try:
            q.get()
        except KeyboardInterrupt:
            interrupted.append(True)
            raise

    w = Process(target=work)
    w.start()
    worker_waiting.set()
    time.sleep(30)
    w.join()


finished = []


def joins_its_manager():
    """Shaped like legendary's install: no signal handler, a manager Process that waits on a Queue until it is told
    to stop, and a main thread that joins it and then records the game as installed (core.install_game)."""
    from multiprocessing import Process, Queue
    q = Queue()

    def manage():
        try:
            q.get()
        except KeyboardInterrupt:
            time.sleep(0.3)   # legendary's manager cleans up its workers and queues before it returns
            raise
    m = Process(target=manage)
    m.start()
    worker_waiting.set()
    m.join()
    finished.append(True)


segments_made = []


def leaves_its_segment(fail=False):
    """Shaped like legendary's download manager: a Process creates the shared segment and waits, and its
    KeyboardInterrupt cleanup never unlinks it (a real child's exit would free it)."""
    from multiprocessing import Process, Queue
    from multiprocessing.shared_memory import SharedMemory
    q = Queue()

    def manage():
        shm = SharedMemory(create=True, size=4 * 1024 * 1024)
        segments_made.append(shm.name)
        worker_waiting.set()
        if not fail:
            q.get()
    m = Process(target=manage)
    m.start()
    m.join()
    if fail:
        raise ValueError("the download failed")


def fails_leaving_its_segment():
    leaves_its_segment(fail=True)


graceful = {}
helpers = []
stop_printing = threading.Event()


def graceful_download():
    """Shaped like gogdl: a SIGINT handler runs the shutdown (flag, unlink the segment); the main thread sleeps in a loop."""
    import signal
    from multiprocessing.shared_memory import SharedMemory
    shm = SharedMemory(create=True, size=1024 * 1024 * 1024)
    graceful["name"], graceful["interrupted"], graceful["handled"] = shm.name, False, False

    def handle_sig(signum, frame):
        graceful["handled"] = True
        graceful["interrupted"] = True
        shm.close()
        shm.unlink()
    signal.signal(signal.SIGINT, handle_sig)
    signal.signal(signal.SIGTERM, handle_sig)
    worker_waiting.set()
    try:
        while not graceful["interrupted"]:
            time.sleep(1)
    except KeyboardInterrupt:
        pass   # gogdl catches this too; the status must still be the cancelled one


def helper_threads():
    """No handler: the threads this call started, waiting with a timeout on a Condition and an Event, must end."""
    from multiprocessing import Condition, Event
    cond, event = Condition(), Event()

    def on_condition():
        with cond:
            cond.wait(30)

    def on_event():
        event.wait(30)
    for target in (on_condition, on_event):
        t = threading.Thread(target=target)
        t.start()
        helpers.append(t)
    worker_waiting.set()
    time.sleep(30)


def prints_after_return():
    def spam():
        while not stop_printing.is_set():
            print("late line from the first call", flush=True)
            print("late err from the first call", file=sys.stderr, flush=True)
            time.sleep(0.005)
    threading.Thread(target=spam, daemon=True).start()
    print("first")


def second():
    time.sleep(0.2)   # the first call's thread keeps printing meanwhile
    print("second")


def worker_crashes():
    """A worker that dies the way a gogdl Download would on a bug: the parent only sees it gone."""
    from multiprocessing import Process

    class Download(Process):
        def run(self):
            raise KeyError("no secure link for 1207")
    w = Download()
    w.start()
    w.join(5)
    print(w.is_alive(), w.exitcode)


# The logging tests' calls, shaped like legendary's download manager and workers, which replace the root logger's
# handlers (and set its level) as if they were alone in a process of their own.
a_queue = queue.Queue()
a_ready = threading.Event()
b_done = threading.Event()


def logs_to_its_queue():
    logging.root.handlers = [logging.handlers.QueueHandler(a_queue)]
    t = threading.Thread(target=lambda: logging.getLogger("t").warning("a"))
    t.start()
    t.join()
    a_ready.set()
    assert b_done.wait(10)


def logs_debug_at_its_level():
    logging.root.setLevel(logging.DEBUG)
    logging.getLogger("lvl").debug("a-debug")
    a_ready.set()
    assert b_done.wait(10)
    logging.getLogger("lvl").debug("a-debug-again")


def logs_after_the_first(level):
    assert a_ready.wait(10)
    if level == "warning":
        logging.getLogger("t").warning("b")
    else:   # the first call's logger, whose cached answer for DEBUG must not be the first call's
        logging.getLogger("lvl").debug("b-debug")
    b_done.set()


def logs_b():
    logs_after_the_first("warning")


def logs_b_debug():
    logs_after_the_first("debug")


def logs_c():
    logging.getLogger("x").warning("c")


def gogdl_shaped():
    """What gogdl's main() does on every call (gogdl/cli.py:25), then a progress line as Heroic parses it."""
    logging.basicConfig(format="[%(name)s] %(levelname)s: %(message)s", level=logging.INFO)
    logging.getLogger("PROGRESS").info("= Progress: 1.00 ")


def nile_shaped():
    """What nile's main() does on every call (nile/cli.py:327), then the line Heroic's Amazon sign-in looks for
    (storeManagers/nile/user.ts: /\[AUTH_MANAGER]:.*Succesfully registered a device/)."""
    logging.basicConfig(level=logging.INFO, format="%(levelname)s [%(name)s]:\t %(message)s")
    logging.getLogger("AUTH_MANAGER").info("Succesfully registered a device")


def gogdl_shaped_during():
    assert a_ready.wait(10)
    gogdl_shaped()
    b_done.set()


both_reset = threading.Barrier(2, timeout=10)
first_reset = threading.Event()
second_added = threading.Event()


def workers_reset_the_root():
    """Two threads shaped like legendary's download workers (workers.py:65-67), each resetting the root logger to its
    own queue handler, interleaved so that the second's reset lands between the first's reset and its addHandler."""
    def first():
        logging.root.handlers = []
        first_reset.set()
        assert second_added.wait(10)
        logging.root.addHandler(logging.handlers.QueueHandler(a_queue))
        logging.getLogger("w1").warning("w1")

    def second():
        assert first_reset.wait(10)
        logging.root.handlers = []
        logging.root.addHandler(logging.handlers.QueueHandler(a_queue))
        second_added.set()
        logging.getLogger("w2").warning("w2")
    threads = [threading.Thread(target=f) for f in (first, second)]
    [t.start() for t in threads]
    [t.join(10) for t in threads]


class RunTests(unittest.TestCase):
    def test_gogdl_help_exits_zero_with_usage(self):
        status, out, _ = call("gogdl", ["--help"])
        self.assertEqual(status, 0)
        self.assertIn("usage:", out)

    def test_system_exit_code_is_returned(self):
        self.assertEqual(call("test_run:exit_two")[0], 2)

    def test_uncaught_exception_returns_1_and_traceback(self):
        status, out, err = call("test_run:boom")
        self.assertEqual(status, 1)
        self.assertIn("Traceback", err)
        self.assertIn("ValueError: boom", err)
        self.assertEqual(out, "")

    def test_no_real_process_is_started(self):
        def refuse(*a, **k):
            raise AssertionError("a real process was started")
        with mock.patch.object(os, "fork", refuse), mock.patch.object(os, "posix_spawn", refuse), \
                mock.patch.object(os, "execv", refuse):
            status, out, err = call("test_run:downloader")
        self.assertEqual((status, out.strip(), err), (0, "downloaded", ""))

    def test_concurrent_runs_keep_output_apart(self):
        results = {}

        def go(tag):
            results[tag] = call("test_run:chatty", [tag, "5"])
        threads = [threading.Thread(target=go, args=(t,)) for t in ("alpha", "beta")]
        [t.start() for t in threads]
        [t.join(timeout=20) for t in threads]
        for tag, other in (("alpha", "beta"), ("beta", "alpha")):
            status, out, err = results[tag]
            self.assertEqual(status, 0)
            self.assertEqual(out.splitlines(), [f"{tag} thread {i}" for i in range(5)] + [f"{tag} main"])
            self.assertEqual(err.splitlines(), [f"{tag} err {i}" for i in range(5)])

    def test_chdir_inside_a_call_leaves_process_cwd(self):
        before = os.getcwd()
        with tempfile.TemporaryDirectory() as d:
            status, out, _ = call("test_run:change_dir", [d])
            self.assertEqual(status, 0)
            self.assertEqual(os.path.realpath(out.strip()), os.path.realpath(d))
        self.assertEqual(os.getcwd(), before)

    def test_call_env_is_what_the_tool_sees(self):
        before = dict(os.environ)
        results = {}

        def go(value):
            results[value] = call("test_run:read_env", env={"GOGDL_CONFIG_PATH": value})
        threads = [threading.Thread(target=go, args=(v,)) for v in ("/cfg/a", "/cfg/b")]
        [t.start() for t in threads]
        [t.join(timeout=20) for t in threads]
        for value in ("/cfg/a", "/cfg/b"):
            status, out, err = results[value]
            self.assertEqual((status, err), (0, ""))
            self.assertEqual(out.splitlines(), [f"{value} {value} {value} None", "True True"])
        self.assertEqual(dict(os.environ), before)
        self.assertNotIn("ONLY_MINE", os.environ)

    def test_unknown_tool_and_missing_module_return_1_with_traceback(self):
        for tool, text in (("nosuchtool", "unknown tool"), ("no_such_module_xyz:main", "ModuleNotFoundError")):
            status, out, err = call(tool)
            self.assertEqual(status, 1, tool)
            self.assertIn("Traceback", err)
            self.assertIn(text, err)

    def test_known_tools_the_kit_does_not_bundle_say_so_in_one_line(self):
        # Heroic asks every store tool for its version at start; the kit bundles all three now, so a tool whose
        # package is missing stands in for one it may not carry.
        with mock.patch.dict(macshack_run.TOOLS, {"absent": "no_such_tool_pkg.cli:main"}):
            status, out, err = call("absent", ["--version"])
        self.assertEqual((status, out, err), (1, "", "MacShack does not include absent yet\n"))

    def test_cancel_runs_the_registered_signal_handler_and_returns_130(self):
        import macshack_mp
        worker_waiting.clear()
        result = []
        t = threading.Thread(target=lambda: result.append(call("test_run:graceful_download", call_id=901)))
        t.start()
        self.assertTrue(worker_waiting.wait(10))
        macshack_run.cancel(901)
        t.join(timeout=10)
        self.assertFalse(t.is_alive())
        self.assertEqual(result[0][0], 130)
        self.assertTrue(graceful["handled"])
        self.assertNotIn(graceful["name"], macshack_mp._segments)

    def test_cancel_ends_threads_waiting_on_condition_and_event(self):
        helpers.clear()
        worker_waiting.clear()
        result = []
        t = threading.Thread(target=lambda: result.append(call("test_run:helper_threads", call_id=902)))
        t.start()
        self.assertTrue(worker_waiting.wait(10))
        time.sleep(0.3)
        macshack_run.cancel(902)
        t.join(timeout=10)
        self.assertEqual(result[0][0], 130)
        for h in helpers:
            h.join(timeout=5)
            self.assertFalse(h.is_alive())
        self.assertEqual(len(helpers), 2)

    def test_cancel_interrupts_a_main_thread_joining_a_process(self):
        # Ctrl-C reaches legendary's main process too, as KeyboardInterrupt in dlm.join(), so a stopped download never
        # goes on to write installed.json. On threads the join itself has to end with the cancel.
        finished.clear()
        worker_waiting.clear()
        result = []
        t = threading.Thread(target=lambda: result.append(call("test_run:joins_its_manager", call_id=906)))
        t.start()
        self.assertTrue(worker_waiting.wait(10))
        macshack_run.cancel(906)
        t.join(timeout=10)
        self.assertFalse(t.is_alive())
        self.assertEqual(result[0][0], 130)
        time.sleep(0.5)   # the manager thread's cleanup has ended by now
        self.assertEqual(finished, [])

    def test_threads_outliving_their_call_write_nowhere(self):
        stop_printing.clear()
        out_r, out_w = os.pipe()
        err_r, err_w = os.pipe()
        self.assertEqual(macshack_run.run("test_run:prints_after_return", [], {}, out_w, err_w, 903), 0)
        for fd in (out_r, err_r, out_w, err_w):   # the host closes them; the next call's pipes reuse the numbers
            os.close(fd)
        out_r2, out_w2 = os.pipe()
        err_r2, err_w2 = os.pipe()
        self.assertEqual((out_w2, err_w2), (out_w, err_w))
        status = macshack_run.run("test_run:second", [], {}, out_w2, err_w2, 904)
        stop_printing.set()
        os.close(out_w2)
        os.close(err_w2)
        with os.fdopen(out_r2, "rb") as f:
            out = f.read().decode()
        with os.fdopen(err_r2, "rb") as f:
            err = f.read().decode()
        self.assertEqual((status, out, err), (0, "second\n", ""))

    def test_cancel_interrupts_a_waiting_worker(self):
        interrupted.clear()
        worker_waiting.clear()
        result = []
        t = threading.Thread(target=lambda: result.append(call("test_run:waits", call_id=900)))
        t.start()
        self.assertTrue(worker_waiting.wait(10))
        time.sleep(0.3)   # let the worker reach its Queue.get
        macshack_run.cancel(900)
        t.join(timeout=10)
        self.assertFalse(t.is_alive())
        self.assertEqual(result[0][0], 130)
        for _ in range(40):   # the worker's own wait ends within a step of the main thread's
            if interrupted:
                break
            time.sleep(0.05)
        self.assertEqual(interrupted, [True])


class LegendaryTests(unittest.TestCase):
    def test_legendary_version_prints_heroics_pin(self):
        status, out, err = call("legendary", ["-V"])
        self.assertEqual((status, out), (0, 'legendary version "0.21.1", codename "Lowlife"\n'), err)

    def test_concurrent_legendary_calls_each_use_their_own_config_folder(self):
        def refuse(*a, **k):
            raise OSError("networking is off in this test")
        results = {}
        with tempfile.TemporaryDirectory() as d, mock.patch.object(socket.socket, "connect", refuse), \
                mock.patch.object(socket, "create_connection", refuse):
            folders = {tag: os.path.join(d, tag) for tag in ("a", "b")}

            def go(tag):
                results[tag] = call("legendary", ["status", "--offline", "--json"],
                                    env={"LEGENDARY_CONFIG_PATH": folders[tag], "HOME": d})
            threads = [threading.Thread(target=go, args=(t,)) for t in folders]
            [t.start() for t in threads]
            [t.join(timeout=60) for t in threads]
            for tag, folder in folders.items():
                status, out, err = results[tag]
                self.assertEqual(status, 0, err)
                self.assertEqual(json.loads(out)["config_directory"], folder, err)


recorded_argv = []


recorded_cap = []


def record_argv():
    recorded_argv.append(macshack_run.current_call().argv[1:])
    recorded_cap.append(macshack_mp._max_segment() // (1024 * 1024))   # what SharedMemory gives this call


def record_cap_in_a_process():
    # legendary's DLManager is a multiprocessing Process, and it creates the download's SharedMemory there.
    worker = macshack_mp.Process(target=lambda: recorded_cap.append(macshack_mp._max_segment() // (1024 * 1024)))
    worker.start()
    worker.join()


class LegendaryDownloadTests(unittest.TestCase):
    def test_legendary_downloads_are_told_the_shared_memory_cap(self):
        # legendary sizes its download buffer from --max-shared-memory (else its config's 2048 MiB), and the stand-in's
        # SharedMemory hands out at most MACSHACK_SHM_MAX_MB: told the cap, legendary plans within what it gets.
        def argv_seen(argv, env=None):
            recorded_argv.clear()
            status, out, self.err = call("legendary", argv, env=env)
            self.assertEqual(status, 0, self.err)
            return recorded_argv[0]
        with mock.patch.dict(macshack_run.TOOLS, {"legendary": "test_run:record_argv"}), \
                mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("MACSHACK_SHM_MAX_MB", None)
            self.assertEqual(argv_seen(["-A", "10", "install", "App", "--base-path", "/b"]),
                             ["-A", "10", "install", "App", "--base-path", "/b", "--max-shared-memory", "256"])
            self.assertEqual(argv_seen(["-A", "10", "install", "App"], env={"MACSHACK_SHM_MAX_MB": "128"})[-2:],
                             ["--max-shared-memory", "128"])
            for command in ("update", "repair", "download"):
                self.assertEqual(argv_seen([command, "App", "-y"]), [command, "App", "-y", "--max-shared-memory", "256"])
            self.assertEqual(argv_seen(["list"]), ["list"])
            self.assertEqual(argv_seen(["list", "--json"], env={"MACSHACK_SHM_MAX_MB": "128"}), ["list", "--json"])
            self.assertEqual(argv_seen(["install", "App", "--max-shared-memory", "64"]),
                             ["install", "App", "--max-shared-memory", "64"])
            self.assertEqual(recorded_cap[-1], 256)
            # Heroic retries a MemoryError with 5000: that one download gets up to MACSHACK_SHM_RETRY_MB (1024 unless
            # set), in its argv and in the segment SharedMemory gives it, so a game whose plan needs more than 256 fits.
            self.assertEqual(argv_seen(["install", "App", "--max-shared-memory", "5000"]),
                             ["install", "App", "--max-shared-memory", "1024"])
            self.assertEqual(recorded_cap[-1], 1024)
            self.assertEqual(self.err, "legendary asked for 5000 MiB shared memory; MacShack allows 1024 "
                                       "(MACSHACK_SHM_RETRY_MB)\n")
            self.assertEqual(argv_seen(["install", "App", "--max-shared-memory=5000"],
                                       env={"MACSHACK_SHM_MAX_MB": "128", "MACSHACK_SHM_RETRY_MB": "512"}),
                             ["install", "App", "--max-shared-memory=512"])
            self.assertEqual(recorded_cap[-1], 512)
            # Asked for more than the first cap but within the retry one: given as asked.
            self.assertEqual(argv_seen(["install", "App", "--max-shared-memory", "600"]),
                             ["install", "App", "--max-shared-memory", "600"])
            self.assertEqual(recorded_cap[-1], 600)
            # The retry's figure stays in its call: the next download is back at 256.
            self.assertEqual(argv_seen(["install", "App"])[-1], "256")
            self.assertEqual(recorded_cap[-1], 256)
            self.assertEqual(argv_seen(["install", "App", "--max-shared-memory", "256"]),
                             ["install", "App", "--max-shared-memory", "256"])
            self.assertEqual(self.err, "")
            # An app called "install" is not a download: the command is the first word after the global options.
            self.assertEqual(argv_seen(["-A", "10", "info", "install"]), ["-A", "10", "info", "install"])
            # A retry figure that is not a number: the default 1024, never the 5000 asked (with a segment of 256).
            self.assertEqual(argv_seen(["install", "App", "--max-shared-memory", "5000"],
                                       env={"MACSHACK_SHM_RETRY_MB": "lots"}),
                             ["install", "App", "--max-shared-memory", "1024"])
            self.assertEqual(recorded_cap[-1], 1024)

    def test_the_retry_cap_reaches_the_calls_process_threads(self):
        # legendary creates its segment on its DLManager's thread (a Process here), not the call's: the retry's cap must
        # reach it there, and the next download's be back at 256.
        with mock.patch.dict(macshack_run.TOOLS, {"legendary": "test_run:record_cap_in_a_process"}), \
                mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("MACSHACK_SHM_MAX_MB", None)
            os.environ.pop("MACSHACK_SHM_RETRY_MB", None)
            recorded_cap.clear()
            for argv in (["install", "App", "--max-shared-memory", "5000"], ["install", "App"]):
                status, out, err = call("legendary", argv)
                self.assertEqual(status, 0, err)
            self.assertEqual(recorded_cap, [1024, 256])

    def test_a_failure_rewriting_the_argv_still_ends_the_call(self):
        # As any failure in the call: the call is not left registered, nor the thread marked as running it.
        call_id = next(_ids)
        with mock.patch.object(macshack_run, "_legendary_download", side_effect=RuntimeError("rewrite failed")):
            with self.assertRaisesRegex(RuntimeError, "rewrite failed"):
                call("legendary", ["install", "App"], call_id=call_id)
        self.assertNotIn(call_id, macshack_run._calls)
        self.assertIsNone(getattr(threading.current_thread(), "_macshack_call", None))


class LoggingTests(unittest.TestCase):
    """The process's root logger starts as a fresh interpreter's (no handlers, WARNING): what a tool's own basicConfig
    gives it is what every call then has, with no handler of the test's."""

    def setUp(self):
        for e in (a_ready, b_done, first_reset, second_added):
            e.clear()
        while not a_queue.empty():
            a_queue.get_nowait()
        macshack_run.install()
        self.saved = logging.root.handlers, logging.root.level   # outside a call: the process's
        logging.root.handlers, logging.root.level = [], logging.WARNING
        logging.root.manager._clear_cache()

    def tearDown(self):
        logging.root.handlers, logging.root.level = self.saved
        logging.root.manager._clear_cache()

    def run_two(self, first, second):
        results = {}
        threads = [threading.Thread(target=lambda n=n: results.__setitem__(n, call(f"test_run:{n}")))
                   for n in (first, second)]
        [t.start() for t in threads]
        [t.join(timeout=20) for t in threads]
        return results[first], results[second]

    def test_root_logger_handlers_set_in_a_call_stay_in_that_call(self):
        a, b = self.run_two("logs_to_its_queue", "logs_b")
        self.assertEqual(a[0], 0, a[2])
        self.assertEqual(b[0], 0, b[2])
        self.assertIn("b", b[2].split())
        queued = [a_queue.get_nowait().getMessage() for _ in range(a_queue.qsize())]
        self.assertEqual(queued, ["a"])
        status, out, err = call("test_run:logs_c")
        self.assertEqual(status, 0)
        self.assertIn("c", err.split())

    def test_root_level_set_in_a_call_stays_in_that_call(self):
        self.assertEqual(call("test_run:gogdl_shaped")[0], 0)   # the process's handler, as a first gogdl call leaves it
        before = logging.root.level
        a, b = self.run_two("logs_debug_at_its_level", "logs_b_debug")
        self.assertEqual(a[0], 0, a[2])
        self.assertEqual(b[0], 0, b[2])
        self.assertIn("a-debug", a[2].split())
        self.assertIn("a-debug-again", a[2].split())
        self.assertNotIn("b-debug", b[2])
        self.assertEqual(logging.root.level, before)


    def test_each_calls_basic_config_output_prints_in_every_later_call(self):
        # gogdl's basicConfig(level=INFO) on every call: the first configures the process, as in a process of its own,
        # and the later ones find it configured. Heroic reads download progress from these INFO lines.
        progress = "[PROGRESS] INFO: = Progress: 1.00 \n"
        for i in range(4):
            self.assertEqual(call("test_run:gogdl_shaped"), (0, "", progress), f"gogdl-shaped call {i + 1}")
        self.assertEqual(logging.root.level, logging.INFO)
        self.assertEqual(call("legendary", ["-V"])[0], 0)
        self.assertEqual(call("test_run:gogdl_shaped"), (0, "", progress), "after legendary")
        # A gogdl call while a legendary-shaped call has the root logger to its queue, and a call after it.
        a, b = self.run_two("logs_to_its_queue", "gogdl_shaped_during")
        self.assertEqual(a[0], 0, a[2])
        self.assertEqual(b, (0, "", progress))
        self.assertEqual([r.getMessage() for r in [a_queue.get_nowait() for _ in range(a_queue.qsize())]], ["a"])
        self.assertEqual(call("test_run:gogdl_shaped"), (0, "", progress), "after the legendary-shaped call")
        self.assertEqual(logging.root.level, logging.INFO)

    def test_each_tool_keeps_the_format_its_own_basic_config_asked_for(self):
        # Heroic reads each tool's lines in that tool's own format: nile's sign-in and import checks match
        # "LEVEL [NAME]:\t", gogdl's progress "[NAME] LEVEL:". The first tool to configure the process must not decide
        # the format of every later tool's lines (the device order is nile, gogdl, nile: the next test).
        progress = "[PROGRESS] INFO: = Progress: 1.00 \n"
        registered = "INFO [AUTH_MANAGER]:\t Succesfully registered a device\n"
        self.assertEqual(call("test_run:gogdl_shaped"), (0, "", progress))
        self.assertEqual(call("test_run:nile_shaped"), (0, "", registered))
        self.assertEqual(call("test_run:gogdl_shaped"), (0, "", progress), "gogdl after nile")
        self.assertEqual(call("test_run:nile_shaped"), (0, "", registered), "nile again")
        status, out, err = call("test_run:logs_c")   # a tool with no basicConfig of its own: the process's format
        self.assertEqual((status, err), (0, "[x] WARNING: c\n"))

    def test_nile_configuring_the_process_first_then_gogdl_then_nile(self):
        # The device's order: nile's own call configures the process, so gogdl's later lines must still be gogdl's.
        progress = "[PROGRESS] INFO: = Progress: 1.00 \n"
        registered = "INFO [AUTH_MANAGER]:\t Succesfully registered a device\n"
        self.assertEqual(call("test_run:nile_shaped"), (0, "", registered), "nile first")
        self.assertEqual(call("test_run:gogdl_shaped"), (0, "", progress), "gogdl after nile")
        self.assertEqual(call("test_run:nile_shaped"), (0, "", registered), "nile again")

    def test_threads_resetting_the_root_logger_each_get_their_own(self):
        # legendary's workers each reset the root logger to a queue handler as if alone in a process: interleaved in one
        # call they must not leave two handlers on one list (each record queued twice).
        status, out, err = call("test_run:workers_reset_the_root")
        self.assertEqual(status, 0, err)
        self.assertEqual(sorted(a_queue.get_nowait().getMessage() for _ in range(a_queue.qsize())), ["w1", "w2"])


FREE = "MACSHACK_HOME_FREE_IMPORTANT"   # host/ShackHeroic.m sets it on every tool call


class FreeSpaceTests(unittest.TestCase):
    """iOS's statvfs counts only space free now; Settings, and Apple's advice for downloads a person asked for, count
    what iOS purges on demand too (volumeAvailableCapacityForImportantUsage). The host puts that figure for HOME's
    volume in each call's env, and shutil.disk_usage reports it for paths on that volume."""

    def usage(self, path, env, size=0):
        status, out, err = call("test_run:free_space", [path, str(size)], env=env)
        self.assertEqual((status, err), (0, ""))
        *numbers, fits = out.split()
        return [int(n) for n in numbers], fits == "True"

    def test_a_download_counts_the_hosts_figure_on_homes_volume(self):
        with tempfile.TemporaryDirectory() as home:
            games = os.path.join(home, "Games", "Heroic")
            os.makedirs(games)
            total, used, free = shutil_usage(games)
            figure = free + 4 * 2**30   # space iOS would purge for an important download
            (t, u, f), fits = self.usage(games, {"HOME": home, FREE: str(figure)},
                                         size=free + 2 * 2**30)
            self.assertTrue(fits, "gogdl's check counts the purgeable space")
            self.assertEqual((t, f), (total, figure))
            self.assertLess(abs((total - u - f) - (total - used - free)), 2**30, "used gives up what free gains")

    def test_statvfs_wins_when_it_is_larger_and_other_volumes_are_untouched(self):
        with tempfile.TemporaryDirectory() as home:
            total, used, free = shutil_usage(home)
            (t, _, f), _ = self.usage(home, {"HOME": home, FREE: "1"})
            self.assertEqual(t, total)
            self.assertLess(abs(f - free), 2**30)
            # /dev is its own file system on a Mac: the figure is HOME's volume's, not its.
            devfs = shutil_usage("/dev")
            (t, u, f), _ = self.usage("/dev", {"HOME": home, FREE: str(2**50)})
            self.assertEqual([t, u, f], list(devfs))
            # No figure, or one that is not a number: statvfs as it is.
            (t, _, f), _ = self.usage(home, {"HOME": home, FREE: "lots"})
            self.assertLess(abs(f - free), 2**30)


def shutil_usage(path):
    st = os.statvfs(path)   # what shutil.disk_usage reads, before any stand-in
    return st.f_blocks * st.f_frsize, (st.f_blocks - st.f_bfree) * st.f_frsize, st.f_bavail * st.f_frsize


class IOSTests(unittest.TestCase):
    def test_tools_see_darwin_on_ios(self):
        # install() runs once per interpreter, so a fresh one plays the iPhone: sys.platform "ios" before install(),
        # put back after. gogdl must import and run without GOGDL_CONFIG_PATH, and urllib.request must have been
        # imported as iOS (no _scproxy, which iOS lacks).
        script = textwrap.dedent("""
            import os, sys
            sys.path[:0] = sys.argv[1:3]
            real = sys.platform
            sys.platform = "ios"
            try:
                import macshack_run
                macshack_run.install()
                r, w = os.pipe()
                status = macshack_run.run("gogdl", ["--version"], {}, w, 2, 1)
                os.close(w)
                print(status, os.read(r, 100).decode().strip(), sys.platform, "_scproxy" in sys.modules)
            finally:
                sys.platform = real
        """)
        env = {k: v for k, v in os.environ.items() if k != "GOGDL_CONFIG_PATH"}
        result = subprocess.run([sys.executable, "-I", "-c", script, KIT, DEPS], env=env, capture_output=True, text=True,
                                timeout=60)
        import gogdl
        self.assertEqual(result.stdout.split(), ["0", gogdl.version, "darwin", "False"], result.stderr)


class ManagerTests(unittest.TestCase):
    def test_manager_dict_hands_out_copies_like_the_real_proxy(self):
        # A real Manager's dict lives in the manager process: every read is a fresh copy and every write stores one.
        # gogdl relies on it: its Download worker does copy(urls[i]) (shallow) and then appends the chunk's path to
        # endpoint["parameters"]["path"], which must not change the shared secure link.
        import copy
        import macshack_mp
        links = macshack_mp.Manager().dict()
        links.update({"1207": [{"url_format": "{base_url}{path}", "parameters": {"path": "/store/1207"}}]})
        endpoint = copy.copy(links["1207"][0])
        endpoint["parameters"]["path"] += "/ab/cd/abcd"
        self.assertEqual(links["1207"][0]["parameters"]["path"], "/store/1207")
        value = {"k": [1]}
        links["v"] = value
        value["k"].append(2)
        links.get("v")["k"].append(3)
        self.assertEqual(links["v"], {"k": [1]})
        self.assertEqual(sorted(links), ["1207", "v"])
        self.assertEqual(len(links), 2)
        self.assertIn("v", links)
        snapshot = links.copy()
        self.assertIs(type(snapshot), dict)
        snapshot["v"]["k"].append(4)
        self.assertEqual(links["v"], {"k": [1]})
        del links["v"]
        self.assertEqual(list(links.keys()), ["1207"])
        shared = macshack_mp.Manager().list([[1]])
        shared[0].append(2)
        self.assertEqual(list(shared), [[1]])


class ProcessTests(unittest.TestCase):
    def test_a_worker_that_dies_prints_its_traceback_and_exit_code_1(self):
        # As a real child process does: "Process <name>:" and the traceback on stderr, exitcode 1.
        status, out, err = call("test_run:worker_crashes")
        self.assertEqual((status, out.split()), (0, ["False", "1"]), err)
        self.assertIn("Process Download-", err)
        self.assertIn("Traceback", err)
        self.assertIn("KeyError: 'no secure link for 1207'", err)


class V2DownloadTests(unittest.TestCase):
    def test_gogdl_v2_download_from_a_fake_cdn_completes(self):
        # gogdl's real v2 ExecutingManager and workers on the stand-ins, with a segment cap that holds fewer chunks
        # than the depot has, so memory is handed back and reused. Before the Manager dict copied its values the
        # second chunk's URL already carried the first chunk's path: every request after the first was a 404 and the
        # download sat at 0 MB/s, as on the iPad.
        pid = "1207"
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as out:
            items = fake_cdn.make_depot(root, pid)
            items_file = os.path.join(root, "items.json")
            with open(items_file, "w") as h:
                json.dump(items, h)
            base, answered, httpd = fake_cdn.serve(root)
            self.addCleanup(httpd.server_close)
            self.addCleanup(httpd.shutdown)
            result = []
            t = threading.Thread(target=lambda: result.append(call(
                "fake_cdn:v2_download", [base, pid, "3", items_file, out], env={"MACSHACK_SHM_MAX_MB": "30"},
                call_id=905)))
            started = time.monotonic()
            t.start()
            t.join(20)
            stalled = t.is_alive()
            if stalled:
                macshack_run.cancel(905)
                t.join(60)
            failed = [p for p, s in answered if s != 200]
            self.assertFalse(stalled, f"stalled: {len(failed)} of {len(answered)} requests failed, first: "
                                      f"{failed[0][:120] if failed else None}")
            status, _, err = result[0]
            self.assertEqual(status, 0, err[-2000:])
            self.assertEqual(failed, [])
            for item in items:
                with open(os.path.join(out, "Data", item["path"].split("\\")[1]), "rb") as h:
                    self.assertEqual(hashlib.md5(h.read()).hexdigest(), item["md5"], item["path"])
            self.assertLess(time.monotonic() - started, 20)


class SharedMemoryTests(unittest.TestCase):
    def test_created_segments_are_capped(self):
        import macshack_mp
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("MACSHACK_SHM_MAX_MB", None)
            shm = macshack_mp.SharedMemory(create=True, size=1024 * 1024 * 1024)
            self.addCleanup(shm.unlink)
            self.addCleanup(shm.close)
            self.assertEqual(shm.size, 256 * 1024 * 1024)
            self.assertEqual(len(shm.buf), shm.size)
            os.environ["MACSHACK_SHM_MAX_MB"] = "2"
            small = macshack_mp.SharedMemory(create=True, size=1024 * 1024 * 1024)
            self.addCleanup(small.unlink)
            self.addCleanup(small.close)
            self.assertEqual(small.size, 2 * 1024 * 1024)
            self.assertEqual(macshack_mp.SharedMemory(create=True, size=10).size, 10)


class CallSegmentTests(unittest.TestCase):
    def test_a_cancelled_calls_segments_are_released(self):
        # On the iPad each paused Epic download would otherwise keep its 256 MiB in the app.
        import macshack_mp
        segments_made.clear()
        worker_waiting.clear()
        result = []
        t = threading.Thread(target=lambda: result.append(call("test_run:leaves_its_segment", call_id=907)))
        t.start()
        self.assertTrue(worker_waiting.wait(10))
        self.assertIn(segments_made[0], macshack_mp._segments)
        macshack_run.cancel(907)
        t.join(timeout=10)
        self.assertEqual(result[0][0], 130)
        self.assertNotIn(segments_made[0], macshack_mp._segments)

    def test_a_failed_calls_segments_are_released(self):
        import macshack_mp
        segments_made.clear()
        status, _, err = call("test_run:fails_leaving_its_segment")
        self.assertEqual(status, 1)
        self.assertIn("the download failed", err)
        self.assertNotIn(segments_made[0], macshack_mp._segments)

    def test_segments_made_outside_a_call_stay_until_unlinked(self):
        import macshack_mp
        shm = macshack_mp.SharedMemory(create=True, size=1024)
        self.addCleanup(shm.unlink)
        self.assertEqual(call("test_run:second")[0], 0)
        self.assertIn(shm.name, macshack_mp._segments)


class PopenTests(unittest.TestCase):
    def setUp(self):
        self.requests = []

        def host(request):
            self.requests.append(request)
            return 7
        patcher = mock.patch.object(macshack_run, "host_start_game", host)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_popen_of_play_wine_calls_host_start_game(self):
        env = {"MACSHACK_PLAY_WINE": "/opt/play/wine", "WINEPREFIX": "/prefixes/a"}
        p = macshack_subprocess.Popen(["/opt/play/wine", "C:/Game/game.exe", "-x"], env=env, cwd="/games/g")
        self.assertEqual(p.wait(), 7)
        self.assertEqual(self.requests, [{"kind": "windows", "exe": "C:/Game/game.exe", "args": ["-x"], "env": env,
                                          "cwd": "/games/g", "prefix": "/prefixes/a", "call": None, "engine": "",
                                          "root": None}])

    def test_a_game_started_in_a_call_names_the_call(self):
        # The host quits the game when Heroic kills the tool call that started it, so the request says which call.
        status, out, err = call("test_run:start_play_game", call_id=4242)
        self.assertEqual((status, err), (7, ""))
        self.assertEqual([r["call"] for r in self.requests], [4242])

    def test_literal_play_wine_paths_are_the_play_wine(self):
        for wine in ("/macshack/play/wine", "/macshack/play/wine64"):
            self.assertEqual(macshack_subprocess.run([wine, "g.exe"], env={}).returncode, 7)
        self.assertEqual([r["kind"] for r in self.requests], ["windows", "windows"])

    def test_popen_on_play_d3dm_wine_asks_for_the_d3dmetal_engine(self):
        # Heroic's MacShack Play (D3DMetal), the Wine a game chose in its Wine tab, which gogdl is given as --wine.
        for wine in ("/macshack/play/d3dm/wine", "/macshack/play/d3dm/wine64"):
            self.assertEqual(macshack_subprocess.Popen([wine, "/g/x.exe"], env={}).wait(), 7)
        self.assertEqual(macshack_subprocess.Popen(["/macshack/play/wine", "/g/x.exe"], env={}).wait(), 7)
        self.assertEqual([(r["kind"], r["exe"], r["engine"]) for r in self.requests],
                         [("windows", "/g/x.exe", "d3dm"), ("windows", "/g/x.exe", "d3dm"), ("windows", "/g/x.exe", "")])

    def test_popen_of_app_executable_is_kind_mac(self):
        p = macshack_subprocess.Popen(["/g/Foo.app/Contents/MacOS/Foo", "-a"], env={"A": "b"})
        self.assertEqual(p.wait(), 7)
        r = self.requests[0]
        self.assertEqual((r["kind"], r["exe"], r["args"], r["prefix"]), ("mac", "/g/Foo.app/Contents/MacOS/Foo", ["-a"], None))

    def test_popen_of_other_binary_raises(self):
        with self.assertRaises(FileNotFoundError):
            macshack_subprocess.Popen(["mdfind", "x"])
        with self.assertRaises(FileNotFoundError):
            macshack_subprocess.check_output(["/bin/ls"])
        self.assertEqual(self.requests, [])


class GameWaitTests(unittest.TestCase):
    """legendary's launch starts the game and returns at once; Heroic takes the tool's end for the game's, so the call
    lasts as long as the game."""

    def setUp(self):
        self.requests = []
        self.game_started, self.game_may_end = threading.Event(), threading.Event()

        def host(request):
            self.requests.append(request)
            self.game_started.set()
            self.game_may_end.wait(10)
            return 5
        patcher = mock.patch.object(macshack_run, "host_start_game", host)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(self.game_may_end.set)

    def _start(self, call_id):
        result = []
        t = threading.Thread(target=lambda: result.append(call("test_run:launches_and_returns", call_id=call_id)))
        t.start()
        self.assertTrue(self.game_started.wait(10))
        time.sleep(0.3)
        return t, result

    def test_run_returns_after_the_game_a_tool_did_not_wait_for(self):
        t, result = self._start(950)
        self.assertTrue(t.is_alive(), "run() returned while the game ran")
        self.game_may_end.set()
        t.join(10)
        self.assertFalse(t.is_alive())
        self.assertEqual(result[0], (0, "", ""))   # the tool's own status, not the game's

    def test_cancel_while_a_game_runs_leaves_the_game_to_the_host(self):
        # The host quits the game when Heroic kills the call (ShackPlayRequestQuit); the call ends with the game.
        t, result = self._start(951)
        macshack_run.cancel(951)
        time.sleep(0.3)
        self.assertTrue(t.is_alive(), "run() returned before the game ended")
        self.game_may_end.set()
        t.join(10)
        self.assertFalse(t.is_alive())
        self.assertEqual(result[0][0], 130)

    def test_popen_from_legendary_names_its_install_root(self):
        self.game_may_end.set()
        with tempfile.TemporaryDirectory() as config:
            with open(os.path.join(config, "installed.json"), "w") as f:
                json.dump({"App": {"app_name": "App", "install_path": "/g/Game", "executable": "Bin/Win64/x.exe"},
                           "Other": {"app_name": "Other", "install_path": "/g/Gam"}}, f)
            env = {"LEGENDARY_CONFIG_PATH": config, "WINEPREFIX": "/h/Prefixes/App/pfx"}
            for exe, root in (("/g/Game/Bin/Win64/x.exe", "/g/Game"), ("/g/Gamer/x.exe", None), ("/elsewhere/x.exe", None)):
                p = macshack_subprocess.Popen(["/macshack/play/wine", exe, "-AUTH_LOGIN=unused"], env=env,
                                              cwd=os.path.dirname(exe))
                self.assertEqual(p.wait(), 5)
                self.assertEqual(self.requests[-1]["root"], root, exe)
        # No legendary config (gogdl's games), or one without installed.json: no root.
        for env in ({}, {"LEGENDARY_CONFIG_PATH": "/nonexistent"}):
            macshack_subprocess.Popen(["/macshack/play/wine", "/g/Game/x.exe"], env=env).wait()
            self.assertIsNone(self.requests[-1]["root"])

    def test_popen_from_nile_names_its_install_root(self):
        self.game_may_end.set()
        with tempfile.TemporaryDirectory() as config:
            os.makedirs(os.path.join(config, "nile"))
            with open(os.path.join(config, "nile", "installed.json"), "w") as f:
                json.dump([{"id": "amzn1.adg.product.a", "version": "1", "path": "/g/Game", "size": 1},
                           {"id": "amzn1.adg.product.b", "version": "1", "path": "/g/Gam"}], f)
            env = {"NILE_CONFIG_PATH": config, "WINEPREFIX": "/h/Prefixes/a/pfx"}
            # fuel.json's Main.Command can sit in a subfolder of the install folder.
            for exe, root in (("/g/Game/Bin/x.exe", "/g/Game"), ("/g/Game/x.exe", "/g/Game"), ("/g/Gamer/x.exe", None),
                              ("/elsewhere/x.exe", None)):
                p = macshack_subprocess.Popen(["/macshack/play/wine", exe, "-x"], env=env, cwd=os.path.dirname(exe))
                self.assertEqual(p.wait(), 5)
                self.assertEqual(self.requests[-1]["root"], root, exe)
        # A config folder without installed.json, or with one that is not a list of installs: no root.
        with tempfile.TemporaryDirectory() as config:
            os.makedirs(os.path.join(config, "nile"))
            for text in (None, "not json", "{}", '[1, {"path": 3}]'):
                if text is not None:
                    with open(os.path.join(config, "nile", "installed.json"), "w") as f:
                        f.write(text)
                macshack_subprocess.Popen(["/macshack/play/wine", "/g/Game/x.exe"], env={"NILE_CONFIG_PATH": config}).wait()
                self.assertIsNone(self.requests[-1]["root"], text)


class NileTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # nile reads its config folder from the environment once, when constants.py is first imported: set it before
        # that, and give it an SDK folder so building the CLI does not download Amazon's SDK.
        folder = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, folder, True)
        cls.config = folder
        cls.sdk = os.path.join(folder, "nile", "SDK")
        os.makedirs(cls.sdk)
        cls.addClassCleanup(os.environ.pop, "NILE_CONFIG_PATH", None)
        os.environ["NILE_CONFIG_PATH"] = folder
        import nile.constants
        assert nile.constants.CONFIG_PATH == os.path.join(folder, "nile")

    def test_nile_version(self):
        status, out, err = call("nile", ["--version"], {"NILE_CONFIG_PATH": self.config})
        self.assertEqual(status, 0, err)
        self.assertIn("1.2.0", out)

    def test_nile_register_output_not_passed_on(self):
        # nile prints Amazon's whole token response on stdout; Heroic reads only register's stderr.
        import sys
        import unittest.mock

        def fake_nile():
            if sys.argv[1] == "register":
                print("{'access_token': 'SECRET'}")
                print("INFO [AUTH_MANAGER]:\t Registerring a device. ID: 4142434445", file=sys.stderr)
                print("[AUTH_MANAGER]: Succesfully registered a device", file=sys.stderr)
            else:
                print("{'other': 'SHOWN'}")
        sys.modules[__name__].fake_nile = fake_nile
        self.addCleanup(delattr, sys.modules[__name__], "fake_nile")
        with unittest.mock.patch.dict(macshack_run.TOOLS, {"nile": f"{__name__}:fake_nile"}):
            status, out, err = call("nile", ["register", "--code", "x"])
            self.assertEqual((status, out), (0, ""))
            self.assertIn("[AUTH_MANAGER]: Succesfully registered a device", err)
            self.assertIn("MacShack: nile register's output (the account's tokens) is not shown", err)
            self.assertNotIn("SECRET", err)
            self.assertNotIn("4142434445", err)   # the client id, the hex of the serial
            self.assertIn("Registerring a device. ID: <hidden>", err)
            status, out, err = call("nile", ["--debug", "library", "sync"])
            self.assertEqual((status, out), (0, "{'other': 'SHOWN'}\n"))
            self.assertNotIn("not shown", err)

    def test_crypto_stand_in_is_cryptodome(self):
        from Crypto.Cipher import AES
        from Crypto.Util.Padding import pad, unpad
        import Cryptodome.Cipher.AES
        from Cryptodome.Util.Padding import pad as pad2, unpad as unpad2
        self.assertIs(AES, Cryptodome.Cipher.AES)
        data, key = pad(b"x" * 20, 16), b"k" * 32
        self.assertEqual(data, pad2(b"x" * 20, 16))
        ecb = AES.new(key, AES.MODE_ECB).encrypt(data)
        self.assertEqual(ecb, Cryptodome.Cipher.AES.new(key, AES.MODE_ECB).encrypt(data))
        self.assertEqual(unpad(AES.new(key, AES.MODE_ECB).decrypt(ecb), 16), b"x" * 20)
        cbc = AES.new(key, AES.MODE_CBC, b"i" * 16).encrypt(data)
        self.assertEqual(cbc, Cryptodome.Cipher.AES.new(key, AES.MODE_CBC, b"i" * 16).encrypt(data))
        self.assertEqual(unpad2(AES.new(key, AES.MODE_CBC, b"i" * 16).decrypt(cbc), 16), b"x" * 20)

    def test_nile_config_encrypted_round_trip(self):
        from nile.utils.config import Config, ConfigType
        key = b"k" * 32
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", ResourceWarning)   # nile's write leaves its file to the garbage collector
            Config().write("user", {"a": 1}, cfg_type=ConfigType.JSONENC, enc_key=key)
            gc.collect()
        self.assertEqual(Config().get("user", cfg_type=ConfigType.JSONENC, enc_key=key), {"a": 1})

    def test_zstandard_stand_in_stream_reader(self):
        import zstandard
        from compression import zstd
        data = zstd.compress(b"abc" * 1000)
        got = b""
        with zstandard.ZstdDecompressor().stream_reader(io.BytesIO(data)) as r:
            while chunk := r.read(1000):
                got += chunk
        self.assertEqual(got, b"abc" * 1000)

    def test_nile_manifest_parses(self):
        import lzma
        import struct
        from nile.models.manifest import Manifest
        from nile.proto import sds_proto2_pb2 as sds
        manifest = sds.Manifest()
        package = manifest.packages.add()
        package.name = "Game"
        f = package.files.add()
        f.path = "bin/game.exe"
        f.size = 3
        f.hash.algorithm = sds.sha256
        f.hash.value = b"\x01" * 32
        header = sds.ManifestHeader()
        header.compression.algorithm = sds.lzma
        header.signature.algorithm = sds.sha256_with_rsa
        header_raw = header.SerializeToString()
        raw = struct.pack(">I", len(header_raw)) + header_raw + lzma.compress(manifest.SerializeToString())
        # Amazon signs its manifests: the signature check is its own, and only the parse is under test.
        with mock.patch.object(Manifest, "_verify", return_value=True):
            parsed = Manifest()
            parsed.parse(raw)
        self.assertEqual(len(parsed.packages), 1)
        self.assertEqual([x.path for x in parsed.packages[0].files], ["bin/game.exe"])

    def test_sdk_fetch_failure_still_runs(self):
        import requests
        refuse = mock.Mock(side_effect=requests.ConnectionError("offline"))
        os.rmdir(self.sdk)
        self.addCleanup(os.makedirs, self.sdk, exist_ok=True)
        with mock.patch.object(requests.Session, "get", refuse), mock.patch.object(requests.Session, "post", refuse):
            status, out, err = call("nile", ["auth", "--status"], {"NILE_CONFIG_PATH": self.config})
        self.assertEqual(status, 0, err)
        self.assertIn("error getting sdk", err)
        self.assertNotIn("Traceback", err)
        self.assertEqual(json.loads(out), {"Username": "<not logged in>", "LoggedIn": False})


if __name__ == "__main__":
    unittest.main()
