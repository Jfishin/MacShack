# SPDX-License-Identifier: GPL-3.0-or-later
"""Epic in MacShack's Heroic, checked on the Mac: legendary runs as MacShack runs it, through macshack_run.run on
threads of this one process with the kit's stand-ins, against your test sign-in. heroic-kit/test_epic_mac.sh runs it
with LEGENDARY_CONFIG_PATH set to a copy of that sign-in.

  epic_mac_check.py list [--names]          legendary list --platform Windows --json exits 0 and names a game;
                                            prints how many (with --names, each installable one's app name and title)
  epic_mac_check.py install <app> <base>    legendary install into <base>, stopped once 20 MB are on disk (130), then
                                            run again: it resumes and exits 0, and installed.json names the app there
  epic_mac_check.py launch <app>            legendary launch of the installed app, online, with MacShack Play's wine:
                                            the game reaches the host as MacShack starts it (kind windows, its install
                                            folder as root) with Epic's exchange code (checked for length only)

The tools' output goes to a log file (EPIC_MAC_LOG, else a new temporary file deleted at the end), which may hold
secrets. It is printed only on a failure, its last 40 lines, and only through mask(). Run with python3 -I (3.14 or
later) after heroic-kit/python/fetch_tools.sh.
"""
import contextlib
import json
import os
import re
import shutil
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

# The rules of ShackMaskSecrets in host/ShackMask.h, which masks the tools' log and MacShack Play's reports on the
# device, in the same order; that function's comment names this list, so a rule added to one is added to the other.
# heroic-kit/python/tests/test_epic_mac_check.py checks Epic's forms.
MASK_RULES = [re.compile(p) for p in (
    r"""(["'](?:access_token|refresh_token|id_token|session_id|token|password|client_secret|code|code_verifier|serial|client_id|adp_token|device_private_key)["']\s*:\s*["'])[^"']*""",
    r"""\b((?:\w*token\w*|wsSecret|password|hmac|Signature|client_id)=|code=(?!(?:0x)?[0-9a-fA-F]{8}\b))[^~&/?\s"'<>]+""",
    r"""([-?&](?:AUTH_PASSWORD|epicuserid|epicusername)=)[^\s"'&]+""",
    r"""((["'])[-?&]epicusername=)(?:(?!\\?\2).)+""",
    r"""(Exchange code:\s*)[^\s"']+""",
    r"""(Registerring a device\. ID:\s*)[^\s"']+""",
    r"""(AMAZON_GAMES_FUEL_(?:DISPLAY_NAME|ENTITLEMENT_ID)"?(?:=|["']\s*:\s*)(["']))(?:(?!\2)(?:\\.|[^\\\n]))*""",
    r"""(AMAZON_GAMES_FUEL_(?:DISPLAY_NAME|ENTITLEMENT_ID)"?=)(?!["'])[^\n]*""",
)]

MB = 1000 * 1000
MIB = 1024 * 1024
STOP_AT = 20 * MB            # on disk before the first download is stopped
MAX_DOWNLOAD = 2 * 1024 * MIB   # a test game is a small one: the Mac running this may have little space
SPARE = 1024 * MIB           # free space left over once the game is installed
CALL_TIMEOUT = 3600          # seconds: a call still running then is stopped and the check fails

games_started = []   # what the tools asked the host to start (macshack_run.host_start_game's requests)


def mask(text):
    """text with the secrets the host's log masks replaced by <masked>."""
    for rule in MASK_RULES:
        text = rule.sub(r"\1<masked>", text)
    return text


class Failure(Exception):
    pass


