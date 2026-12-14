#import "ShackPython.h"
#import "ShackHome.h"
#import <Python/Python.h>
#import <TargetConditionals.h>
#import <fcntl.h>
#import <pthread.h>
#import <stdatomic.h>

int (^ShackPythonGameStarter)(NSDictionary *request);

static NSError *err(NSString *msg) { return [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; }

// Read at load, as ShackNode does: once the Steam client has run, the identity hooks make mainBundle answer for Steam.
static NSBundle *gHostBundle;
__attribute__((constructor)) static void captureHostBundle(void) { gHostBundle = NSBundle.mainBundle; }

static pthread_mutex_t gStartLock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic(PyObject *) gRun;   // the macshack_run module, set once everything is in place
static NSString *gHome;

// The pending Python exception as "Type: message", cleared. Holds the GIL.
static NSString *TakeError(void) {
    PyObject *exc = PyErr_GetRaisedException();
    if (!exc) return @"unknown Python error";
    PyObject *text = PyObject_Str(exc);
    const char *message = text ? PyUnicode_AsUTF8(text) : NULL;
    NSString *result = [NSString stringWithFormat:@"%s: %s", Py_TYPE(exc)->tp_name, message ?: "?"];
    Py_XDECREF(text);
    Py_DECREF(exc);
    PyErr_Clear();
    return result;
}

static PyObject *PyString(NSString *s) {
    const char *utf8 = s.UTF8String;   // NULL for a string iOS cannot encode (an unpaired surrogate)
    if (!utf8) { PyErr_SetString(PyExc_ValueError, "string is not valid UTF-8"); return NULL; }
    return PyUnicode_FromString(utf8);
}

// A host_start_game request as Foundation objects: str, int, float and bool as themselves, list and tuple as arrays,
// dict as dictionaries, None as NSNull, anything else (a path object) as its str(). nil with the Python error set.
static id ObjC(PyObject *o) {
    if (o == Py_None) return NSNull.null;
    if (PyBool_Check(o)) return @(o == Py_True);
    if (PyLong_Check(o)) { long long v = PyLong_AsLongLong(o); return v == -1 && PyErr_Occurred() ? nil : @(v); }
    if (PyFloat_Check(o)) return @(PyFloat_AsDouble(o));
    if (PyList_Check(o) || PyTuple_Check(o)) {
        NSMutableArray *array = [NSMutableArray array];
        for (Py_ssize_t i = 0, n = PySequence_Size(o); i < n; i++) {
            PyObject *item = PySequence_GetItem(o, i);
            id value = item ? ObjC(item) : nil;
            Py_XDECREF(item);
            if (!value) return nil;
            [array addObject:value];
        }
        return array;
    }
    if (PyDict_Check(o)) {
        NSMutableDictionary *dict = [NSMutableDictionary dictionary];
        PyObject *key, *value;
        Py_ssize_t pos = 0;
        while (PyDict_Next(o, &pos, &key, &value)) {
            id k = ObjC(key), v = k ? ObjC(value) : nil;
            if (!v) return nil;
            dict[k] = v;
        }
        return dict;
    }
    PyObject *text = PyUnicode_Check(o) ? Py_NewRef(o) : PyObject_Str(o);
    const char *utf8 = text ? PyUnicode_AsUTF8(text) : NULL;
    NSString *s = utf8 ? @(utf8) : nil;
    Py_XDECREF(text);
    return s;
}

// macshack_run.host_start_game. The game may run for hours: the GIL goes while it does, so the tool's other threads
// (and other calls) keep running.
static PyObject *HostStartGame(PyObject *module, PyObject *request) {
    @autoreleasepool {
        id r = ObjC(request);
        if (!r) return NULL;
        if (![r isKindOfClass:NSDictionary.class]) { PyErr_SetString(PyExc_TypeError, "host_start_game takes a dict"); return NULL; }
        int (^starter)(NSDictionary *) = ShackPythonGameStarter;
        if (!starter) return PyLong_FromLong(127);   // as a shell answers for a command it cannot find
        int status;
        Py_BEGIN_ALLOW_THREADS
        status = starter(r);
        Py_END_ALLOW_THREADS
        return PyLong_FromLong(status);
    }
}
static PyMethodDef gHostStartGame = {"host_start_game", HostStartGame, METH_O, "Starts a game through MacShack; returns its exit status."};

// The interpreter, with the settings Python's iOS documentation asks of an embedding app.
static BOOL Initialize(NSError **error) {
    PyPreConfig pre;
    PyPreConfig_InitIsolatedConfig(&pre);
    pre.utf8_mode = 1;
    PyStatus status = Py_PreInitialize(&pre);
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.buffered_stdio = 0;
    config.write_bytecode = 0;   // the app bundle is sealed by its signature
    // Python's handlers include SIGPIPE ignored: a tool writing to a pipe MacShack has closed gets an error, instead of
    // the signal ending MacShack.
    config.install_signal_handlers = 1;
    config.use_system_logger = 1;   // output outside a call (none expected) goes to the system log
#if TARGET_OS_IPHONE
    // The standard library the "Install Python" build step copied into the app. The Mac check leaves it unset: there
    // Python finds its framework's own.
    NSString *pythonHome = [gHostBundle.resourcePath stringByAppendingPathComponent:@"python"];
    if (!PyStatus_Exception(status)) status = PyConfig_SetBytesString(&config, &config.home, pythonHome.fileSystemRepresentation);
#endif
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        if (error) *error = err([NSString stringWithFormat:@"Python did not start: %s%s%s", status.func ?: "", status.func ? ": " : "", status.err_msg ?: ""]);
        return NO;
    }
    PyEval_SaveThread();   // every call takes the GIL for itself (PyGILState_Ensure), this thread included
    return YES;
}

