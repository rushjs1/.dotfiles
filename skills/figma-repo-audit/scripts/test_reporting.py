import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright

from reporting import write_reports


class ReportingTest(unittest.TestCase):
    def test_standalone_html(self):
        with (
            TemporaryDirectory() as tmp,
            sync_playwright() as pw,
            pw.chromium.launch() as browser,
        ):
            folder = Path(tmp)
            case = folder / "home"
            case.mkdir()
            page = browser.new_page(viewport={"width": 128, "height": 96})
            page.screencast.start(path=case / "browser.webm", size=page.viewport_size)
            page.set_content("<body>Home</body>")
            page.screenshot(path=case / "actual.png")
            page.screenshot(
                path=case / "detail-1.png",
                clip={"x": 0, "y": 0, "width": 32, "height": 32},
            )
            page.screencast.stop()

            state = {
                "name": "Home",
                "directory": case.name,
                "state": "compared",
                "visual": True,
                "result": {"status": "match"},
                "exact": {"pixels": 1},
                "zoom": [{"file": "detail-1.png", "pixels": 1, "box": [0, 0, 1, 1]}],
            }
            write_reports(
                folder,
                {
                    "verdict": "PASS",
                    "reason": "Within allowance",
                    "requestedRepo": ".",
                    "requestedRef": None,
                    "timing": {"totalMs": 1},
                    "errors": [],
                    "cases": [state],
                },
            )

            url = "https://preview.test/report.html"
            page.route("**/*", lambda route: route.fulfill(status=404))
            page.route(url, lambda route: route.fulfill(path=folder / "report.html"))
            page.set_viewport_size({"width": 1024, "height": 768})
            page.goto(url)
            widths = []
            for image in page.get_by_role("img").all():
                image.scroll_into_view_if_needed()
                image.evaluate("img => img.decode()")
                widths.append(image.evaluate("img => img.naturalWidth"))
                image.click()
                self.assertTrue(image.evaluate("img => img.width === img.naturalWidth"))
                image.click()
            self.assertCountEqual(widths, [128, 32])

            page.get_by_text("Browser recording").click()
            video = page.locator("video")
            video.evaluate("video => video.play()")
            self.assertEqual(video.evaluate("video => video.videoWidth"), 128)

            for label, filename in (
                ("Machine-readable evidence", "report.json"),
                ("Markdown report", "report.md"),
            ):
                with page.expect_download() as download:
                    page.get_by_role("link", name=label).click()
                self.assertEqual(download.value.suggested_filename, filename)
                self.assertEqual(
                    download.value.path().read_bytes(), (folder / filename).read_bytes()
                )


if __name__ == "__main__":
    unittest.main()
