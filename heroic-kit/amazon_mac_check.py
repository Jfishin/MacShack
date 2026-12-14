# SPDX-License-Identifier: GPL-3.0-or-later
"""Amazon in MacShack's Heroic, checked on the Mac: nile runs as MacShack runs it, through macshack_run.run on threads
of this one process with the kit's stand-ins, against your test sign-in. heroic-kit/test_amazon_mac.sh runs it with
NILE_CONFIG_PATH set to a copy of that sign-in (the folder that holds nile's own `nile` folder, as in Heroic).

  amazon_mac_check.py list [--names]        nile library sync, then library list --json: prints how many games (with
                                            --names, each one's title and id)
  amazon_mac_check.py install <id> <base>   nile install into <base> (--base-path, as Heroic runs it), stopped once
                                            20 MB are on disk (130), then run again: it exits 0, leaves no .patch
                                            file and installed.json names the game there
  amazon_mac_check.py launch <id>           nile launch of the installed game with MacShack Play's wine and a prefix:
                                            the game reaches the host as MacShack starts it (kind windows, its install
                                            folder as root) with the five Amazon variables nile sets
                                            (checked at the host request; Play puts them in the prefix's registry,
                                            HKCU\Environment, the folders under C:\macshack\amazon, and removes them when
                                            the game ends or at the next start; untested with a game that uses Amazon's
                                            game SDK)

heroic-kit/amazon_test_signin.sh makes the sign-in with signin-begin, signin-url and signin-finish <login file>: the
login data nile prints is kept in a 600 file and the copied address arrives on stdin (from the clipboard); none of it
is ever printed.

The tools' output goes to a log file (AMAZON_MAC_LOG, else a new temporary file deleted at the end), which may hold
secrets. It is printed only on a failure, its last 40 lines, and only through mask(). Run with python3 -I (3.14 or
later) after heroic-kit/python/fetch_tools.sh.
"""
import json
import os
import re
import sys
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)   # python -I does not
import epic_mac_check  # noqa: E402
from epic_mac_check import Failure, MIB, on_disk  # noqa: E402

AMAZON_VARIABLES = ("FUEL_DIR", "AMAZON_GAMES_SDK_PATH", "AMAZON_GAMES_FUEL_ENTITLEMENT_ID",
                    "AMAZON_GAMES_FUEL_PRODUCT_SKU", "AMAZON_GAMES_FUEL_DISPLAY_NAME")
NO_CODE = 64   # signin-finish: the address held no sign-in code (amazon_test_signin.sh says so)
REGISTERED = re.compile(r"\[AUTH_MANAGER\]:.*Succesfully registered a device")   # as Heroic's user.ts looks for it


class Nile(epic_mac_check.Legendary):
    tool = "nile"
    config_var = "NILE_CONFIG_PATH"
    log_var = "AMAZON_MAC_LOG"


def installed(app):
    """nile's installed.json entry for the game (a list of {id, path, version, size}), or None."""
    try:
        with open(os.path.join(os.environ["NILE_CONFIG_PATH"], "nile", "installed.json")) as f:
            return next((g for g in json.load(f) if g.get("id") == app), None)
    except (OSError, ValueError):
        return None


def entitlement_id(app):
    """The library entry's own id (what nile sets AMAZON_GAMES_FUEL_ENTITLEMENT_ID to) of the game whose product id is
    app. It is per account: never put it in a message."""
    with open(os.path.join(os.environ["NILE_CONFIG_PATH"], "nile", "library.json")) as f:
        return next((g.get("id") for g in json.load(f) if g.get("product", {}).get("id") == app), None)


def check_list(nile, names):
    status, _, _ = nile(["library", "sync"])   # as Heroic's refreshNile runs it; Heroic reads library.json after
    if status != 0:
        raise Failure(f"nile library sync exited {status}")
    status, out, _ = nile(["library", "list", "--json"])
    if status != 0:
        raise Failure(f"nile library list exited {status}")
    games = json.loads(out)
    if not games:
        raise Failure("nile library list names no game")
    print(f"list: {len(games)} games")
    if names:
        for game in sorted(games, key=lambda g: (g["product"].get("title") or "").lower()):
            print(f"  {(game['product'].get('title') or '').strip()}  {game['product']['id']}")


def check_install(nile, app, base):
    base = os.path.realpath(base)
    status, out, _ = nile(["install", "--info", "--json", app])   # as Heroic's getInstallInfo runs it
    if status != 0:
        raise Failure(f"nile install --info {app} exited {status}")
    size = json.loads(out).get("download_size")
    if not size:
        raise Failure(f"nile install --info {app} gives no download size")
    epic_mac_check.check_size_and_space(app, size, size, base)   # nile gives no disk size: the download's

    argv = ["install", "--base-path", base, app]   # as Heroic's install runs it (it adds --max-workers when set)
    status, _ = epic_mac_check.download_stopped_then_resumed(nile, argv, base)
    if status != 0:
        raise Failure(f"the resumed download exited {status}")
    game = installed(app)
    path = game and os.path.realpath(game.get("path", ""))
    if not path or os.path.dirname(path) != base:
        raise Failure(f"installed.json does not name {app} in {base}")
    left = [os.path.join(p, f) for p, _, files in os.walk(path) for f in files if f.endswith(".patch")]
    if left:
        raise Failure(f"the resumed download left {len(left)} unfinished .patch files")
    print(f"install: resumed, exited 0, {on_disk(path) / MIB:.1f} MiB on disk, installed.json names {app} at {path}")


