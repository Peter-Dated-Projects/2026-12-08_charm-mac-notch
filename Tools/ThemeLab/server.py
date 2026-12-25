"""The theme lab's local server, started by ./frieren.sh themes.

A theme being worked on is a draft (drafts/<slug>.json). Promoting moves it to themes/. Nothing here deletes
either: a discarded draft, or a promoted theme that gets replaced, moves to drafts/discarded/."""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
THEMES, DRAFTS, IMAGES, OUT = HERE / "themes", HERE / "drafts", HERE / "images", ROOT / "artifacts" / "theme-lab"
# What the app ships: the list, and copies of the listed theme files and their pictures.
SHIPPED = ROOT / "Island" / "Themes"
LIST = "shipped-themes.json"
PORT = 8765
HOSTS = {f"127.0.0.1:{PORT}", f"localhost:{PORT}"}
NAME = re.compile(r"[A-Za-z0-9_-][A-Za-z0-9._ -]*")
TYPES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".webp": "image/webp", ".heic": "image/heic",
         ".gif": "image/gif"}
files = threading.RLock()
rendering = threading.Lock()


class Refused(Exception):
    def __init__(self, status, message, **more):
        super().__init__(message)
        self.status, self.body = status, {"error": message, **more}


def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "theme"


def file_for(folder, name):
    if not isinstance(name, str) or not NAME.fullmatch(name):
        raise Refused(400, "Not a theme name.")
    return folder / f"{name}.json"


def pictures(data):
    return [name.decode(errors="replace") for name in re.findall(rb'"file"\s*:\s*"([^"/\\]+)"', data)]


def version(data):
    """Changes when the theme file does, or a picture it names is changed in place."""
    digest = hashlib.sha1(data)
    for name in pictures(data):
        picture = IMAGES / name
        if picture.is_file():
            digest.update(f"{picture.stat().st_mtime_ns}:{picture.stat().st_size}".encode())
    return digest.hexdigest()


def rendered(kind, name):
    marker = OUT / f"{kind}-{name}" / "version"
    return marker.read_text() if marker.is_file() else None


def entry(kind, path):
    data = path.read_bytes()
    item = {"slug": path.stem, "version": version(data), "rendered": rendered(kind, path.stem)}
    try:
        theme = json.loads(data)
        str(theme["name"])
        for look in (theme["dark"], theme["light"]):
            look["ink"], look["accent"], list(look["base"]), list(look["dusk"]), list(look["glows"])
        item["theme"] = theme
    except (ValueError, KeyError, TypeError) as error:
        item["error"] = f"{path.name} isn't a theme yet: {error!r}"
    return item


def listing():
    builtins = OUT / "builtins.json"
    with files:
        return {
            "drafts": [entry("draft", path) for path in sorted(DRAFTS.glob("*.json"))],
            "promoted": [entry("theme", path) for path in sorted(THEMES.glob("*.json"))],
            "builtin": json.loads(builtins.read_text()) if builtins.is_file() else [],
            "shipped": shipped(),
        }


def builtin_names():
    path = OUT / "builtins.json"
    return {slug(theme["name"]) for theme in json.loads(path.read_text())} if path.is_file() else set()


def shipped():
    return json.loads((SHIPPED / LIST).read_text())


def sync_shipped():
    """Makes Island/Themes hold the theme files and pictures the list names. Only copies are ever removed."""
    with files:
        wanted = {LIST}
        for name in shipped():
            source = file_for(THEMES, name)
            if not source.is_file():
                continue
            shutil.copyfile(source, SHIPPED / source.name)
            wanted.add(source.name)
            for picture in pictures(source.read_bytes()):
                if (IMAGES / picture).is_file():
                    shutil.copyfile(IMAGES / picture, SHIPPED / picture)
                    wanted.add(picture)
        for old in SHIPPED.iterdir():
            if old.name not in wanted and ((THEMES / old.name).is_file() or (IMAGES / old.name).is_file()):
                old.unlink()


def ship(name, on):
    with files:
        file_for(THEMES, name)
        if name == "midnight" and not on:
            raise Refused(400, "Midnight is what everything falls back to, so it always ships.")
        if on and name not in builtin_names() and not (THEMES / f"{name}.json").is_file():
            raise Refused(400, "Promote it first.")
        names = shipped()
        if on and name not in names:
            names.append(name)
        elif not on and name in names:
            names.remove(name)
        (SHIPPED / LIST).write_text(json.dumps(names, indent=2) + "\n")
        sync_shipped()


def save(name, theme, base):
    """`base` is the version the change was made to, or None for a new draft."""
    with files:
        path = file_for(DRAFTS, name)
        if (version(path.read_bytes()) if path.is_file() else None) != base:
            raise Refused(409, "The draft changed on disk, so your last change wasn't saved. It's reloaded: make it again.")
        DRAFTS.mkdir(exist_ok=True)
        pending = path.with_suffix(".tmp")
        pending.write_text(json.dumps(theme, indent=2) + "\n")
        pending.replace(path)
        return version(path.read_bytes())