BOOL ShackPythonStart(NSString *home, NSArray<NSString *> *paths, NSError **error) {
    pthread_mutex_lock(&gStartLock);
    BOOL ok = gRun != NULL;
    if (!ok && (Py_IsInitialized() || Initialize(error))) {
        // Kept apart from initializing: when macshack_run is missing (the probe's folder not copied yet), a later start
        // with it in place gets through.
        PyGILState_STATE gil = PyGILState_Ensure();
        PyObject *sysPath = PySys_GetObject("path");   // borrowed
        for (NSString *path in paths.reverseObjectEnumerator) {
            PyObject *s = PyString(path);
            if (s && PySequence_Contains(sysPath, s) == 0) PyList_Insert(sysPath, 0, s);
            Py_XDECREF(s);
        }
        PyErr_Clear();
        PyObject *run = PyImport_ImportModule("macshack_run");
        PyObject *installed = run ? PyObject_CallMethod(run, "install", NULL) : NULL;
        PyObject *hook = installed ? PyCFunction_New(&gHostStartGame, NULL) : NULL;
        ok = hook && PyObject_SetAttrString(run, "host_start_game", hook) == 0;
        if (ok) {
            gHome = home.copy;
            gRun = run;   // keeps the module's reference
        } else {
            if (error) *error = err([@"macshack_run did not load: " stringByAppendingString:TakeError()]);
            Py_XDECREF(run);
        }
        Py_XDECREF(installed);
        Py_XDECREF(hook);
        PyGILState_Release(gil);
    }
    pthread_mutex_unlock(&gStartLock);
    return ok;
}

int ShackPythonRun(NSString *tool, NSArray<NSString *> *argv, NSDictionary<NSString *, NSString *> *env, int outFd, int errFd,
                   int64_t callID) {
    PyObject *run = gRun;
    if (!run) { dprintf(errFd, "MacShack: Python is not started\n"); return 1; }
    @autoreleasepool {
        NSMutableDictionary *callEnv = env.mutableCopy;
        if (!callEnv[@"HOME"]) callEnv[@"HOME"] = gHome;
        PyGILState_STATE gil = PyGILState_Ensure();
        PyObject *toolName = PyString(tool), *args = PyList_New(0), *environ = PyDict_New(), *result = NULL;
        BOOL built = toolName && args && environ;
        for (NSString *arg in argv) {
            PyObject *s = built ? PyString(arg) : NULL;
            built = s && PyList_Append(args, s) == 0;
            Py_XDECREF(s);
        }
        for (NSString *name in callEnv) {
            PyObject *k = built ? PyString(name) : NULL, *v = k ? PyString(callEnv[name]) : NULL;
            built = v && PyDict_SetItem(environ, k, v) == 0;
            Py_XDECREF(k);
            Py_XDECREF(v);
        }
        if (built) result = PyObject_CallMethod(run, "run", "OOOiiL", toolName, args, environ, outFd, errFd, (long long)callID);
        int status = result ? (int)PyLong_AsLong(result) : -1;
        if (status == -1 && PyErr_Occurred()) {
            dprintf(errFd, "MacShack: %s\n", TakeError().UTF8String);
            status = 1;
        }
        Py_XDECREF(result);
        Py_XDECREF(toolName);
        Py_XDECREF(args);
        Py_XDECREF(environ);
        PyGILState_Release(gil);
        return status;
    }
}

void ShackPythonCancel(int64_t callID) {
    PyObject *run = gRun;
    if (!run) return;
    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject *result = PyObject_CallMethod(run, "cancel", "L", (long long)callID);
    if (!result) NSLog(@"[MacShack] Python cancel %lld: %@", (long long)callID, TakeError());
    Py_XDECREF(result);
    PyGILState_Release(gil);
}