def check_launch(nile, app):
    game = installed(app)
    if not game:
        raise Failure(f"{app} is not installed (run install first)")
    root = os.path.normpath(game["path"])
    prefix = os.path.join(os.path.dirname(os.path.normpath(os.environ["NILE_CONFIG_PATH"])), "prefix")
    before = len(epic_mac_check.games_started)
    # As Heroic's launch runs it: --wine and --wine-prefix, then the id. nile starts the game through Popen, which the
    # kit's stand-in hands to the host; nothing is started here.
    status, _, _ = nile(["launch", "--wine", "/macshack/play/wine", "--wine-prefix", prefix, app])
    if status != 0:
        raise Failure(f"nile launch {app} exited {status}")
    started = epic_mac_check.games_started[before:]
    if len(started) != 1:
        raise Failure(f"nile launch {app} started {len(started)} games, not one")
    request = started[0]
    exe, env = request.get("exe") or "", request.get("env") or {}
    if request.get("kind") != "windows":
        raise Failure(f"the game reached the host as kind {request.get('kind')}, not windows")
    if request.get("root") != root:
        raise Failure(f"the game's root is {request.get('root')}, not its install folder {root}")
    if request.get("prefix") != prefix:
        raise Failure(f"the game's prefix is {request.get('prefix')}, not {prefix}")
    if not exe.startswith(root + os.sep) or not os.path.isfile(exe):
        raise Failure(f"the game's exe {exe} is not a file in {root}")
    # The values are the account's (its name and the game's entitlement): only that they are there is looked at.
    missing = [name for name in AMAZON_VARIABLES if not env.get(name)]
    if missing:
        raise Failure(f"the game's environment lacks {', '.join(missing)}")
    if env["AMAZON_GAMES_FUEL_ENTITLEMENT_ID"] != entitlement_id(app):   # nile's library entry id, not the product id
        raise Failure("AMAZON_GAMES_FUEL_ENTITLEMENT_ID is not the library entry's id")
    print(f"launch: kind windows, root {root}, exe {os.path.relpath(exe, root)}, "
          f"{len(AMAZON_VARIABLES)} Amazon variables set (values not shown)")


def signin_begin(login):
    """`nile auth --login --non-interactive`: its JSON (client_id, code_verifier, serial, url) goes to the file `login`
    (600) and nowhere else."""
    with epic_mac_check._session(Nile) as nile:
        status, out, _ = nile(["auth", "--login", "--non-interactive"])
        if status != 0 or not out.strip():
            print(f"nile auth exited {status}; the last lines of its log, masked:\n{nile.tail()}", file=sys.stderr)
            return status or 1
        data = json.loads(out)
        if not all(data.get(k) for k in ("client_id", "code_verifier", "serial", "url")):
            print("nile's login data lacks a field", file=sys.stderr)
            return 1
        fd = os.open(login, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump(data, f)
    return 0


def signin_url(login):
    """Prints the login page's address, for the shell to hand to `open` and nowhere else."""
    with open(login) as f:
        print(json.load(f)["url"])
    return 0


def authorization_code(address):
    """openid.oa2.authorization_code from the address the browser ended on, or None."""
    query = urllib.parse.parse_qs(urllib.parse.urlparse(address.strip().strip("\"'")).query)
    return (query.get("openid.oa2.authorization_code") or [None])[0]


def signin_finish(login):
    """Reads the copied address from stdin and runs `nile register` with its code and the login file's values. Returns
    the exit status; nothing read or made here is printed."""
    code = authorization_code(sys.stdin.read())
    if not code:
        print("The address has no openid.oa2.authorization_code.", file=sys.stderr)
        return NO_CODE
    with open(login) as f:
        data = json.load(f)
    with epic_mac_check._session(Nile) as nile:
        nile.secrets.extend([code, data["code_verifier"], data["serial"], data["client_id"]])
        status, _, text = nile(["register", "--code", code, "--code-verifier", data["code_verifier"],
                                "--serial", data["serial"], "--client-id", data["client_id"]])
        if status != 0 or not REGISTERED.search(text):
            print(f"nile register exited {status} without its success line; the last lines of its log, masked:\n"
                  f"{nile.tail()}", file=sys.stderr)
            return status or 1
    return 0


def main(argv):
    if argv[:1] == ["list"] and argv[1:] in ([], ["--names"]):
        command = lambda nile: check_list(nile, argv[1:] == ["--names"])  # noqa: E731
    elif argv[:1] == ["install"] and len(argv) == 3:
        command = lambda nile: check_install(nile, argv[1], argv[2])  # noqa: E731
    elif argv[:1] == ["launch"] and len(argv) == 2:
        command = lambda nile: check_launch(nile, argv[1])  # noqa: E731
    elif len(argv) == 2 and argv[0] in ("signin-begin", "signin-url", "signin-finish"):
        return {"signin-begin": signin_begin, "signin-url": signin_url, "signin-finish": signin_finish}[argv[0]](argv[1])
    else:
        print("usage: amazon_mac_check.py list [--names] | install <id> <base> | launch <id>", file=sys.stderr)
        return 2
    return epic_mac_check.run_command(command, Nile)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
