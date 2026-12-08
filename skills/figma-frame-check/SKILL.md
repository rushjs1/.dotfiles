---
name: figma-frame-check
description: Verify a rendered web screen against a scoped, reusable Figma snapshot. Use when Claude Code or Codex repeatedly reads large Figma files during implementation or QA.
---

Pick the exact frame, state, theme, and viewport in the ticket. Use the frame link and the implementation's existing stable CSS or test selectors. If the IDs are unknown, call Figma MCP `get_metadata` once on the smallest useful selection. For implementation guidance use `get_design_context` on the relevant child. Keep the existing component, design-token and accessibility requirements.

### Define the evidence

Create a JSON map like the example below. Use the branch key for a branch link, and convert numeric node-ID pairs in URLs from hyphens to colons. Map a few properties that matter to the ticket. Choose a frame selector unique on the page. Each layer selector must resolve exactly once within that frame. The same selector can appear in a different screen or sidebar.

```json
{
  "fileKey": "YourFileOrBranchKey",
  "frameId": "1:2", "frameSelector": "main",
  "viewport": {"width": 1440, "height": 900},
  "targets": [
    {"id": "1:4", "selector": "[data-testid='checkout-title']", "fields": ["x", "y", "text", "fontSize", "fontWeight", "color"]},
    {"id": "1:8", "selector": ".checkout-summary", "fields": ["width", "paddingLeft", "borderRadius", "backgroundColor"]}
  ]
}
```

Set `SKILL` to the directory containing this SKILL.md and `CLI="$SKILL/scripts/frame_check.py"` in the shell. Use Python 3.11+. The frame and all mapped nodes must belong to the same design and state. Coordinates are relative to the frame's border box in CSS pixels. Additional fields are `height`, `paddingTop`, `paddingRight` and `paddingBottom`. Colors compare a single opaque sRGB paint. The browser resolves modern CSS color syntax to sRGB. Use visual evidence for translucent layers and layered backgrounds. Text supports original, uppercase and lowercase single runs. Use a frame image for mixed styles or other casing. Width and height refer to the rendered bounding box. Choose a matching browser element for text boxes whose Figma bounds include extra space. The tool checks the fields explicitly listed in the map.

### Capture once per design handoff

Pick the source available to the project. Keep snapshots and PNGs in a private per-project directory. Each command prints a short summary.

- **Existing remote Figma MCP.** Run `python "$CLI" mcp-script --map map.json`. Send its emitted read-only JavaScript as the code argument to the official `use_figma` tool with the mapped file or branch key. Follow the connected tool's current calling instructions. Save the returned object verbatim as `reply.json`, then run `python "$CLI" import-mcp --map map.json --input reply.json --out spec.json`. The request fingerprint binds facts to the map. If the plugin runtime omits the file key, confirm the tool call addressed the correct file. The remote script records the observation time. MCP observations are unversioned, and capturedAt is the local import time. A saved XML outline can predate its import. Recapture after a design change.
- **Desktop or read-only MCP with geometry checks.** Call `get_metadata` for the exact frame. Save its XML payload alone, with the frame as its root. Use a map listing only width and height, then run `python "$CLI" import-outline --map map.json --input frame.xml --out spec.json`. An incomplete outline fails the capture.
- **REST with revision tracking.** With `FIGMA_TOKEN` supplied by the project's secret mechanism and `file_content:read`, run `python "$CLI" sync --map map.json --out spec.json`. This requests the mapped IDs together at depth 1. For nested targets, add intermediate container IDs to an optional `ancestorIds` array in the map. The shallow replies must connect each target to the frame. A scoped MCP outline can supply those IDs. Use `--version VERSION` for a specific revision. Use `--if-current` at a handoff or final review to probe `/meta` (also needs `file_metadata:read`) and fetch nodes only when needed. A changed file revision triggers a scoped refresh even if someone edited another page. A 403, 429, missing layer, or stale version is an error. Observe any reported Retry-After. After a failed refresh, the old file is still the old baseline.
- **Local .fig export.** With OpenPencil CLI installed, run `python "$CLI" from-fig --fig design.fig --page 'Page name' --map map.json --out spec.json`. Use `--openpencil /path/to/openpencil` if necessary. For exports, fileKey may be a stable alphanumeric local label. Add `--if-current` for repeat checks. The CLI hashes the current file and reuses the snapshot only when the export digest, page, and map match and the saved reference image passes its integrity check. A changed export requires a new capture. For visual checks, add `--render --if-current`. OpenPencil reads properties and renders the 1× frame border box from the same file in one evaluation. A saved PNG from an earlier revision cannot be rebound to a changed export. This establishes freshness against the file on disk. To check for edits in the hosted design, obtain a current export or use the versioned REST path. Third-party import fidelity varies by file and feature. Use an official Figma read if a property or page cannot be interpreted.

