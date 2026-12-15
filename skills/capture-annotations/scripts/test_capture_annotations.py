"""Exercise capture, export and offline navigation without a running app."""

from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, main

from capture_annotations import Note, Review
from playwright.sync_api import sync_playwright


class ReviewTest(TestCase):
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
            gallery = review.save(browser)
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
            self.assertEqual(viewer.locator("#png").get_attribute("href"), "01.png")
            viewer.keyboard.press("ArrowRight")
            self.assertEqual(viewer.locator(".note p").inner_text(), caption)
            self.assertTrue(
                viewer.locator("#editor").get_attribute("href").endswith("UI%20review/02.png")
            )
            viewer.locator("#toggle").click()
            self.assertFalse(viewer.locator(".pin").is_visible())
            viewer.reload()
            self.assertEqual(viewer.locator("#png").get_attribute("href"), "02.png")
            viewer.keyboard.press("ArrowLeft")
            viewer.locator("#png").click()
            self.assertGreater(viewer.locator("img").evaluate("img => img.naturalWidth"), 1440)
            browser.close()


if __name__ == "__main__":
    main()
