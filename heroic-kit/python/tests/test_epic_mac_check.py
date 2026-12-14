# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests for the Mac Epic check (heroic-kit/epic_mac_check.py): its mask, which filters everything the check prints from
the tools' output (its rules are a copy of ShackMaskSecrets' in host/ShackMask.h, which masks the tools' log on the
device), and what it asks legendary. Run: python3 -I -m unittest discover -s tests -v"""
import contextlib
import io
import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import unittest.mock

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..", "..")
sys.path.insert(0, os.path.join(ROOT, "heroic-kit"))

import amazon_mac_check  # noqa: E402
import epic_mac_check  # noqa: E402

mask = epic_mac_check.mask


class MaskTests(unittest.TestCase):
    def test_epics_forms_are_masked(self):
        # The forms the host's channel probe (host/probe/test_heroic_channel.m) checks for legendary.
        for before, after in [
            ("-AUTH_PASSWORD=abc123", "-AUTH_PASSWORD=<masked>"),
            ("com.epicgames.launcher://apps/App?AUTH_PASSWORD=abc", "com.epicgames.launcher://apps/App?AUTH_PASSWORD=<masked>"),
            ("x://a?action=launch&AUTH_PASSWORD=abc", "x://a?action=launch&AUTH_PASSWORD=<masked>"),
            ("-AUTH_PASSWORD= -AUTH_TYPE=exchangecode", "-AUTH_PASSWORD= -AUTH_TYPE=exchangecode"),   # offline: none
            ('{"code": "abc"}', '{"code": "<masked>"}'),
            ("Exchange code: abc", "Exchange code: <masked>"),
            ("https://e.example/m?__token__=exp=1~hmac=abc&ak_token=xyz",
             "https://e.example/m?__token__=<masked>~hmac=<masked>&ak_token=<masked>"),
            ("https://e.example/c?Signature=abc&Expires=1", "https://e.example/c?Signature=<masked>&Expires=1"),
            ('"displayName": "Name"', '"displayName": "Name"'),
            # Wine's +seh lines name an exception by its NT status; a code of any other form is still a secret.
            ("seh:dispatch_exception code=c0000005 flags=0", "seh:dispatch_exception code=c0000005 flags=0"),
            ("seh:dispatch_exception code=0x80000003 flags=0", "seh:dispatch_exception code=0x80000003 flags=0"),
            ("x?code=0123456789abcdef0123456789abcdef&y=1", "x?code=<masked>&y=1"),
            ("code=c0000005ab", "code=<masked>"),
            # legendary's launch names the account (core.py's egl_parameters, and its link2ea/uplay links): its id and
            # display name, which can hold spaces, are masked in each form a log carries them.
            ("-epicuserid=0123abcd -epiclocale=en", "-epicuserid=<masked> -epiclocale=en"),
            ("-epicusername=Name -epicuserid=0123abcd", "-epicusername=<masked> -epicuserid=<masked>"),
            ('-AUTH_TYPE=exchangecode "-epicusername=Some Name" -epiclocale=en',
             '-AUTH_TYPE=exchangecode "-epicusername=<masked>" -epiclocale=en'),
            ("Launch command: x.exe '-epicusername=Some Name' -epicuserid=0123abcd",
             "Launch command: x.exe '-epicusername=<masked>' -epicuserid=<masked>"),
            ('args = "-AUTH_PASSWORD=abc \\"-epicusername=Some Name\\" -epicuserid=0123abcd";',
             'args = "-AUTH_PASSWORD=<masked> \\"-epicusername=<masked>\\" -epicuserid=<masked>";'),
            ('x.play://run?args=-epicuserid=0123abcd "-epicusername=Some Name"&exe=/g/x.exe',
             'x.play://run?args=-epicuserid=<masked> "-epicusername=<masked>"&exe=/g/x.exe'),
            ("link2ea://launchgame/App?AUTH_TYPE=exchangecode&epicusername=Some+Name&epicuserid=0123abcd",
             "link2ea://launchgame/App?AUTH_TYPE=exchangecode&epicusername=<masked>&epicuserid=<masked>"),
        ]:
            self.assertEqual(mask(before), after)

    def test_every_secret_json_key_is_masked(self):
        # legendary's user.json and Epic's OAuth answers name these.
        for key in ("access_token", "refresh_token", "id_token", "session_id", "token", "password", "client_secret",
                    "code"):
            self.assertEqual(mask(f'{{"{key}": "s3cret", "account_id": "a1"}}'),
                             f'{{"{key}": "<masked>", "account_id": "a1"}}', key)
            self.assertEqual(mask(f"{{'{key}':'s3cret'}}"), f"{{'{key}':'<masked>'}}", key)

    def test_amazons_sign_in_and_tokens_are_masked(self):
        # nile auth's JSON (its url carries the client id) and nile register's token response, a Python dict.
        signin = ('{"client_id": "abc", "code_verifier": "def", "serial": "ABC123", "url": '
                  '"https://www.amazon.com/ap/signin?openid.return_to=x&client_id=0123abcd&code_challenge=zz"}')
        self.assertEqual(mask(signin),
                         '{"client_id": "<masked>", "code_verifier": "<masked>", "serial": "<masked>", "url": '
                         '"https://www.amazon.com/ap/signin?openid.return_to=x&client_id=<masked>&code_challenge=zz"}')
        tokens = "{'access_token': 'Atna|x', 'refresh_token': 'Atnr|y', 'adp_token': '{enc:z}', 'device_private_key': 'MIIE'}"
        self.assertEqual(mask(tokens), "{'access_token': '<masked>', 'refresh_token': '<masked>', "
                                       "'adp_token': '<masked>', 'device_private_key': '<masked>'}")
        self.assertEqual(mask("INFO [AUTH_MANAGER]:\t Registerring a device. ID: 4142434445"),
                         "INFO [AUTH_MANAGER]:\t Registerring a device. ID: <masked>")
        self.assertEqual(mask("seh code=c0000005 flags=0"), "seh code=c0000005 flags=0")

    def test_amazons_account_values_are_masked(self):
        for text, kept in (
            ("AMAZON_GAMES_FUEL_DISPLAY_NAME=Jane Doe", "AMAZON_GAMES_FUEL_DISPLAY_NAME=<masked>"),
            ('"AMAZON_GAMES_FUEL_DISPLAY_NAME": "Jane \'J\' Doe"', '"AMAZON_GAMES_FUEL_DISPLAY_NAME": "<masked>"'),
            ("AMAZON_GAMES_FUEL_ENTITLEMENT_ID=4f1c-77", "AMAZON_GAMES_FUEL_ENTITLEMENT_ID=<masked>"),
            ('"AMAZON_GAMES_FUEL_ENTITLEMENT_ID": "4f1c-77"', '"AMAZON_GAMES_FUEL_ENTITLEMENT_ID": "<masked>"'),
            ('AMAZON_GAMES_FUEL_DISPLAY_NAME="Jane Doe" X=1', 'AMAZON_GAMES_FUEL_DISPLAY_NAME="<masked>" X=1'),
            ('AMAZON_GAMES_FUEL_ENTITLEMENT_ID="4f1c-77"', 'AMAZON_GAMES_FUEL_ENTITLEMENT_ID="<masked>"'),
        ):
            self.assertEqual(mask(text), kept)
        self.assertEqual(mask("AMAZON_GAMES_FUEL_PRODUCT_SKU=sku1"), "AMAZON_GAMES_FUEL_PRODUCT_SKU=sku1")
        # A quoted value may hold escaped quotes (JSON), and either quote may be used (a Python dict, a shell).
        for text in ('{"AMAZON_GAMES_FUEL_DISPLAY_NAME": "Ann \\"Bee\\" Cole"}',
                     "{'AMAZON_GAMES_FUEL_DISPLAY_NAME': 'Ann Cole'}", "AMAZON_GAMES_FUEL_DISPLAY_NAME='Ann Cole'"):
            for word in ("Ann", "Bee", "Cole"):
                self.assertNotIn(word, mask(text), text)
        self.assertEqual(mask('AMAZON_GAMES_FUEL_DISPLAY_NAME="a \\"b\\" c"'), 'AMAZON_GAMES_FUEL_DISPLAY_NAME="<masked>"')
        # The registry's form (Play writes them to HKCU\Environment in user.reg): the name quoted too.
        for text in ('"AMAZON_GAMES_FUEL_DISPLAY_NAME"="Ann Cole"', '"AMAZON_GAMES_FUEL_DISPLAY_NAME"="Ann \\"Bee\\" Cole"'):
            self.assertEqual(mask(text), '"AMAZON_GAMES_FUEL_DISPLAY_NAME"="<masked>"', text)
        self.assertEqual(mask('"AMAZON_GAMES_FUEL_ENTITLEMENT_ID"="4f1c-77"\n"TMP"="x"'),
                         '"AMAZON_GAMES_FUEL_ENTITLEMENT_ID"="<masked>"\n"TMP"="x"')

    def test_every_secret_query_name_is_masked(self):
        for name in ("token", "access_token", "refresh_token", "__token__", "ak_token", "wsSecret", "code", "password",
                     "hmac", "Signature"):
            self.assertEqual(mask(f"https://h.example/p?{name}=s3cret&x=1"), f"https://h.example/p?{name}=<masked>&x=1",
                             name)

    def test_the_rules_are_the_hosts(self):
        # The two lists are kept in step by hand (each names the other); this says when they are not.
        with open(os.path.join(ROOT, "host", "ShackMask.h")) as f:
            source = f.read()
        body = source[source.index("static inline NSString *ShackMaskSecrets("):]
        body = body[:body.index("\n}\n")]
        host = [re.sub(r"\\(.)", r"\1", p) for p in re.findall(r'rule\(@"((?:[^"\\]|\\.)*)"\)', body)]
        self.assertEqual([r.pattern for r in epic_mac_check.MASK_RULES], host)


def windows_game(app_name, **attributes):
    return {"app_name": app_name, "app_title": app_name.title(), "asset_infos": {"Windows": {}},
            "metadata": {"customAttributes": {k: {"value": v} for k, v in attributes.items()}}}


class ListTests(unittest.TestCase):
    def test_list_asks_for_windows_games(self):
        # legendary lists the Mac's games unless told a platform: its default is Mac when sys.platform is darwin, which
        # it is on the Mac and, through the kit, on iOS. A library of Windows games then listed only its Mac ones.
        library = {"Windows": [windows_game("deathsdoor"), windows_game("sugar"),
                               windows_game("origin", ThirdPartyManagedApp="Origin")],
                   "Mac": [windows_game("deathsdoor")]}
        asked = []

        def legendary(argv):
            asked.append(argv)
            platform = argv[argv.index("--platform") + 1] if "--platform" in argv else "Mac"
            return 0, json.dumps(library[platform]), ""
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            epic_mac_check.check_list(legendary, names=True)
        self.assertEqual(out.getvalue(), "list: 3 games\n  deathsdoor  Deathsdoor\n  sugar  Sugar\n")
        self.assertEqual(asked, [["list", "--platform", "Windows", "--json"]])


class LaunchTests(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = os.path.join(d.name, "games", "Game")
        self.exe = os.path.join(self.root, "Bin", "Win64", "Game.exe")
        os.makedirs(os.path.dirname(self.exe))
        open(self.exe, "w").close()
        with open(os.path.join(d.name, "installed.json"), "w") as f:
            json.dump({"App": {"app_name": "App", "install_path": self.root}}, f)
        patcher = unittest.mock.patch.dict(os.environ, {"LEGENDARY_CONFIG_PATH": d.name})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(epic_mac_check.games_started.clear)

    def launch(self, code, root=None):
        asked = []

        def legendary(argv):   # what the stand-in subprocess hands the host for legendary's launch
            asked.append(argv)
            epic_mac_check.games_started.append({
                "kind": "windows", "exe": self.exe, "root": root or self.root,
                "args": ["-AUTH_LOGIN=unused", f"-AUTH_PASSWORD={code}", "-AUTH_TYPE=exchangecode", "-epicapp=App"]})
            return 0, "", ""
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            epic_mac_check.check_launch(legendary, "App")
        self.assertEqual(asked, [["launch", "App", "--wine", "/macshack/play/wine", "--skip-version-check"]])
        return out.getvalue()

    def test_the_launch_reaches_the_host_with_an_exchange_code_never_shown(self):
        out = self.launch("0123456789abcdef0123456789abcdef")
        self.assertEqual(out, f"launch: kind windows, root {self.root}, exe {os.path.join('Bin', 'Win64', 'Game.exe')}, "
                              "-AUTH_TYPE=exchangecode, -AUTH_PASSWORD=<masked> (not empty)\n")
        self.assertNotIn("0123456789abcdef", out)

    def test_an_empty_exchange_code_or_a_wrong_root_fails(self):
        with self.assertRaisesRegex(epic_mac_check.Failure, "non-empty -AUTH_PASSWORD="):
            self.launch("")
        with self.assertRaisesRegex(epic_mac_check.Failure, "not its install folder") as caught:
            self.launch("s3cret", root=os.path.dirname(self.root))
        self.assertNotIn("s3cret", str(caught.exception))


def slow_download():
    """A legendary stand-in for the Ctrl-C test: marks that it started, then downloads for 30 s, stopping at a cancel."""
    with open(os.environ["SLOW_DOWNLOAD_STARTED"], "w"):
        pass
    for _ in range(300):
        time.sleep(0.1)


class InterruptTests(unittest.TestCase):
    def test_ctrl_c_stops_the_download(self):
        # The call's thread is not a daemon: without a cancel, Python waits for the whole download before it exits,
        # and test_epic_mac.sh's trap, which deletes the sign-in's copy and the game, waits with it.
        with tempfile.TemporaryDirectory() as d:
            started = os.path.join(d, "started")
            env = dict(os.environ, LEGENDARY_CONFIG_PATH=d, EPIC_MAC_LOG=os.path.join(d, "tools.log"),
                       SLOW_DOWNLOAD_STARTED=started)
            script = ("import sys; sys.path[:0] = sys.argv[1:3]; import epic_mac_check as e; l = e.Legendary(e._log_path()); "
                      "l.run_module.TOOLS['legendary'] = 'test_epic_mac_check:slow_download'; l(['install', 'App'])")
            p = subprocess.Popen([sys.executable, "-I", "-c", script, HERE, os.path.join(ROOT, "heroic-kit")], env=env,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.addCleanup(p.kill)
            deadline = time.monotonic() + 20
            while not os.path.exists(started) and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertTrue(os.path.exists(started))
            sent = time.monotonic()
            p.send_signal(signal.SIGINT)
            try:
                p.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.fail("the download went on after Ctrl-C")
            self.assertLess(time.monotonic() - sent, 10)


class AmazonTests(unittest.TestCase):
    def test_amazon_check_masks_its_output(self):
        # A failure prints its message and the tools' log, and both go through mask(), as Epic's do.
        with tempfile.TemporaryDirectory() as d:
            log = os.path.join(d, "tools.log")
            with open(log, "w") as f:
                f.write('{"access_token": "TOKENLOG1", "code": "CODELOG1"}\n')
            env = {"NILE_CONFIG_PATH": d, "AMAZON_MAC_LOG": log}

            def check_list(nile, names):
                raise epic_mac_check.Failure("refresh_token=SECRETMSG1 was refused")
            err = io.StringIO()
            with unittest.mock.patch.dict(os.environ, env), \
                    unittest.mock.patch.object(amazon_mac_check, "check_list", check_list), \
                    contextlib.redirect_stderr(err):
                self.assertEqual(amazon_mac_check.main(["list"]), 1)
        self.assertIn("refresh_token=<masked>", err.getvalue())
        self.assertIn('"access_token": "<masked>"', err.getvalue())
        for secret in ("SECRETMSG1", "TOKENLOG1", "CODELOG1"):
            self.assertNotIn(secret, err.getvalue())

    def test_the_command_line_is_checked(self):
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            for argv in ([], ["list", "x"], ["install", "id"], ["launch"], ["nope"], ["signin-url"]):
                self.assertEqual(amazon_mac_check.main(argv), 2, argv)
        self.assertIn("usage: amazon_mac_check.py", err.getvalue())

    def test_the_authorization_code_comes_from_the_pasted_address(self):
        url = "https://www.amazon.com/?openid.assoc_handle=x&openid.oa2.authorization_code=ANAMZNCODE1&openid.mode=id_res"
        self.assertEqual(amazon_mac_check.authorization_code(f" {url}\n"), "ANAMZNCODE1")
        self.assertEqual(amazon_mac_check.authorization_code(f"'{url}'"), "ANAMZNCODE1")
        self.assertIsNone(amazon_mac_check.authorization_code("https://www.amazon.com/?openid.mode=cancel"))


    def launch_amazon(self, entitlement):
        with tempfile.TemporaryDirectory() as d:
            config = os.path.join(d, "nile_config")
            root = os.path.join(d, "games", "Game")
            os.makedirs(os.path.join(config, "nile"))
            os.makedirs(root)
            exe = os.path.join(root, "Game.exe")
            open(exe, "w").close()
            with open(os.path.join(config, "nile", "installed.json"), "w") as f:
                json.dump([{"id": "PRODUCT1", "path": root}], f)
            with open(os.path.join(config, "nile", "library.json"), "w") as f:   # the entry's id is not the product's
                json.dump([{"id": "ENTITLEMENT1", "product": {"id": "PRODUCT1"}}], f)

            def nile(argv):
                env = {name: "x" for name in amazon_mac_check.AMAZON_VARIABLES}
                env["AMAZON_GAMES_FUEL_ENTITLEMENT_ID"] = entitlement
                epic_mac_check.games_started.append({"kind": "windows", "exe": exe, "root": root, "env": env,
                                                     "prefix": os.path.join(d, "prefix")})
                return 0, "", ""
            self.addCleanup(epic_mac_check.games_started.clear)
            out = io.StringIO()
            with unittest.mock.patch.dict(os.environ, {"NILE_CONFIG_PATH": config}), contextlib.redirect_stdout(out):
                amazon_mac_check.check_launch(nile, "PRODUCT1")
            return out.getvalue()

    def test_the_launch_compares_the_library_entrys_id_not_the_product_id(self):
        self.assertIn("5 Amazon variables set", self.launch_amazon("ENTITLEMENT1"))
        with self.assertRaisesRegex(epic_mac_check.Failure, "library entry's id") as caught:
            self.launch_amazon("PRODUCT1")   # the product id: what the old check wanted
        self.assertNotIn("ENTITLEMENT1", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
