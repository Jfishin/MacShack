# SPDX-License-Identifier: GPL-3.0-or-later
"""A stand-in for `multiprocessing` that runs on threads.

iOS lets an app start no child process, so the store tools' workers (gogdl's downloaders and writer) run as threads of
the one process. This covers what gogdl uses: Process, Queue, Event, Manager, shared_memory.SharedMemory, cpu_count.
"""
import collections.abc
import copy
import os
import queue
import signal
import sys
import threading
import time
import types
import uuid

Empty = queue.Empty
Full = queue.Full
Lock = threading.Lock
RLock = threading.RLock
Semaphore = threading.Semaphore

# A call that was cancelled has to end its waits; macshack_run sets this to a function that raises KeyboardInterrupt
# in the threads of a cancelled call. Nothing here knows about calls.
check_cancel = lambda: None  # noqa: E731
# Told the name of each segment created; macshack_run sets it to record the segment on the creating call, whose end
# releases it (release_segments), as a real child's exit frees what it never unlinked.
segment_created = lambda name: None  # noqa: E731
_STEP = 0.1   # how long a wait lasts before it looks at cancel again


def _wait(first_try, timeout):
    """Calls first_try(step) in short steps until it returns without raising Empty or the timeout passes."""
    deadline = None if timeout is None else time.monotonic() + timeout
    while True:
        check_cancel()
        step = _STEP if deadline is None else max(0.0, min(_STEP, deadline - time.monotonic()))
        try:
            return first_try(step)
        except (Empty, Full):
            if deadline is not None and time.monotonic() >= deadline:
                raise


class Queue(queue.Queue):
    def __init__(self, maxsize=0):
        super().__init__(maxsize)

    def get(self, block=True, timeout=None):
        if not block:
            return super().get(False)
        return _wait(lambda step: super(Queue, self).get(True, step), timeout)

    def put(self, item, block=True, timeout=None):
        if not block:
            return super().put(item, False)
        return _wait(lambda step: super(Queue, self).put(item, True, step), timeout)

    # The real ones flush a feeder thread; there is none here.
    def close(self):
        pass

    def join_thread(self):
        pass

    def cancel_join_thread(self):
        pass


class JoinableQueue(Queue):
    pass


class Event(threading.Event):
    def wait(self, timeout=None):
        deadline = None if timeout is None else time.monotonic() + timeout
        while True:
            check_cancel()
            step = _STEP if deadline is None else max(0.0, min(_STEP, deadline - time.monotonic()))
            if super().wait(step):
                return True
            if deadline is not None and time.monotonic() >= deadline:
                return False


class Condition(threading.Condition):
    def wait(self, timeout=None):
        deadline = None if timeout is None else time.monotonic() + timeout
        while True:
            check_cancel()
            step = _STEP if deadline is None else max(0.0, min(_STEP, deadline - time.monotonic()))
            # A notify cannot fall between two steps: wait() returns holding the lock that notify needs.
            if super().wait(step):
                return True
            if deadline is not None and time.monotonic() >= deadline:
                return False


class Process(threading.Thread):
    """A thread with a Process's surface. Like a Process it is a daemon, so it never keeps the app alive."""

    def __init__(self, group=None, target=None, name=None, args=(), kwargs=None, *, daemon=True):
        super().__init__(group, target, name, args, kwargs or {}, daemon=daemon)
        if name is None:   # a real Process is named after its class, as "Download-1"; a Thread would say "Thread-1"
            self._name = f"{type(self).__name__}-{self._name.rsplit('-', 1)[-1].split(' ')[0]}"
        self._exitcode = None
        self._terminated = False

    def start(self):
        # Subclasses override run(), so the child's bootstrap wraps whichever run() this instance has.
        run = self.run

        def bootstrap():
            try:
                run()
                self._exitcode = 0
            except SystemExit as e:
                if self._terminated:
                    self._exitcode = -signal.SIGTERM
                elif e.code is None or isinstance(e.code, int):
                    self._exitcode = e.code or 0
                else:
                    print(e.code, file=sys.stderr)
                    self._exitcode = 1
            except KeyboardInterrupt:
                # A cancelled call ends its waits this way; the thread excepthook decides whether that is worth printing.
                self._exitcode = 1
                raise
            except BaseException:
                # What a real child prints before it exits 1. Without it a dead worker only shows as a stalled
                # download, and its parent's stderr (the tool's) is where the host's log looks.
                self._exitcode = 1
                print(f"Process {self.name}:", file=sys.stderr)
                import traceback
                traceback.print_exc(file=sys.stderr)
        self.run = bootstrap
        super().start()

    def join(self, timeout=None):
        """Thread.join in short steps, so a cancel ends it as it ends any other wait. legendary's main thread waits for
        its download manager here, where a real Ctrl-C reaches it as KeyboardInterrupt; a join that outlived the
        cancel would let a stopped download go on to record the game as installed."""
        if self.ident is None:
            return super().join(timeout)   # not started: Thread's RuntimeError
        deadline = None if timeout is None else time.monotonic() + timeout
        check_cancel()   # also when the thread has just ended with the cancel: Ctrl-C reaches the joiner either way
        while self.is_alive():
            step = _STEP if deadline is None else min(_STEP, deadline - time.monotonic())
            if step <= 0:
                return
            super().join(step)
            check_cancel()

    @property
    def pid(self):
        return self.ident

    @property
    def exitcode(self):
        if self.ident is None or self.is_alive():
            return None
        return 0 if self._exitcode is None else self._exitcode

    def terminate(self):
        """Asks the thread to stop with an exception at its next bytecode; a thread stuck in a C call stays until it returns."""
        if not self.is_alive():
            return
        self._terminated = True
        try:
            import ctypes
            ctypes.pythonapi.PyThreadState_SetAsyncExc(ctypes.c_ulong(self.ident), ctypes.py_object(SystemExit))
        except Exception:   # no ctypes: the daemon thread ends with the app
            pass

    kill = terminate

    def close(self):
        pass


