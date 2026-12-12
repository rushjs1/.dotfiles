# Capture sources

A capture writes `spec.json`, the snapshot. When it includes an image, it also writes `<sha256>.png` beside the snapshot. `verify` and figma-repo-audit read only these files.

## REST (`sync`)

- **Token:** needs `FIGMA_TOKEN` with the `file_content:read` scope, taken from the project's secret store.
- **Calls:** one call reads all mapped IDs together, one level deep. `--render` adds one image call and downloads a 1x PNG at the same file version.
- **Nested targets:** a target more than one level below the frame needs the IDs of the layers in between, listed in the map's `"ancestorIds"` array. Read them from the `get_metadata` outline. The error `no path from frame to X` means one is missing.
- **Versions:**
  - `--version V` pins a revision.
  - `--if-current` (also needs `file_metadata:read`) makes one `/meta` call and reuses the snapshot when the file version is unchanged. Use it to confirm freshness at handoff or at final review.
  - Any edit anywhere in the file changes the version, which triggers a scoped refresh.
- **Errors:** a 403, a 429, a missing layer and a version mismatch are all errors, and the previous snapshot stays in place. On a 429, stop and report, because `Retry-After` can be hours.

## Figma MCP `use_figma` (`mcp-script`, then `import-mcp`)

- `mcp-script` prints read-only Plugin API JavaScript that reads only the mapped nodes, by ID.
- Pass that script as the code argument to `use_figma` with the map's file key, following the connected tool's calling instructions. The reply is a small JSON object; save it exactly as returned.
- The reply carries a fingerprint of the map, so `import-mcp` rejects a reply produced from a different map. If the reply's `fileKey` is null, confirm that the call addressed the right file.
- MCP reads have no version. The snapshot records when Figma was read (`observedAt`), so recapture after a design change.

## `get_metadata` outline (`import-outline`)

- It provides `width` and `height` only, because outline positions are relative to each parent layer.
- The input can be the raw tool reply:
  - Capture finds the mapped frame by its `id` and ignores any text or other layers around it.
  - One outline of a parent section can therefore serve every frame inside it.
  - A hidden target fails the capture, and so does a frame inside a hidden layer.
- If you still need the outline, save just the requested frame subtree to disk. The probe accepts surrounding prose and skips unrelated layers.

  ```sh
  uv run "$SKILL/scripts/mcp_probe.py" --server desktop --map map.json \
    --tool get_metadata --save-outline frame.xml
  ```

  - `--server desktop` needs the Figma desktop app running with its MCP server enabled and the file open.
  - `--server remote` needs an MCP OAuth token in `FIGMA_MCP_ACCESS_TOKEN`. This is a different credential from the REST token. If your client manages OAuth, call its connected tools directly. Keep credentials in the client.

## Local `.fig` export (`from-fig`)

- **Setup:** needs the OpenPencil CLI; pass `--openpencil PATH` if it is not on PATH. `--page` names the Figma page. `fileKey` can be any alphanumeric label.
- **Flags:**
  - `--render` reads the properties and renders the 1x frame from the same file in one pass.
  - `--if-current` hashes the export, and reuses the snapshot when the file, page and map are unchanged.
- **Fallback:** how faithfully a third-party tool reads the file varies. Use an official Figma read for any property it cannot interpret.

## Reference PNG

- The image must be a 1x export of the same frame, revision, theme and state. Capture rejects any other size.
- `--render` (REST or `.fig`) produces the image automatically. Otherwise, pass `--reference frame.png`. Get the file from Figma's 1x export, or from `mcp_probe.py --tool get_screenshot --save-png frame.png` when the server returns a 1x image.
- Capture stores a copy named by its content hash beside `spec.json`.
- Recapturing a snapshot that already has an image needs a new image (`--render` or `--reference`). For a new REST or `.fig` revision, capture refuses the previous image unchanged.

## Repeat checks in Playwright

In a running Python Playwright test, add `$SKILL/scripts` to the Python path. Use a fresh page for each edit. Keep the browser process open across checks. For a logged-in flow, set up authentication and the requested state before measuring.

```python
from frame_check import check_page, load_snapshot

def verify_edit(browser, path, url, ready):
    snapshot = load_snapshot(path)
    page = browser.new_page(viewport=snapshot["map"]["viewport"], device_scale_factor=1, reduced_motion="reduce")
    try:
        response = page.goto(url, wait_until="load")
        if response is not None and not response.ok:
            raise ValueError(f"Page returned HTTP {response.status}")
        page.locator(ready).wait_for(state="visible")
        page.evaluate("() => document.fonts.ready.then(() => true)")
        return check_page(page, snapshot, 0.5, path.parent)
    finally:
        page.close()
```

Pass a synchronous Playwright browser, a `pathlib.Path` to `spec.json`, the route URL and a unique ready selector. Check that the returned `status` is `match`. Preserve the report on mismatch. For the checkout audit, use the audit runner so it also verifies the Git source and records each state.

## Timing a slow MCP path

`mcp_probe.py` times individual reads without printing design data.

- **Flags:** `--tool get_metadata|get_design_context|get_screenshot` (repeatable) and `--out timing.json`.
- **Output:** the times for initialize, list-tools and each call, in milliseconds, plus each reply's size.

Separate first capture from repeat checks. Compare the same fields, pixels and browser setup on both paths. Count errors and retries separately. A warm metadata read can cost less than launching Chromium.

See [the measured tradeoffs](benchmark.md) for hosted geometry, local renders and checkout audits.