With REST, add `--render` to sync to request the frame PNG at exactly the returned file version. With MCP, or when supplying an external reference for an export, get a **1× PNG** of the same frame, revision, theme and state from Figma. Pass `--reference frame.png` to the capture command. Run it with `uv run "$CLI"` when attaching or downloading images so Pillow is available. It stores a content-hashed copy next to the snapshot. Use `--if-current --render` for a version-checked visual refresh. An external PNG relies on the supplying workflow to establish provenance. If identical PNG bytes are supplied across a changed revision in the same snapshot, capture refuses the pairing. Use `--render` to refresh even when the design edit produces identical pixels. Geometry or text alone cannot establish icon fidelity, stacking, clipping, gradients, or shadows.

### Verify each implementation edit

Launch the application through its normal entry point. Run the CLI against the rendered route. Use the app's settled-state selector for async screens.

```sh
uv run "$CLI" verify \
  --snapshot spec.json --url http://localhost:3000/checkout \
  --ready '[data-testid="checkout-ready"]' --chromium /usr/bin/chromium
```

Use the project's Python Playwright environment if available. Omit `--chromium` to use Playwright's installed Chromium. For authenticated or interactive flows, import `check_page(page, snapshot, tolerance, folder)` from the CLI and call it in the existing Python Playwright test after login, state setup and fonts settle. Set the page to the mapped viewport and DPR 1. Pass a snapshot read by `load_snapshot(path)` and its parent directory as `folder`. The UI is measured again on every run. No Figma request occurs during verification.

Exit 0 means the mapped checks passed against the stated capture. Exit 1 reports differences. Exit 2 means verification could not complete. Pixel geometry defaults to ±0.5 CSS px. Image comparison defaults to exact pixels composited on white. Calibrate `--channel-tolerance` and `--max-diff-percent` on known-good renders with the same browser and fonts. For a small icon or other critical region, map its design `x`, `y`, `width` and `height`. Add repeatable `--region NODE_ID=PERCENT` to apply a separate changed-pixel allowance inside those coordinates. Measure a known-good render and a seeded defect before adopting thresholds for that region. When the full label must fit, map its text and add repeatable `--reject-truncation TEXT_NODE_ID`. This flags CSS ellipsis or line clamp overflowing the mapped element. Use visual evidence for clipping by other elements or obscured text. In the result, `visual: null` means there was no image comparison. Report the revision or capture time, covered properties and visual status. Escalate persistent differences to a targeted Figma screenshot or design-context call. Use `--evidence-dir DIR` to save the actual Chromium frame, the checked reference, the changed-pixel overlay and the report in a new run directory. A dimension mismatch produces the two images and their sizes. Recheck freshness before claiming a match to the current design.

### Measure a client's live MCP path

Run the adjacent `scripts/mcp_probe.py` with uv to time actual reads. Start with one call. On desktop, open the intended file or branch in Figma and enable its local MCP server. Desktop tool versions that omit fileKey address the open file. Remote mode requires an authorized MCP OAuth bearer in `FIGMA_MCP_ACCESS_TOKEN`. The REST personal access token is a separate credential. If the agent client manages OAuth internally, measure with its native tool logs or use the MCP capture workflow above.

```sh
uv run "$SKILL/scripts/mcp_probe.py" --server desktop --map map.json \
  --tool get_metadata --save-outline frame.xml --out metadata-timing.json
```

Use `--tool get_design_context` or `--tool get_screenshot` on the same frame to time those steps individually when the existing skill uses them. Tool result sizes are serialized JSON bytes. Record agent input tokens, retries, and total elapsed time from the agent runner separately. Time capture and screenshot refresh as part of the first pass and time the local browser check on each subsequent edit.
