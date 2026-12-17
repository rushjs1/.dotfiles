"""Exercise capture, export and offline navigation without a running app."""

from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from shlex import quote
from struct import unpack
from tempfile import TemporaryDirectory
from unittest import TestCase, main
from unittest.mock import patch

from capture_annotations import Note, Review
from playwright.sync_api import sync_playwright


class ReviewTest(TestCase):
    def test_export_sizes_and_interrupted_save(self):
        with TemporaryDirectory() as tmp, sync_playwright() as pw:
            browser = pw.chromium.launch()
            page = browser.new_page()
            page.set_content("<button>Checkout</button>")
            review = Review("Cart", directory=Path(tmp) / "review")
            for width, height in [(1440, 900), (390, 844), (390, 844)]:
                page.set_viewport_size({"width": width, "height": height})
                review.capture(page, "Cart", "Head", Note("Added", "button", "Checkout"))
            page.set_viewport_size({"width": 390, "height": 320})
            review.capture(
                page, "Header " * 8, "Base", Note("Added", "button", "Details " * 150, "file:42")
            )

            gallery = review.save(browser)

            # Read the PNG header directly so this test needs no image library.
            def dimensions(name):
                return unpack(">II", (gallery.parent / name).read_bytes()[16:24])

            self.assertEqual(dimensions("01.png"), (1840, 948))
            self.assertEqual(dimensions("02.png"), (790, 892))
            self.assertEqual(dimensions("03.png"), (790, 892))
            width, height = dimensions("04.png")
            self.assertEqual(width, 790)
            self.assertGreater(height, 368)
            page.goto(gallery.as_uri() + "#4")
            page.locator("#zoom").click()
            page.locator("img").evaluate("img => img.decode()")
            self.assertEqual(
                height,
                page.locator("article").evaluate(
                    "el => Math.ceil(el.getBoundingClientRect().height)"
                ),
            )

            previous = gallery.read_bytes()
            files = set(gallery.parent.iterdir())
            (gallery.parent / "originals/02.png").unlink()
            with self.assertRaises(FileNotFoundError):
                review.save(browser)
            self.assertEqual(gallery.read_bytes(), previous)
            self.assertEqual(set(gallery.parent.iterdir()), files)
            self.assertEqual(len(browser.contexts), 1)
            browser.close()

    def test_review(self):
        with TemporaryDirectory() as tmp, sync_playwright() as pw:
            browser = pw.chromium.launch()
            page = browser.new_page(viewport={"width": 1440, "height": 800}, device_scale_factor=2)
            page.set_content('<button style="margin: 900px 0 0 700px">Buy</button>')
            button = page.get_by_role("button")
            folder = Path(tmp) / "UI review"
            review = Review("Shop", directory=folder)
            with self.assertRaisesRegex(ValueError, "outside the viewport"):
                review.capture(page, "Shop", "Base", Note("Context", button, "Price"))

            button.scroll_into_view_if_needed()
            target = button.bounding_box()
            before = page.screenshot(scale="css")
            review.capture(page, "Shop", "Base", Note("Removed", button, "Buy"))
            page.set_content("<button>Reserve</button>")
            caption = "</script><b>Reserve</b>"
            review.capture(page, "Shop", "Head", Note("Added", "button", caption))
            output = StringIO()
            with (
                patch("capture_annotations.which", return_value="/usr/bin/code"),
                redirect_stdout(output),
            ):
                gallery = review.save(browser)
            self.assertIn("code " + quote(str(folder)), output.getvalue())
            self.assertEqual((folder / "originals/01.png").read_bytes(), before)
            with self.assertRaises(FileExistsError):
                Review("Retry", directory=folder)

            viewer = browser.new_page(viewport={"width": 1024, "height": 768}, offline=True)
            viewer.goto(gallery.as_uri())
            image = viewer.locator("img")
            image.evaluate("img => img.decode()")
            preview = image.bounding_box()
            pin = viewer.locator(".pin").bounding_box()
            for axis, dimension in (("x", "width"), ("y", "height")):
                scale = preview[dimension] / page.viewport_size[dimension]
                self.assertAlmostEqual(pin[axis] - preview[axis], target[axis] * scale, delta=0.1)
                self.assertAlmostEqual(pin[dimension], target[dimension] * scale, delta=0.1)
            self.assertEqual(viewer.locator("#png").get_attribute("download"), "01.png")
            viewer.keyboard.press("ArrowRight")
            self.assertEqual(viewer.locator(".note p").inner_text(), caption)
            self.assertEqual(
                viewer.locator("#editor").get_attribute("href"),
                folder.as_uri().replace("file://", "vscode://file") + "/",
            )
            viewer.locator("#toggle").click()
            self.assertFalse(viewer.locator(".pin").is_visible())
            viewer.reload()
            self.assertEqual(viewer.locator("#png").get_attribute("download"), "02.png")
            viewer.keyboard.press("ArrowLeft")
            viewer.locator("#zoom").click()
            self.assertEqual(image.bounding_box()["width"], 1440)
            viewer.locator("#zoom").click()
            self.assertLess(image.bounding_box()["width"], 1440)

            copy = Path(tmp) / "downloaded.html"
            copy.write_bytes(gallery.read_bytes())
            viewer.goto(copy.as_uri())
            image.evaluate("img => img.decode()")
            self.assertEqual(viewer.locator("#editor").count(), 0)
            self.check_remote_preview(browser, gallery)
            browser.close()

    def check_remote_preview(self, browser, gallery):
        # Simulate an agent preview that grants access to exactly one file.
        folder = gallery.parent
        remote = browser.new_page()
        url = "https://preview.test/assets/only/index.html?revision=1"
        requests = []

        def preview_request(route):
            requests.append(route.request.url)
            if route.request.url == url:
                route.fulfill(path=gallery, content_type="text/html")
            else:
                route.fulfill(status=404)

        remote.route("**/*", preview_request)
        remote.goto(url)
        self.assertEqual(remote.locator("#editor").count(), 0)
        for name in ("01.png", "02.png"):
            remote.locator("img").evaluate("img => img.decode()")
            self.assertEqual(remote.locator("img").evaluate("img => img.naturalWidth"), 1440)
            for selector, source in (("#original", folder / "originals"), ("#png", folder)):
                with remote.expect_download() as download:
                    remote.locator(selector).click()
                self.assertEqual(download.value.path().read_bytes(), (source / name).read_bytes())
            remote.keyboard.press("ArrowRight")
        self.assertEqual(requests, [url])


if __name__ == "__main__":
    main()
