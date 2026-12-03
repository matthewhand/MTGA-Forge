"""Exercise the real Windows launcher probe with a loopback update server."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from threading import Lock, Thread


def probe(exe, root, name, offline, disabled, manifest_url):
    localappdata = root / name
    settings = localappdata / "MTGA-Forge"
    settings.mkdir(parents=True)
    (settings / "ui.ini").write_text("offline=" + ("1" if offline else "0") + "\n", encoding="ascii")
    env = dict(os.environ, LOCALAPPDATA=str(localappdata), APPDATA=str(localappdata),
               MTGA_FORGE_UPDATE_URL=manifest_url)
    env.pop("MTGAFORGE_DISABLE_UPDATES", None)
    if disabled:
        env["MTGAFORGE_DISABLE_UPDATES"] = "1"
    log = root / (name + ".txt")
    subprocess.run([str(exe), "--probe", str(log), str(root / ("copy-" + name))],
                          env=env, timeout=30, check=True)
    body = log.read_text(encoding="utf-8-sig")
    if "Update check skipped:" not in body and "Update check:" not in body:
        raise RuntimeError(f"{name}: the real package update path was not exercised")
    return body


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("launcher", type=Path)
    args = parser.parse_args()
    real = args.launcher.resolve(strict=True)
    seen = []
    seen_lock = Lock()

    def received_requests():
        with seen_lock:
            return list(seen)

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            with seen_lock:
                seen.append(self.path)
            if self.path == "/update.json":
                body = b"{}"
            elif self.path == "/update.json.sig":
                body = b"AA=="
            else:
                self.send_error(500)
                return
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    with tempfile.TemporaryDirectory(prefix="mtga-launcher-update-") as temp:
        root = Path(temp).resolve()
        if root.parent != Path(tempfile.gettempdir()).resolve():
            raise RuntimeError("unexpected fixture location")
        exe = root / real.name
        shutil.copy2(real, exe)
        config = real.with_suffix(".exe.config")
        if config.is_file():
            shutil.copy2(config, root / config.name)
        (root / "dist.json").write_text(json.dumps({"builtAt": "2026-01-01T00:00:00Z", "commit": "fixture"}),
                                        encoding="utf-8")
        tools = root / "tools"
        tools.mkdir()
        for script in ("launcher.ps1", "forge-patch.ps1"):
            (tools / script).write_text("exit 0\n", encoding="ascii")
        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            pump = Thread(target=server.serve_forever, daemon=True)
            pump.start()
            url = f"http://127.0.0.1:{server.server_port}/update.json"
            try:
                for name, offline, disabled, reason in (
                    ("offline", True, False, "Offline mode."),
                    ("private", False, True, "upstream updates disabled."),
                ):
                    log = probe(exe, root, name, offline, disabled, url)
                    requests = received_requests()
                    assert not requests, f"{name}: unexpected update requests {requests}"
                    assert "Update check skipped: " + reason in log, name
                log = probe(exe, root, "online", False, False, url)
                requests = received_requests()
                assert requests == ["/update.json", "/update.json.sig"], requests
                assert "signature is not valid" in log, log
            finally:
                server.shutdown()
                pump.join()
    print("PASS: real launcher offline and private paths made 0 update requests; online checked and rejected the unsigned fixture")


if __name__ == "__main__":
    main()
