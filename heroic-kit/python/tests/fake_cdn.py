# SPDX-License-Identifier: GPL-3.0-or-later
"""A fake GOG content system and CDN on localhost, and a tool that drives gogdl's real v2 download pipeline (its
ExecutingManager with its Download and Writer workers) against it, so the stand-ins are tested the way a game download
uses them. No GOG account or network is involved."""
import hashlib
import http.server
import json
import os
import random
import sys
import threading
import zlib

TOKEN = "~token=fake"


class _Handler(http.server.BaseHTTPRequestHandler):
    root = None
    requests = None

    def log_message(self, *a):
        pass

    def do_GET(self):
        path = self.path.split("?")[0]
        if path.startswith("/products/") and path.endswith("/secure_link"):
            # Shaped like GOG's generation 2 answer: gogdl appends each chunk's path to parameters["path"].
            pid = path.split("/")[2]
            base = f"http://127.0.0.1:{self.server.server_address[1]}"
            urls = [{"endpoint_name": name, "url_format": "{base_url}/token=nva={expires_at}~dirs={dirs}" + TOKEN + "{path}",
                     "parameters": {"base_url": base, "path": f"/store/{pid}", "expires_at": 9999999999, "dirs": 4},
                     "priority": i, "max_fails": 100, "supports_generation": [2], "fallback_only": False}
                    for i, name in enumerate(("first", "second"))]
            return self._send(200, json.dumps({"product_id": int(pid), "type": "depot", "urls": urls}).encode())
        if TOKEN in path:
            f = os.path.join(self.root, path.split(TOKEN, 1)[1].lstrip("/"))
            if os.path.isfile(f):
                with open(f, "rb") as h:
                    return self._send(200, h.read())
        self._send(404, b"not found")

    def _send(self, status, body):
        self.requests.append((self.path, status))
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def serve(root):
    """Starts the server; returns (base URL, list of (path, status) it answered, the server to shut down)."""
    handler = type("Handler", (_Handler,), {"root": root, "requests": []})
    httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{httpd.server_address[1]}", handler.requests, httpd


def _galaxy_path(h):
    return f"{h[0:2]}/{h[2:4]}/{h}"


def make_depot(root, pid, files=3, chunks=6, chunk_size=256 * 1024):
    """Writes zlib-compressed chunks under their compressed md5, as GOG stores them; returns v2 manifest items. One
    chunk appears in two files, so gogdl's chunk cache is used too."""
    rnd = random.Random(1)
    items, shared = [], None
    for fi in range(files):
        chunk_list = []
        for ci in range(chunks):
            if fi == files - 1 and ci == 0 and shared:
                chunk_list.append(shared)
                continue
            raw = rnd.randbytes(chunk_size // 2) + bytes(chunk_size // 2 - ci)
            comp = zlib.compress(raw)
            c = {"md5": hashlib.md5(raw).hexdigest(), "compressedMd5": hashlib.md5(comp).hexdigest(),
                 "size": len(raw), "compressedSize": len(comp)}
            dest = os.path.join(root, "store", pid, _galaxy_path(c["compressedMd5"]))
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            with open(dest, "wb") as h:
                h.write(comp)
            shared = shared or c
            chunk_list.append(c)
        m = hashlib.md5()
        for c in chunk_list:
            with open(os.path.join(root, "store", pid, _galaxy_path(c["compressedMd5"])), "rb") as h:
                m.update(zlib.decompress(h.read()))
        items.append({"type": "DepotFile", "path": f"Data\\file{fi}.bin", "chunks": chunk_list, "md5": m.hexdigest()})
    return items


def v2_download():
    """The tool: argv = base_url pid threads items.json out_dir. Secure links come from the fake content system
    through gogdl's own get_secure_link, then gogdl's ExecutingManager runs as `gogdl download` runs it."""
    import requests
    from gogdl import constants
    from gogdl.dl import dl_utils
    from gogdl.dl.managers.task_executor import ExecutingManager
    from gogdl.dl.objects import generic, v2

    base, pid, threads, items_file, out = sys.argv[1:6]
    with open(items_file) as h:
        items = json.load(h)

    class Api:
        session = requests.Session()
    real_cs = constants.GOG_CONTENT_SYSTEM
    constants.GOG_CONTENT_SYSTEM = base
    try:
        links = {pid: dl_utils.get_secure_link(Api, "/", pid)}
    finally:
        constants.GOG_CONTENT_SYSTEM = real_cs
    diff = generic.BaseDiff()
    diff.new = [v2.DepotFile(i, pid) for i in items]
    executor = ExecutingManager(Api, int(threads), out, None, diff, links)
    if not executor.setup():
        raise SystemExit("not enough space")
    if executor.run():
        raise SystemExit(130)