class Legendary:
    """Runs a store tool's command lines as the host does: one call per thread, stdout read through a pipe, stderr to
    the log, and each call's env the process's own. legendary's; a subclass names another tool (amazon_mac_check.Nile)."""
    tool = "legendary"
    config_var = "LEGENDARY_CONFIG_PATH"   # the folder the check must be given, never the tool's own
    log_var = "EPIC_MAC_LOG"

    def __init__(self, log_path):
        sys.path[:0] = [os.path.join(HERE, "python"), os.path.join(ROOT, "build", "heroic-kit", "python")]
        # legendary's AES (pycryptodomex) is native: the app embeds its own, so the Mac's wheel stands in, last.
        sys.path.append(os.path.join(ROOT, "build", "heroic-kit", "python-mac"))
        import macshack_run
        self.run_module = macshack_run
        macshack_run.host_start_game = lambda request: games_started.append(request) or 0
        self.log_path = log_path
        self.log_fd = os.open(log_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        self.next_id = 1
        self.secrets = []   # values given on a command line, masked from what is printed as well

    def __call__(self, argv, while_running=None):
        """Runs `<tool> argv`; returns (status, stdout, this call's log text). while_running(call_id) is called
        every 0.2 s until the call returns."""
        call_id, self.next_id = self.next_id, self.next_id + 1
        start = os.lseek(self.log_fd, 0, os.SEEK_END)
        shown = [a if a not in self.secrets else "<masked>" for a in argv]
        os.write(self.log_fd, f"== {self.tool} {' '.join(shown)} (call {call_id})\n".encode())
        out_r, out_w = os.pipe()
        got, result = [], []

        def drain():
            with os.fdopen(out_r, "rb") as f:
                got.append(f.read())
        reader = threading.Thread(target=drain)
        reader.start()

        def call():
            try:
                result.append(self.run_module.run(self.tool, list(argv), dict(os.environ), out_w, self.log_fd,
                                                  call_id))
            finally:
                os.close(out_w)
        thread = threading.Thread(target=call, name=f"{self.tool} call {call_id}")
        thread.start()
        deadline = time.monotonic() + CALL_TIMEOUT
        try:
            while thread.is_alive():
                thread.join(0.2)
                if thread.is_alive() and while_running:
                    while_running(call_id)
                if time.monotonic() > deadline:
                    self.run_module.cancel(call_id)
                    thread.join(60)
                    raise Failure(f"{self.tool} {argv[0]} still ran after {CALL_TIMEOUT} s")
        except KeyboardInterrupt:
            # Ctrl-C stops the call as the host's Stop does. The call's thread is not a daemon, so Python would
            # otherwise wait for the whole download before exiting, and the script's cleanup would wait with it.
            self.run_module.cancel(call_id)
            thread.join(30)
            raise
        reader.join()
        with open(self.log_path, "rb") as f:
            f.seek(start)
            text = f.read().decode(errors="replace")
        return result[0], got[0].decode(errors="replace"), text

    def call_threads(self, call_id):
        return [t for t in threading.enumerate()
                if getattr(getattr(t, "_macshack_call", None), "id", None) == call_id and t.is_alive()]

    def tail(self, lines=40):
        with open(self.log_path, "rb") as f:
            text = f.read().decode(errors="replace")
        for secret in self.secrets:
            text = text.replace(secret, "<masked>")
        return mask("\n".join(text.splitlines()[-lines:]))


def on_disk(folder):
    total = 0
    for parent, _, files in os.walk(folder):
        for name in files:
            try:
                total += os.lstat(os.path.join(parent, name)).st_blocks * 512
            except OSError:   # a file the download renamed or removed meanwhile
                pass
    return total


def installable(games):
    """The Windows games legendary can install itself: not EA-, Ubisoft- or otherwise third-party-managed."""
    for game in games:
        attributes = (game.get("metadata") or {}).get("customAttributes", {})
        if "Windows" in game.get("asset_infos", {}) and not any(
                key in attributes for key in ("ThirdPartyManagedApp", "ThirdPartyManagedProvider", "partnerLinkType")):
            yield game


def check_list(legendary, names):
    # legendary's own default is Mac on darwin, which the Mac is and the kit makes iOS: Windows is what Play runs.
    status, out, _ = legendary(["list", "--platform", "Windows", "--json"])
    if status != 0:
        raise Failure(f"legendary list exited {status}")
    games = json.loads(out)
    if not games:
        raise Failure("legendary list names no game")
    print(f"list: {len(games)} games")
    if names:
        for game in sorted(installable(games), key=lambda g: g["app_title"].lower()):
            print(f"  {game['app_name']}  {game['app_title'].strip()}")


def download_stopped_then_resumed(tool, argv, base):
    """Runs the install `argv` into `base`, stops it once 20 MB are on disk (the tool returns 130, its threads end),
    then runs it again; returns the second run's (status, log text)."""
    stopped = []

    def stop_at_20_mb(call_id):
        written = 0 if stopped else on_disk(base)
        if written >= STOP_AT:
            stopped.append(written)
            tool.run_module.cancel(call_id)
    first_id = tool.next_id
    status, _, _ = tool(argv, stop_at_20_mb)
    if not stopped:
        raise Failure(f"the download ended ({status}) before {STOP_AT // MB} MB were on disk")
    if status != 130:
        raise Failure(f"the stopped download returned {status}, not 130")
    print(f"install: stopped with {stopped[0] / MB:.0f} MB on disk, returned 130")
    deadline = time.monotonic() + 30   # a stopped call's threads end at their next wait
    while tool.call_threads(first_id) and time.monotonic() < deadline:
        time.sleep(0.1)
    if tool.call_threads(first_id):
        raise Failure(f"the stopped download's threads still ran 30 s later: {tool.call_threads(first_id)}")
    status, _, text = tool(argv)
    return status, text


def check_size_and_space(app, size, disk, base):
    """Fails for a download of MAX_DOWNLOAD or more, or when base lacks room for the installed game and SPARE."""
    if size >= MAX_DOWNLOAD:
        raise Failure(f"{app} is a {size / MIB:.0f} MiB download; choose one under {MAX_DOWNLOAD / MIB:.0f} MiB")
    free = shutil.disk_usage(base).free
    if free < disk + SPARE:
        raise Failure(f"{app} needs {disk / MIB:.0f} MiB and {base} has {free / MIB:.0f} MiB free")
    print(f"install: {app}, {size / MIB:.1f} MiB to download")


def check_install(legendary, app, base):
    base = os.path.realpath(base)
    status, out, _ = legendary(["info", app, "--platform", "Windows", "--json"])
    if status != 0:
        raise Failure(f"legendary info {app} exited {status}")
    manifest = json.loads(out).get("manifest") or {}
    size, disk = manifest.get("download_size"), manifest.get("disk_size")
    if not size or not disk:
        raise Failure(f"legendary info {app} gives no Windows download size")
    check_size_and_space(app, size, disk, base)

    argv = ["install", app, "--base-path", base, "--platform", "Windows", "--skip-sdl", "-y"]
    status, text = download_stopped_then_resumed(legendary, argv, base)
    if status != 0:
        raise Failure(f"the resumed download exited {status}")

    sizes = re.findall(r"Download size: ([\d.]+) MiB", text)
    if not sizes:
        raise Failure("the resumed download did not say its download size")
    left = float(sizes[-1]) * MIB
    if left >= size:
        raise Failure(f"the resumed download downloaded it all again ({left / MIB:.1f} of {size / MIB:.1f} MiB)")
    print(f"install: resumed, {left / MIB:.1f} of {size / MIB:.1f} MiB left to download, exited 0")

    with open(os.path.join(os.environ["LEGENDARY_CONFIG_PATH"], "installed.json")) as f:
        installed = json.load(f).get(app)
    path = installed and os.path.realpath(installed.get("install_path", ""))
    if not path or os.path.dirname(path) != base:
        raise Failure(f"installed.json does not name {app} in {base}")
    print(f"install: installed.json names {app} at {path}")


def check_launch(legendary, app):
    with open(os.path.join(os.environ["LEGENDARY_CONFIG_PATH"], "installed.json")) as f:
        installed = json.load(f).get(app)
    if not installed:
        raise Failure(f"{app} is not installed (run install first)")
    root = os.path.normpath(installed["install_path"])
    before = len(games_started)
    # Online, as Heroic launches a game whose settings leave offline mode off: legendary logs in (refreshing the
    # sign-in) and asks Epic for the game's exchange code. No update check: the installed build is the one to start.
    status, _, _ = legendary(["launch", app, "--wine", "/macshack/play/wine", "--skip-version-check"])
    if status != 0:
        raise Failure(f"legendary launch {app} exited {status}")
    started = games_started[before:]
    if len(started) != 1:
        raise Failure(f"legendary launch {app} started {len(started)} games, not one")
    request = started[0]
    exe, args = request.get("exe") or "", request.get("args") or []
    if request.get("kind") != "windows":
        raise Failure(f"the game reached the host as kind {request.get('kind')}, not windows")
    if request.get("root") != root:
        raise Failure(f"the game's root is {request.get('root')}, not its install folder {root}")
    if not exe.startswith(root + os.sep) or not os.path.isfile(exe):
        raise Failure(f"the game's exe {exe} is not a file in {root}")
    if "-AUTH_TYPE=exchangecode" not in args:
        raise Failure("the game's arguments lack -AUTH_TYPE=exchangecode")
    # The exchange code is a live one-time credential: its length is all that is looked at, and nothing about it is
    # printed or kept.
    codes = [a[len("-AUTH_PASSWORD="):] for a in args if a.startswith("-AUTH_PASSWORD=")]
    if len(codes) != 1 or not codes[0]:
        raise Failure("the game's arguments lack a non-empty -AUTH_PASSWORD=")
    print(f"launch: kind windows, root {root}, exe {os.path.relpath(exe, root)}, -AUTH_TYPE=exchangecode, "
          f"-AUTH_PASSWORD=<masked> (not empty)")


def sign_in():
    """For heroic-kit/epic_test_signin.sh: reads legendary.gl/epiclogin's authorizationCode (or the page's whole JSON)
    from stdin and runs `legendary auth --code` with it. Returns the exit status. The code is never printed."""
    answer = sys.stdin.read().strip()
    try:
        code = json.loads(answer)["authorizationCode"]
    except (ValueError, TypeError, KeyError):
        code = answer.strip('"')
    if not code:
        return 1
    with _session() as legendary:
        legendary.secrets.append(code)
        status, _, _ = legendary(["auth", "--code", code])
        if status != 0:
            print(f"legendary auth exited {status}; the last lines of its log, masked:\n{legendary.tail()}",
                  file=sys.stderr)
    return status


def _log_path(runner=Legendary):
    """The runner's log_var (EPIC_MAC_LOG), else a new temporary file, which the caller deletes (it holds the tools'
    unmasked output)."""
    if not os.environ.get(runner.config_var):   # never the tool's own folder, ~/.config/legendary
        raise SystemExit(f"{runner.config_var} is not set (the check's test script sets it)")
    path = os.environ.get(runner.log_var)
    if not path:
        fd, path = tempfile.mkstemp(prefix="epic-mac-", suffix=".log")
        os.close(fd)
    return path


@contextlib.contextmanager
def _session(runner=Legendary):
    own_log = not os.environ.get(runner.log_var)
    legendary = runner(_log_path(runner))
    try:
        yield legendary
    finally:
        os.close(legendary.log_fd)
        if own_log:
            os.remove(legendary.log_path)


def main(argv):
    if argv[:1] == ["list"] and argv[1:] in ([], ["--names"]):
        command = lambda legendary: check_list(legendary, argv[1:] == ["--names"])  # noqa: E731
    elif argv[:1] == ["install"] and len(argv) == 3:
        command = lambda legendary: check_install(legendary, argv[1], argv[2])  # noqa: E731
    elif argv[:1] == ["launch"] and len(argv) == 2:
        command = lambda legendary: check_launch(legendary, argv[1])  # noqa: E731
    else:
        print("usage: epic_mac_check.py list [--names] | install <app> <base> | launch <app>", file=sys.stderr)
        return 2
    return run_command(command)


def run_command(command, runner=Legendary):
    """Runs command(tool) in a session of the runner; returns the exit status. Only masked text is printed."""
    with _session(runner) as legendary:
        try:
            command(legendary)
        except KeyboardInterrupt:   # the call was stopped (see Legendary.__call__)
            print("stopped", file=sys.stderr)
            return 130
        except Exception as e:   # a Failure, or the check's own error: either way only masked text is printed
            message = str(e) if isinstance(e, Failure) else repr(e)
            print(f"FAIL: {mask(message)}\n--- the last 40 lines of the tools' log, masked ---\n{legendary.tail()}",
                  file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
