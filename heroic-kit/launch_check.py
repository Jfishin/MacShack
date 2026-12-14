# SPDX-License-Identifier: GPL-3.0-or-later
"""The Python half of launch_check.mjs's fake host: runs one store tool call on the kit's own Python stand-ins, as
MacShack's host does on its embedded Python, with host_start_game replaced by a recorder. Each game start's request is
appended to a file as one line of JSON and answered with exit status 0, so a launch ends at once.

    python3 -I launch_check.py <kit python folder> <starts file> <Mac packages folder>
        (the call as JSON on stdin: id, bin, args, env)

The Mac packages folder is build/heroic-kit/python-mac (python/fetch_tools.sh): pycryptodomex, which legendary imports
and which MacShack embeds in the app on iOS rather than in the kit. It goes last on the path, as the app's does.
"""
import json
import os
import sys

kit_python, starts, mac_packages = sys.argv[1], sys.argv[2], sys.argv[3]
call = json.load(sys.stdin)
sys.path.insert(0, kit_python)
sys.path.append(mac_packages)
import macshack_run  # noqa: E402


def record(request):
    with open(starts, "a") as f:
        f.write(json.dumps(request) + "\n")
    return 0


macshack_run.host_start_game = record   # what ShackPython.m installs on the device
# Output to this process's own stdout and stderr, which the fake host passes on to Heroic as the host's pumps do.
sys.exit(macshack_run.run(call["bin"], call["args"], call["env"], 1, 2, call["id"]))
