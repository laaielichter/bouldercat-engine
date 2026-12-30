"""Opens the web version of a game in a browser without a window, and tells what happens there."""

from __future__ import annotations

import base64
import http.server
import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from functools import partial
from pathlib import Path
from typing import Any

from .result import Result, TemporaryFolder

SECONDS = 2  # How long the game plays before the picture is made.
OPENS_IN, PLAYS_IN = 75, 90  # Seconds that the page and the game get at most.
MOST = 1 << 26  # Bytes of a report.
_NAMES = ("chromium", "chromium-browser", "google-chrome", "google-chrome-stable", "microsoft-edge", "microsoft-edge-stable", "brave-browser", "firefox")
_PLACES = {
    "win32": [f"{{{folder}}}/{name}" for name in ("Google/Chrome/Application/chrome.exe", "Microsoft/Edge/Application/msedge.exe", "BraveSoftware/Brave-Browser/Application/brave.exe", "Mozilla Firefox/firefox.exe")
              for folder in ("PROGRAMFILES", "PROGRAMFILES(X86)", "LOCALAPPDATA")],
    "darwin": [f"/Applications/{name}" for name in ("Google Chrome.app/Contents/MacOS/Google Chrome", "Chromium.app/Contents/MacOS/Chromium", "Microsoft Edge.app/Contents/MacOS/Microsoft Edge", "Firefox.app/Contents/MacOS/firefox")],
}
# Playwright keeps browsers of its own, and many agents have it.
_PLAYWRIGHT = {"win32": "~/AppData/Local/ms-playwright", "darwin": "~/Library/Caches/ms-playwright"}.get(sys.platform, "~/.cache/ms-playwright")
_IN_PLAYWRIGHT = ("chromium-*/chrome-linux*/chrome", "chromium-*/chrome-win*/chrome.exe", "chromium-*/chrome-mac*/*.app/Contents/MacOS/*", "firefox-*/firefox/firefox*", "firefox-*/firefox/*.app/Contents/MacOS/firefox")

# Goes into the page while it is served here, not into the files. It listens to the console, and sends a picture once the
# game plays. The page of Godot has an element "status" until then, with a notice in it when the game can't start.
_LISTENER = """<script>
(() => {
	const lines = [], say = (kind, text) => { if (lines.length < 3000) lines.push([kind, String(text).slice(0, 4000)]); };
	for (const kind of ["log", "warn", "error"]) {
		const own = console[kind];
		console[kind] = (...given) => { say("console", given.join(" ")); own.apply(console, given); };
	}
	addEventListener("error", (e) => say("page", e.message || "can't load " + (e.target.src || e.target.href)), true);
	addEventListener("unhandledrejection", (e) => say("page", e.reason));
	const context = HTMLCanvasElement.prototype.getContext;
	HTMLCanvasElement.prototype.getContext = function (kind, options) {
		return context.call(this, kind, kind.startsWith("webgl") ? { ...options, preserveDrawingBuffer: true } : options);
	};
	const send = (more) => fetch("REPORT", { method: "POST", body: JSON.stringify({ lines, ...more }) }).catch(() => {});
	const picture = () => {
		const canvas = document.getElementById("canvas"), copy = document.createElement("canvas");
		[copy.width, copy.height] = [canvas.width, canvas.height];
		const flat = context.call(copy, "2d");
		flat.fillRect(0, 0, copy.width, copy.height);
		flat.drawImage(canvas, 0, 0);
		const colors = new Uint32Array(flat.getImageData(0, 0, copy.width, copy.height).data.buffer);
		return { picture: copy.toDataURL("image/png"), one_color: colors.every((c) => c === colors[0]), width: copy.width, height: copy.height };
	};
	let begun = false, playing = 0, frames = 0;
	const look = () => {
		const status = document.getElementById("status"), notice = document.getElementById("status-notice");
		begun = begun || status !== null || document.readyState === "complete";
		if (notice && getComputedStyle(notice).display !== "none" && notice.textContent.trim())
			return send({ done: true, stopped: notice.innerText.trim() });
		if (begun && !status) {
			playing = playing || performance.now();
			frames += 1;
			if (frames > 3 && performance.now() - playing > SECONDS * 1000) {
				try { return send({ done: true, ...picture() }); } catch (e) { say("page", e); return send({ done: true }); }
			}
		}
		requestAnimationFrame(look);
	};
	requestAnimationFrame(look);
	send({});
})();
</script>"""

