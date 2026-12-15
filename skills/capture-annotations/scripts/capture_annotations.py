"""Capture real Playwright viewports and render review notes in a separate page."""

import json
from dataclasses import dataclass
from pathlib import Path
from shutil import which
from tempfile import mkdtemp
from urllib.parse import quote

from playwright.sync_api import Browser, Locator, Page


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
        editor = "cursor" if not which("code") and which("cursor") else "vscode"
        data = json.dumps({"title": self.title, "frames": self.frames, "editor": editor})
        # A label from a PR may contain an HTML closing script tag.
        html = template.read_text(encoding="utf-8").replace(
            "REVIEW_DATA", data.replace("<", r"\u003c")
        )
        gallery = self.directory / "index.html"
        gallery.write_text(html, encoding="utf-8")

        renderer = browser.new_page(device_scale_factor=1)
        try:
            renderer.goto(gallery.as_uri() + "?export")
            article = renderer.locator("article")
            for index, frame in enumerate(self.frames):
                renderer.evaluate("index => show(index)", index)
                size = article.evaluate("el => ({width: el.offsetWidth, height: el.offsetHeight})")
                renderer.set_viewport_size(size)
                path = self.directory / frame["file"]
                article.screenshot(path=path)
                print(f"{frame['state']} · {frame['revision']}  {path}")
        finally:
            renderer.close()

        print(f"Gallery  {gallery}")
        print(f"VS Code  vscode://file{quote(str(self.directory))}")
        if editor == "cursor":
            print(f"Cursor   cursor://file{quote(str(self.directory))}")
        return gallery