_segments = {}
_segments_lock = threading.Lock()


def _max_segment():
    """gogdl asks for 1 GiB; resident in the app that risks iOS ending it, and gogdl sizes its ring from .size."""
    return int(os.environ.get("MACSHACK_SHM_MAX_MB", "256")) * 1024 * 1024


class SharedMemory:
    """Named byte segments in this process. `buf` is a memoryview of the segment, as the real class's.
    A created segment is at most MACSHACK_SHM_MAX_MB (default 256); `size` reports what it got."""

    def __init__(self, name=None, create=False, size=0):
        with _segments_lock:
            if create:
                if size <= 0:
                    raise ValueError("'size' must be a positive number different from zero")
                size = min(size, _max_segment())
                name = name or "msm_" + uuid.uuid4().hex[:12]
                if name in _segments:
                    raise FileExistsError(name)
                _segments[name] = bytearray(size)
                segment_created(name)
            elif name not in _segments:
                raise FileNotFoundError(name)
            self._name = name
            self._data = _segments[name]
        self._buf = memoryview(self._data)

    @property
    def name(self):
        return self._name

    @property
    def buf(self):
        return self._buf

    @property
    def size(self):
        return len(self._data)

    def close(self):
        if self._buf is not None:
            self._buf.release()
            self._buf = None

    def unlink(self):
        with _segments_lock:
            _segments.pop(self._name, None)


def release_segments(names):
    """Unlinks these segments: their memory goes once no SharedMemory or view of them is left. legendary unlinks its
    segment only at the end of a completed download, and a cancelled one would keep up to MACSHACK_SHM_MAX_MB."""
    with _segments_lock:
        for name in names:
            _segments.pop(name, None)


class _DictProxy(collections.abc.MutableMapping):
    """A Manager's dict. The real one lives in the manager process, so every read hands out a fresh copy and every
    write stores one; gogdl depends on that. Its Download worker takes copy(links[product][i]), a shallow copy, and
    appends the chunk's path to endpoint["parameters"]["path"]: on a plain shared dict that grew the secure link's path
    with every chunk, every request after the first failed, and a game download stalled at 0 MB/s."""

    def __init__(self, *a, **k):
        self._lock = threading.RLock()
        self._data = copy.deepcopy(dict(*a, **k))

    def __getitem__(self, key):
        with self._lock:
            return copy.deepcopy(self._data[key])

    def __setitem__(self, key, value):
        value = copy.deepcopy(value)
        with self._lock:
            self._data[key] = value

    def __delitem__(self, key):
        with self._lock:
            del self._data[key]

    def __iter__(self):
        with self._lock:
            return iter(list(self._data))

    def __len__(self):
        return len(self._data)

    def __contains__(self, key):
        return key in self._data

    def copy(self):   # as DictProxy.copy: a plain dict of its own
        with self._lock:
            return copy.deepcopy(self._data)

    def __repr__(self):
        return repr(self.copy())


class _ListProxy(collections.abc.MutableSequence):
    """A Manager's list, which copies in and out for the same reason as _DictProxy."""

    def __init__(self, items=()):
        self._lock = threading.RLock()
        self._data = copy.deepcopy(list(items))

    def __getitem__(self, i):
        with self._lock:
            return copy.deepcopy(self._data[i])

    def __setitem__(self, i, value):
        value = copy.deepcopy(value)
        with self._lock:
            self._data[i] = value

    def __delitem__(self, i):
        with self._lock:
            del self._data[i]

    def __len__(self):
        return len(self._data)

    def insert(self, i, value):
        value = copy.deepcopy(value)
        with self._lock:
            self._data.insert(i, value)

    def __repr__(self):
        with self._lock:
            return repr(self._data)


class _Manager:
    """What gogdl asks a Manager for. Its containers copy values in and out as the real proxies do; the rest are the
    plain thread-safe objects, since every user is a thread of this process."""

    def dict(self, *a, **k):
        return _DictProxy(*a, **k)

    def list(self, *a):
        return _ListProxy(*a)

    Queue = Queue
    Event = Event
    Lock = staticmethod(threading.Lock)
    RLock = staticmethod(threading.RLock)

    def shutdown(self):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.shutdown()


def Manager():
    return _Manager()


def cpu_count():
    return os.cpu_count()


def freeze_support():
    pass


def current_process():
    return threading.current_thread()


def get_context(method=None):
    import sys
    return sys.modules[__name__]


shared_memory = types.ModuleType("multiprocessing.shared_memory")
shared_memory.SharedMemory = SharedMemory

# multiprocessing.dummy is the real package's own thread-backed flavour; here everything already is.
dummy = types.ModuleType("multiprocessing.dummy")
for _name in ("Process", "Queue", "JoinableQueue", "Event", "Lock", "RLock", "Condition", "Semaphore", "Manager",
              "freeze_support", "current_process", "cpu_count"):
    setattr(dummy, _name, globals()[_name])