# Godot's page lists what the browser lacks. When that is only this, it says nothing about the game.
_NO_DRAWING = re.compile(r"are missing:\s*WebGL2 [^\n]*$")

# How much room a window leaves for the page differs from browser to browser, so the game gets a frame.
_FRAME = b'<!doctype html><title>Bouldercat</title><body style="margin:0"><iframe src="index.html" width="1280" height="720" style="border:0"></iframe>'


# Firefox: draw with WebGL also without a graphics card, and open nothing else.
_FIREFOX = {"webgl.force-enabled": True, "browser.shell.checkDefaultBrowser": False, "browser.region.update.enabled": False, "app.normandy.enabled": False, "datareporting.policy.dataSubmissionEnabled": False,
            "network.captive-portal-service.enabled": False, "network.connectivity-service.enabled": False}


def find() -> list[str]:
    """The browsers that are installed."""
    given = os.environ.get("BOULDERCAT_BROWSER")
    if given is not None:
        return [found] if (found := shutil.which(given)) else []
    result = [found for name in _NAMES if (found := shutil.which(name))]
    for place in _PLACES.get(sys.platform, []):
        try:
            if os.path.isfile(place.format_map(os.environ)):
                result.append(place.format_map(os.environ))
        except KeyError:
            pass  # This Windows has no such folder.
    own = Path(os.environ.get("PLAYWRIGHT_BROWSERS_PATH") or _PLAYWRIGHT).expanduser()
    return result + [str(p) for pattern in _IN_PLAYWRIGHT for p in sorted(own.glob(pattern), reverse=True) if os.access(p, os.X_OK)]


def _is_firefox(browser: str) -> bool:
    return "firefox" in Path(browser).name.lower()


def _command(browser: str, profile: str, page: str) -> list[str]:
    if _is_firefox(browser):
        # On Linux it has no WebGL without a window, so it gets a screen that nobody sees.
        unseen = ["xvfb-run", "-a", "-s", "-screen 0 1280x900x24"] if sys.platform == "linux" and shutil.which("xvfb-run") else []
        return [*unseen, browser, *([] if unseen else ["--headless"]), "--no-remote", "--profile", profile, page]
    as_root = hasattr(os, "geteuid") and os.geteuid() == 0  # Then Chromium refuses to start in any other way.
    return [browser, "--headless=new", f"--user-data-dir={profile}", "--no-first-run", "--no-default-browser-check", "--disable-background-networking", "--disable-component-update", "--disable-sync", "--disable-extensions",
            "--mute-audio", "--window-size=1280,900", "--enable-unsafe-swiftshader", *(["--no-sandbox"] if as_root else []), page]


class _Page(http.server.SimpleHTTPRequestHandler):
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, ".wasm": "application/wasm", ".js": "text/javascript", ".html": "text/html"}

    def __init__(self, *given: Any, reports: "_Reports", **more: Any):
        self.reports = reports
        super().__init__(*given, **more)

    def do_GET(self) -> None:
        if self.path == "/":
            data = _FRAME
        elif self.path == "/index.html":
            data = (Path(self.directory) / "index.html").read_bytes().replace(b"<head>", b"<head>" + self.reports.listener, 1)
        else:
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self) -> None:
        size = int(self.headers.get("Content-Length") or 0)
        if self.path != self.reports.path or size > MOST:
            return self.send_error(404)
        self.reports.add(self.rfile.read(size))
        self.send_response(204)
        self.end_headers()

    def log_message(self, *_: Any) -> None:
        pass