def set_aside(path):
    folder = DRAFTS / "discarded"
    folder.mkdir(parents=True, exist_ok=True)
    path.replace(folder / f"{path.stem}-{time.strftime('%Y%m%d-%H%M%S')}-{time.time_ns() % 1000000}.json")


def discard(name):
    with files:
        path = file_for(DRAFTS, name)
        if not path.is_file():
            raise Refused(404, "No such draft.")
        set_aside(path)


def promote(name, seen, replace):
    """Only the version that was rendered and is on show can be promoted."""
    with files:
        draft, target = file_for(DRAFTS, name), file_for(THEMES, name)
        if not draft.is_file() or version(draft.read_bytes()) != seen or rendered("draft", name) != seen:
            raise Refused(409, "The draft has changed since that render. Wait for the new one, then promote.")
        if name in builtin_names():
            raise Refused(409, "A built-in theme has this name. Duplicate it under another.")
        if target.exists():
            if not replace:
                raise Refused(409, "A promoted theme has this name.", exists=True)
            set_aside(target)
        THEMES.mkdir(exist_ok=True)
        draft.replace(target)
        shutil.rmtree(OUT / f"theme-{name}", ignore_errors=True)
        (OUT / f"draft-{name}").rename(OUT / f"theme-{name}")
        sync_shipped()


def code_time():
    return max(path.stat().st_mtime for top in ("Island", "IslandTests") for path in (ROOT / top).rglob("*")
               if path.suffix in (".swift", ".metal"))


def keep(folder, limit=60):
    """Forgets all but the latest cached renders."""
    for old in sorted(folder.glob("*"), key=lambda path: path.stat().st_mtime)[:-limit]:
        shutil.rmtree(old, ignore_errors=True)


# How long the renderers outlast the last open page: longer than a reload takes.
IDLE = 10


