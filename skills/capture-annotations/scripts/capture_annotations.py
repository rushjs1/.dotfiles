"""Capture real Playwright viewports and render review notes in a separate page."""

import json
import shlex
from base64 import b64encode
from dataclasses import dataclass
from pathlib import Path
from shutil import which
from tempfile import TemporaryDirectory, mkdtemp
from urllib.parse import quote

from playwright.sync_api import Browser, Locator, Page


def png_url(png):
    return "data:image/png;base64," + b64encode(png).decode("ascii")


def script_json(value):
    # A label from a PR may contain an HTML closing script tag.
    return json.dumps(value).replace("<", r"\u003c")


@dataclass
class Note:
    kind: str
    target: str | Locator
    text: str
    source: str = ""


def measure(page, note):
    if note.kind not in {"Added", "Changed", "Removed", "Finding", "Context"}:
        raise ValueError(f"Unknown annotation kind: {note.kind}")

    target = page.locator(note.target) if isinstance(note.target, str) else note.target
    if target.page != page or not target.is_visible():
        raise ValueError(f"Expected one visible target on this page: {target}")

    box = target.bounding_box()
    viewport = page.viewport_size
    if not box or not (
        box["x"] < viewport["width"]
        and box["x"] + box["width"] > 0
        and box["y"] < viewport["height"]
        and box["y"] + box["height"] > 0
    ):
        raise ValueError(f"Target outside the viewport: {target}. Scroll before capturing.")
    return box


class Review:
    def __init__(self, title, directory=None):
        if directory is None:
            root = Path.home() / ".local/share/capture-annotations"
            root.mkdir(parents=True, exist_ok=True)
            self.directory = Path(mkdtemp(prefix="review-", dir=root))
        else:
            self.directory = Path(directory).expanduser().resolve()
            self.directory.mkdir(mode=0o700, parents=True, exist_ok=False)
        (self.directory / "originals").mkdir()
        self.title = title
        self.frames = []

    def capture(self, page: Page, state: str, revision: str, *notes: Note):
        """Record the current viewport, including any scroll or interaction state."""
        if not page.viewport_size:
            raise ValueError("Set a Playwright viewport before capturing.")
        page.evaluate("document.fonts.ready")
        boxes = [measure(page, note) for note in notes]
        png = page.screenshot(scale="css", animations="disabled")
        if boxes != [measure(page, note) for note in notes]:
            raise ValueError(f"Targets moved during capture of {state}. Wait for a stable layout.")

        name = f"{len(self.frames) + 1:02}.png"
        (self.directory / "originals" / name).write_bytes(png)
        self.frames.append(
            {
                "file": name,
                "state": state,
                "revision": revision,
                **page.viewport_size,
                "notes": [
                    {"kind": note.kind, "text": note.text, "source": note.source, **box}
                    for note, box in zip(notes, boxes)
                ],
            }
        )

    def save(self, browser: Browser):
        """Use the same layout for offline browsing and standalone PNGs."""
        if not self.frames:
            raise ValueError("No screenshots captured.")
        template = Path(__file__).resolve().parents[1] / "assets" / "gallery.html"
        prefix, suffix = template.read_text(encoding="utf-8").split("REVIEW_DATA")
        editor = None
        if which("code"):
            editor = "vscode"
        elif which("cursor"):
            editor = "cursor"
        gallery = self.directory / "index.html"
        options = {"title": self.title, "editor": editor, "folder": self.directory.name}
        # Publish only a complete gallery, even if a later screenshot fails.
        with (
            TemporaryDirectory(dir=self.directory) as tmp,
            browser.new_page(device_scale_factor=1) as renderer,
        ):
            pending = Path(tmp) / gallery.name
            with pending.open("w", encoding="utf-8") as output:
                # The renderer only needs metadata and the current original.
                data = script_json([{"title": self.title, "exporting": True}, self.frames])
                renderer.set_content(prefix + data + suffix)
                output.write(prefix + "[" + script_json(options) + ",[")
                for index, frame in enumerate(self.frames):
                    path = self.directory / frame["file"]
                    original = png_url((self.directory / "originals" / frame["file"]).read_bytes())
                    size = renderer.evaluate("([i, src]) => show(i, src)", [index, original])
                    # Export CSS hides navigation and sizes the article independently
                    # of the viewport, so the whole viewport can capture it exactly.
                    if renderer.viewport_size != size:
                        renderer.set_viewport_size(size)
                    annotated = png_url(renderer.screenshot(path=path))
                    # Remote previews may serve only index.html. Embed one pair at a time.
                    if index:
                        output.write(",")
                    output.write(
                        script_json({**frame, "original": original, "annotated": annotated})
                    )
                    print(f"{frame['state']} · {frame['revision']}  {path}")
                output.write("]]" + suffix)
            pending.replace(gallery)
        print(f"Portable gallery  {gallery}")
        if editor:
            command = "code" if editor == "vscode" else "cursor"
            print(f"Capture machine only · terminal  {command} {shlex.quote(str(self.directory))}")
            print(f"Capture machine only · link  {editor}://file{quote(str(self.directory))}/")
        return gallery