class _Reports:
    def __init__(self) -> None:
        self.path = f"/{secrets.token_urlsafe(16)}"  # No other page can guess it.
        self.listener = _LISTENER.replace("REPORT", self.path).replace("SECONDS", str(SECONDS)).encode()
        self.last: dict[str, Any] = {}
        self.done = threading.Event()

    def again(self) -> None:
        """For the next browser."""
        self.last = {}
        self.done.clear()

    def add(self, data: bytes) -> None:
        try:
            report = json.loads(data)
        except ValueError:
            return
        if isinstance(report, dict) and not self.done.is_set():
            self.last = report
            if report.get("done"):
                self.done.set()


def _stop(process: subprocess.Popen[bytes]) -> None:
    """With everything that it started."""
    if os.name == "nt":
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], capture_output=True)
    else:
        try:
            os.killpg(process.pid, signal.SIGTERM)  # First kindly: a screen of xvfb leaves a file behind otherwise.
            for _ in range(15):
                process.poll()
                os.killpg(process.pid, 0)  # Fails when all of them are gone.
                time.sleep(0.1)
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):  # A Mac says the second about processes that have ended.
            pass
    process.wait()


def _open(browser: str, page: str, reports: _Reports) -> str:
    """Waits for the report. Returns what the browser itself said."""
    try:
        with TemporaryFolder() as profile, tempfile.TemporaryFile() as said:
            if _is_firefox(browser):
                Path(profile, "user.js").write_text("".join(f'user_pref("{name}", {json.dumps(value)});\n' for name, value in _FIREFOX.items()), encoding="utf-8")
            process = subprocess.Popen(_command(browser, profile, page), stdin=subprocess.DEVNULL, stdout=said, stderr=said, start_new_session=os.name != "nt")
            try:
                began = time.monotonic()
                while not reports.done.wait(0.1) and process.poll() is None and time.monotonic() - began < (PLAYS_IN if reports.last else OPENS_IN):
                    pass
            finally:
                _stop(process)
            said.seek(0)
            return said.read().decode("utf-8", "replace").strip()[-300:] or "it said nothing"
    except OSError as e:
        return str(e)


def look(result: Result, folder: Path, picture: Path, log: Any) -> bool:
    """Whether the page could be tried. The errors of the game go to the log."""
    reports, failed = _Reports(), []
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), partial(_Page, directory=str(folder), reports=reports))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        for browser in find()[:3]:
            said = _open(browser, f"http://127.0.0.1:{server.server_address[1]}/", reports)
            if reports.last and not _NO_DRAWING.search(reports.last.get("stopped", "")):
                break
            failed.append(f"{browser} ({'it has no WebGL 2, so it can draw no game here' if reports.last else said})")
            reports.again()
    finally:
        server.shutdown()
        server.server_close()
    report = reports.last
    if not report:
        if failed:
            result.problem("browser_failed", f"The game was made, but no browser opened it to try it: {'; '.join(failed)}.", hint="Set BOULDERCAT_BROWSER to the path of a browser that works, or to nothing to go without.", severity="warning")
        return False
    for kind, text in report.get("lines", []):
        if kind == "page":
            result.problem("export_doesnt_run", f"The page has an error: {text}")
        else:
            for line in text.splitlines():
                log.feed(line)
    log.close()
    if report.get("stopped"):
        result.problem("export_doesnt_run", f"The game didn't start in the browser: {report['stopped']}")
    elif not report.get("picture"):
        result.problem("export_doesnt_run", f"The page showed no picture of the game within {PLAYS_IN} seconds.")
    else:
        picture.parent.mkdir(parents=True, exist_ok=True)
        picture.write_bytes(base64.b64decode(report["picture"].partition(",")[2]))
        result.data["picture"] = str(picture)
        if report.get("one_color"):
            result.problem("plain_picture", f"After {SECONDS} seconds the page in the browser has one plain color.", hint="Look at the picture. On the web the game draws with gl_compatibility: set rendering/renderer/rendering_method to that in project.godot, and `shot` shows it here too.", severity="warning")
    return True