class Renderers:
    """The app's views kept running, so a change only has to be drawn: one process for dark and one for light, to
    draw both at once. They run while a lab page is open, and are restarted when the Swift code changes."""

    def __init__(self):
        self.processes, self.folders, self.started = {}, {}, 0
        self.pages, self.timer, self.presence = 0, None, threading.Lock()

    def opened(self):
        with self.presence:
            self.pages += 1
            if self.timer:
                self.timer.cancel()
        # Started ahead of the first change, which would otherwise wait for them.
        threading.Thread(target=self.warm, daemon=True).start()

    def closed(self):
        with self.presence:
            self.pages -= 1
        self.rest()

    def rest(self):
        """Stops the renderers in a while, unless a page is open by then."""
        with self.presence:
            if self.timer:
                self.timer.cancel()
            if self.pages == 0:
                self.timer = threading.Timer(IDLE, self.stop_if_unused)
                self.timer.daemon = True
                self.timer.start()

    def stop_if_unused(self):
        with rendering:
            if self.pages == 0:
                self.stop()

    def warm(self):
        with rendering:
            try:
                self.ready()
            except Refused:
                pass  # The next render reports it.

    def code_changed(self):
        return code_time() > self.started

    def ready(self):
        if self.processes and all(p.poll() is None for p in self.processes.values()) and not self.code_changed():
            return
        self.stop()
        started = time.time()
        build = subprocess.run(["./frieren.sh", "theme-build"], cwd=ROOT, capture_output=True, text=True)
        if build.returncode:
            raise Refused(500, (build.stdout + build.stderr)[-3000:])
        self.started = started
        for look in ("dark", "light"):
            self.folders[look] = OUT / f"renderer-{look}-{time.time_ns()}"
            self.folders[look].mkdir(parents=True)
            self.processes[look] = subprocess.Popen(
                ["./frieren.sh", "theme-worker", look, str(self.folders[look]), str(os.getpid())],
                cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def stop(self):
        # Each leaves when its folder does.
        for old in OUT.glob("renderer-*"):
            shutil.rmtree(old, ignore_errors=True)
        for process in self.processes.values():
            try:
                process.wait(timeout=30)
            except subprocess.TimeoutExpired:
                process.kill()
        self.processes = {}

    def draw(self, theme, out):
        self.ready()
        number = time.time_ns()
        for folder in self.folders.values():
            pending = folder / "request.tmp"
            pending.write_text(json.dumps({"id": number, "out": str(out), "theme": theme}))
            pending.replace(folder / "request.json")
        problems, deadline = [], time.time() + 600
        for look, folder in self.folders.items():
            done = folder / f"done-{number}"
            while not done.is_file():
                if self.processes[look].poll() is not None or time.time() > deadline:
                    log = ROOT / "build" / "logs" / f"themes-{look}.log"
                    self.started = 0
                    raise Refused(500, f"The {look} renderer stopped.\n" + (log.read_text()[-3000:] if log.is_file() else ""))
                time.sleep(0.005)
            problems.append(done.read_text())
            done.unlink()
        if any(problems):
            raise Refused(500, "\n".join(filter(None, problems)))


renderer = Renderers()


def render(kind, name, fresh=False):
    if kind not in ("draft", "theme"):
        raise Refused(400, "Nothing to render.")
    source = file_for(DRAFTS if kind == "draft" else THEMES, name)
    with rendering:
        if not source.is_file():
            raise Refused(404, "No such theme.")
        data = source.read_bytes()
        seen = version(data)
        try:
            theme = json.loads(data)
        except ValueError as error:
            raise Refused(400, f"Not a theme yet: {error}")
        # The same theme drawn by the same code looks the same, so going back to it costs nothing.
        drawn = OUT / "cache" / f"{seen}-{int(code_time())}"
        if fresh or not drawn.is_dir():
            shutil.rmtree(drawn, ignore_errors=True)
            renderer.draw(theme, drawn)
            renderer.rest()  # A render asked for with no page open doesn't keep them running.
            keep(drawn.parent)
        shutil.copytree(drawn, OUT / f"{kind}-{name}", dirs_exist_ok=True)
        (OUT / f"{kind}-{name}" / "version").write_text(seen)


def add_image(name, data):
    suffix = Path(name).suffix.lower()
    if suffix not in TYPES:
        raise Refused(400, "Use a PNG, JPEG, WebP, HEIC or GIF.")
    IMAGES.mkdir(exist_ok=True)
    stem, number = slug(Path(name).stem), 1
    path = IMAGES / f"{stem}{suffix}"
    while path.exists() and path.read_bytes() != data:
        number += 1
        path = IMAGES / f"{stem}-{number}{suffix}"
    path.write_bytes(data)
    return path.name


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, body, kind="application/json"):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        # A web page that points its own name at 127.0.0.1 gets nothing.
        if self.headers.get("Host") not in HOSTS:
            return self.send(403, {})
        parts = unquote(urlsplit(self.path).path).strip("/").split("/")
        if parts == ["alive"]:
            return self.stay()
        if parts == [""]:
            return self.send(200, (HERE / "index.html").read_bytes(), "text/html; charset=utf-8")
        if parts == ["themes"]:
            return self.send(200, listing())
        root, length = {"renders": (OUT, 3), "images": (IMAGES, 2)}.get(parts[0], (None, 0))
        if root and len(parts) == length and all(NAME.fullmatch(part) for part in parts[1:]):
            path = root.joinpath(*parts[1:])
            if path.suffix.lower() in TYPES and path.is_file():
                return self.send(200, path.read_bytes(), TYPES[path.suffix.lower()])
        self.send(404, {})

    def stay(self):
        """Held open by each lab page, which is how the server knows one is there."""
        # Only the lab's own page may hold the renderers up.
        if self.headers.get("Sec-Fetch-Site") != "same-origin":
            return self.send(403, {})
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        renderer.opened()
        try:
            while True:
                self.wfile.write(b": here\n\n")
                self.wfile.flush()
                time.sleep(1)
        except OSError:
            pass
        finally:
            renderer.closed()

    def do_POST(self):
        # Only this page may make the lab write a file or start a build.
        if self.headers.get("Host") not in HOSTS or self.headers.get("Origin") != f"http://{self.headers.get('Host')}":
            return self.send(403, {})
        length = int(self.headers.get("Content-Length", 0))
        if not 0 < length <= 30_000_000:
            return self.send(413, {"error": "Too large (30 MB at most)."})
        body = self.rfile.read(length)
        url = urlsplit(self.path)
        try:
            if url.path == "/image":
                return self.send(200, {"file": add_image(parse_qs(url.query).get("name", [""])[0], body)})
            sent = json.loads(body)
            if url.path == "/save":
                return self.send(200, {"version": save(sent["slug"], sent["theme"], sent["base"])})
            if url.path == "/promote":
                promote(sent["slug"], sent["version"], sent.get("replace") is True)
            elif url.path == "/ship":
                ship(sent["slug"], sent["on"] is True)
            elif url.path == "/discard":
                discard(sent["slug"])
            elif url.path == "/render":
                render(sent["kind"], sent["slug"], sent.get("fresh") is True)
            else:
                return self.send(404, {})
            self.send(200, {})
        except Refused as refusal:
            self.send(refusal.status, refusal.body)
        except (ValueError, KeyError, TypeError):
            self.send(400, {"error": "Not a theme lab request."})


if __name__ == "__main__":
    url = f"http://127.0.0.1:{PORT}"
    try:
        lab = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    except OSError:
        lab = None
    print(f"Theme lab: {url}  " + ("(Ctrl-C to stop)" if lab else "(port already in use, so it's probably running)"), flush=True)
    waiting = [path.stem for path in sorted(DRAFTS.glob("*.json"))]
    if waiting:
        print(f"Not promoted yet: {', '.join(waiting)}", flush=True)
    # Only for a person at a terminal: an agent starting it in the background opens nothing.
    if sys.stdout.isatty():
        webbrowser.open(url)
    if lab:
        # Started ahead of the first change, which would otherwise wait for it.
        sync_shipped()
        try:
            lab.serve_forever()
        except KeyboardInterrupt:
            pass
