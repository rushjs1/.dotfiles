---
name: capture-annotations
description: During a code review of a web UI change, or when asked to show what a PR or branch looks like, capture annotated screenshots of the running app. Illustrate additions, changes, removals and visual findings in an offline gallery with editor-ready PNGs. Can be called directly or from another review skill.
---

# Capture annotations

Help a reviewer see what the PR changes and decide which issues matter. No Figma file is needed. When another review calls this skill, reuse its scope, revisions, running previews and findings. Return evidence to that review and preserve its reporting format.

## Find the affected states

- Trace the diff to reachable routes and interactions. Use the app's own setup and safe test data. Prefer existing previews or isolated local checkouts. Keep the user's working tree intact. Inspect unfamiliar startup scripts before running them and keep credentials out of untrusted builds.
- Confirm which revision each server runs. Use the PR's merge base and head where possible. Put matching before and after shots next to each other, with the same viewport, scroll, data, theme and actions. Check narrow layouts when the change affects responsive UI.
- Capture the meaningful states, including dialogs or errors behind interactions. Wait for relevant content, images and transitions to settle. Scroll to the subject, retaining enough surroundings to recognize the page. Skip unrelated screens.
- If only the PR runs, label the evidence head-only. Distinguish a visible problem from a proven regression. Report blocked routes, missing baselines or unreproduced findings explicitly. Never draw a missing control onto the new UI.

## Capture

Set `SKILL` to this skill's directory. Adapt this example in a temporary Python file outside the reviewed repo. The bundled helper takes live synchronous Playwright pages, so normal Playwright interactions and existing test setup work.

```python
from playwright.sync_api import sync_playwright
from capture_annotations import Note, Review

review = Review("Shop · PR 42")

with sync_playwright() as pw:
    browser = pw.chromium.launch()
    page = browser.new_page(viewport={"width": 390, "height": 844}, reduced_motion="reduce")
    response = page.goto("http://127.0.0.1:5173/")
    if not response or not response.ok:
        raise RuntimeError("Product page failed to load")
    page.get_by_role("button", name="Bag (0)", exact=True).click()
    button = page.get_by_role("button", name="Continue shopping", exact=True)
    button.wait_for(state="visible")
    review.capture(
        page, "Empty bag", "Head · abc1234",
        Note("Changed", button, "The shared button style also turns this action orange.", "app/store.css:62"),
    )
    # Capture more pages or states here, in reading order.
    review.save(browser)
    browser.close()
```

```sh
PYTHONPATH="$SKILL/scripts" uv run --python 3.12 --with playwright==1.65.3 python -B /path/to/review.py
```

If Chromium is missing, install the matching browser once with `uv run --python 3.12 --with playwright==1.65.3 playwright install --only-shell chromium`.

## Choose the callouts

Use one `Note(kind, target, text, source)` per point. The target is a unique selector or Playwright locator in the current viewport. The optional source is a verified repo-relative file and line. Keep captions short and specific.

- **Added** and **Changed** point to visible changes on the PR. **Removed** points to the old element on the base screenshot. **Context** identifies a useful comparison, such as the price before clipping.
- **Finding** marks a reproduced problem. Explain the trigger, actual behavior and consequence for the user. For clipped or missing content, mark its visible container. Tie the finding to a changed line and check the baseline before attributing it to the PR.
- Inspect the actual PNGs before reporting. Check that the screen is correct, that pins leave the evidence readable and that the originals contain no sensitive data. Split crowded annotations across captures. If a target moved or is offscreen, settle or scroll the page and retry in a fresh directory.

## Hand back the evidence

Each run creates a private folder under `~/.local/share/capture-annotations/`. Pass `directory=...` to `Review` to choose a new output directory.

Lead with a link to the absolute `index.html` path. It embeds the originals and annotated PNGs so the reviewer can preview or save just that file on another device. Use ← and → to browse, toggle pins or choose Actual size. The numbered PNGs and `originals/` folder remain available on the capture machine.

Offer the printed editor link only when the reviewer is on the capture machine. For a terminal, give the printed `code` or `cursor` command. With a remote or unknown viewer, use the portable gallery and omit machine-local editor links. If asked for Remote SSH, use the reviewer's configured SSH alias.

Give a short tour of intentional changes separately from findings. Beside each visual finding, link its exact annotated PNG and cite the pin number, affected viewport, source line and reproduction steps. Link the matching baseline when available. Keep the artifacts local unless sharing is explicitly requested. Stop any servers you started.