void ShackPythonProbe(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    NSString *logs = [docs stringByAppendingPathComponent:@"Logs"], *result = [logs stringByAppendingPathComponent:@"python-probe.txt"];
    [fm createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:result error:nil];
    void (^finish)(NSString *) = ^(NSString *text) {
        [text writeToFile:result atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSLog(@"[MacShack] python probe: %@", text);
    };
    // The probe's Python (the kit's stand-ins, gogdl and its packages) is GPL and stays out of the MIT app: it arrives
    // in Documents and runs from where the kit will live, a fresh copy each time.
    NSString *kit = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"MacShack/heroic-probe"];
    NSError *e = nil;
    [fm removeItemAtPath:kit error:nil];
    if (![fm createDirectoryAtPath:kit.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&e] ||
        ![fm copyItemAtPath:[docs stringByAppendingPathComponent:@"HeroicProbe/python"] toPath:kit error:&e]) {
        finish([NSString stringWithFormat:@"no probe folder: %@\n", e.localizedDescription]); return;
    }
    // HOME as Heroic will have it, as the Node probe has it: the shared home, else Library/Caches.
    NSString *group = ShackHomeGroup();
    NSString *home = group ? [group stringByAppendingPathComponent:@"Home"] : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
    [fm createDirectoryAtPath:home withIntermediateDirectories:YES attributes:nil error:nil];
    if (!ShackPythonStart(home, @[kit], &e)) { finish([NSString stringWithFormat:@"start failed: %@\n", e.localizedDescription]); return; }
    // Each tool's output in a file of its own, read back for its version.
    NSString *gogdlOut = [NSTemporaryDirectory() stringByAppendingPathComponent:@"python-probe-gogdl.txt"];
    NSString *legendaryOut = [NSTemporaryDirectory() stringByAppendingPathComponent:@"python-probe-legendary.txt"];
    int gogdlFd = open(gogdlOut.fileSystemRepresentation, O_RDWR | O_CREAT | O_TRUNC, 0644);
    int legendaryFd = open(legendaryOut.fileSystemRepresentation, O_RDWR | O_CREAT | O_TRUNC, 0644);
    int errFd = open([logs stringByAppendingPathComponent:@"python.log"].fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (gogdlFd < 0 || legendaryFd < 0 || errFd < 0) { finish([NSString stringWithFormat:@"cannot open the output files: %s\n", strerror(errno)]); return; }
    // All at once, as Heroic runs them when it refreshes the library during a download. legendary imports
    // pycryptodomex's AES as it loads, and macshack_probe_aes (prep/python/push_probe.sh) decrypts with AES-GCM: both
    // need the app's own pycryptodomex (prep/python/fetch_pycryptodomex.sh), from the Python home's site-packages.
    __block int gogdl = -1, legendary = -1, aes = -1, exit2 = -1;
    dispatch_group_t calls = dispatch_group_create();
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    dispatch_group_async(calls, queue, ^{ gogdl = ShackPythonRun(@"gogdl", @[@"--version"], @{}, gogdlFd, errFd, 1); });
    dispatch_group_async(calls, queue, ^{ exit2 = ShackPythonRun(@"macshack_probe_exit:main", @[], @{}, errFd, errFd, 2); });
    dispatch_group_async(calls, queue, ^{ legendary = ShackPythonRun(@"legendary", @[@"-V"], @{}, legendaryFd, errFd, 3); });
    dispatch_group_async(calls, queue, ^{ aes = ShackPythonRun(@"macshack_probe_aes:main", @[], @{}, errFd, errFd, 4); });
    if (dispatch_group_wait(calls, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC))) { finish(@"no end after 120 s\n"); return; }
    close(gogdlFd);
    close(legendaryFd);
    close(errFd);
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSString *version = [[NSString stringWithContentsOfFile:gogdlOut encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:space];
    // legendary says: legendary version "0.21.1", codename "Lowlife"
    NSString *legendaryText = [[NSString stringWithContentsOfFile:legendaryOut encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:space];
    NSString *legendaryVersion = nil;
    NSRange quoted = legendaryText ? [legendaryText rangeOfString:@"(?<=version \")[^\"]+" options:NSRegularExpressionSearch] : (NSRange){NSNotFound, 0};
    if (quoted.location != NSNotFound) legendaryVersion = [legendaryText substringWithRange:quoted];
    if (gogdl == 0 && version.length && legendary == 0 && legendaryVersion && aes == 0 && exit2 == 2)
        finish([NSString stringWithFormat:@"python probe ok gogdl %@ legendary %@ aes-gcm=ok exit2=%d\n", version, legendaryVersion, exit2]);
    else
        finish([NSString stringWithFormat:@"python probe failed: gogdl status %d output \"%@\" legendary status %d output \"%@\" aes-gcm status %d exit2=%d (Documents/Logs/python.log)\n",
                gogdl, version ?: @"", legendary, legendaryText ?: @"", aes, exit2]);
}
