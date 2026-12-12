---
name: figma-frame-check
description: Figma frame check. Measure a running web page against one Figma frame (layout, spacing, type, color, copy, pixels) using a saved snapshot, so repeat checks make zero Figma calls. Use when building or reviewing UI from a Figma link or node-id, or when Figma MCP reads of a large file are slow. For a PASS/FAIL report on a branch or worktree, use figma-repo-audit.
---

# Figma frame check

Capture one frame once. After each edit, measure the running app against that snapshot with zero Figma calls. The result covers the captured design. It cannot tell you whether a teammate has changed the file since then.

## Figma call budget

- Start with **Copy link to selection** and run `init` before any design read. Ask for a frame link if you cannot identify the target.
- If you know the layer IDs, skip discovery. Otherwise call `get_metadata` on the smallest useful frame once. For width and height checks, save that same reply for `import-outline`.
- For other fields, capture all mapped nodes together. Add one 1× screenshot per visual state if the source does not render it. Use `get_design_context` only for the child you need to implement.
- If the server requires a session, use the connected client to create it once and pass its ID on each file call.
- Read comments only when the task includes feedback. Scope the request to the frame where possible. A snapshot contains neither comments nor live collaborator activity.
- For the latest design, check freshness once at handoff. Use `--if-current` with REST or a current local export. Recapture unversioned MCP evidence. If a refresh fails, report the previous snapshot as an older baseline. Stop Figma reads on a rate limit.

## Setup

`SKILL` is the directory holding this file. Run every command through uv, which supplies Python 3.11+ and the pinned packages.

```sh
CLI="$SKILL/scripts/frame_check.py"
uv run --python 3.12 --with playwright==1.65.3 playwright install chromium   # once per machine
```

## 1. Init

```sh
uv run "$CLI" init --url 'https://www.figma.com/design/KEY/Name?node-id=12-345' \
  --selector main --viewport 1440x900
```

- `--selector` is the CSS selector of the element that renders the frame.
- `--viewport` is the browser size for this design, usually the frame's width and a typical height.
- Init reads design, file, prototype and branch links, and makes no Figma call.
- It writes `map.json` into `dir`. The default `dir` is `~/.cache/figma-frame-check/<fileKey>/<12-345>/`, which every worktree shares. Change the root with `FIGMA_FRAME_CACHE`, or set the folder with `--dir`.
- An existing map in that folder is kept as it is.

Set `DIR` to the printed `dir`. When `ready` is true, the snapshot matches the saved map and any attached PNG passed its integrity check. Check `keptFromExistingMap` and confirm the saved selector, viewport and fields cover this request. Pixel checks also require `hasReferencePng: true`. If the capture covers the request and the pinned revision is acceptable, go to step 4.

## 2. Map targets

Map only fields your capture source can read (step 3): a `get_metadata` outline gives `width` and `height`, and every other source gives all fields.

In `$DIR/map.json`, add one target per element the ticket cares about. `id` is the Figma layer ID from the `get_metadata` outline. `selector` finds the same element in the app.

```json
{"id": "12:350", "selector": "[data-testid='order-title']", "fields": ["text", "fontSize", "fontWeight", "color"]}
```

| Field | Compared as |
| --- | --- |
| `x`, `y` | offset from the frame's top-left corner, CSS px |
| `width`, `height` | rendered box, CSS px |
| `paddingTop`, `paddingRight`, `paddingBottom`, `paddingLeft` | padding of an auto-layout frame |
| `fontSize`, `fontWeight` | numbers |
| `borderRadius` | one uniform radius |
| `color` (text layers), `backgroundColor` (other layers) | a single opaque solid fill, as `#rrggbb` |
| `text` | characters, with Figma's uppercase or lowercase setting applied |

- `frameSelector` matches exactly one element on the page. Each target selector matches exactly one element inside it.
- Use 1–40 targets per map. Each breakpoint and each state (open, error, empty) is its own frame. Split a busier frame across several maps with `--dir`.
- For text layers, map `text`, `fontSize`, `fontWeight` and `color`. Text box sizes depend on each renderer's font metrics, so map text geometry only for a box with a fixed size in the design.
- The frame image (a reference PNG) covers what the fields do not: line height, letter spacing, font family, gap, gradients, shadows, translucency, icons and mixed-style text.

Done when every element the ticket names has a target.

## 3. Capture

Run from `$DIR`. Use a saved outline for dimensions alone. Choose a versioned source when the review requires a design revision. [references/capture.md](references/capture.md) has each source's flags, freshness rules and errors.

| Source | Command | Reference PNG |
| --- | --- | --- |
| `FIGMA_TOKEN` (REST, `file_content:read`) | `uv run "$CLI" sync --map map.json --out spec.json --render` | yes, at the captured version |
| Figma MCP that offers `use_figma` | `uv run "$CLI" mcp-script --map map.json`, run the output with `use_figma`, save the reply exactly as returned to `reply.json`, then `uv run "$CLI" import-mcp --map map.json --input reply.json --out spec.json` | with `--reference frame.png` |
| Figma MCP `get_metadata` only | save the outline as `frame.xml`, then `uv run "$CLI" import-outline --map map.json --input frame.xml --out spec.json` | with `--reference frame.png` |
| Local `.fig` export and OpenPencil | `uv run "$CLI" from-fig --fig design.fig --page 'Page' --map map.json --out spec.json --render` | yes |

Done when capture exits 0 and the summary covers the requested fields. Keep the snapshot and any PNG together.

## 4. Verify after each edit

For a running Python Playwright suite, [reuse Chromium](references/capture.md#repeat-checks-in-playwright) and open a fresh page per check. For a single check, run the CLI.

```sh
uv run "$CLI" verify --snapshot "$DIR/spec.json" --url http://localhost:3000/orders \
  --click 'button[aria-label="Show details"]' --ready '[data-testid="details-open"]' \
  --evidence-dir ./figma-evidence
```

- `--click` (repeatable, in order) reaches a state behind clicks. `--ready` waits for a selector that appears once the state has settled. Hover, typing and multi-step states go through figma-repo-audit's `actions`.
- **Exit codes:**
  - 0 means every mapped field matched, and the image too if there is one.
  - 1 means differences. The first 20 are listed with expected and actual values, and `differenceCount` gives the total.
  - 2 means the check could not run, and the message says why.
- **Tolerances:**
  - Geometry tolerance is ±0.5 CSS px (`--tolerance`). figma-repo-audit compares geometry exactly, so pass `--tolerance 0` to preview its result.
  - Pixels compare exactly. Figma and Chromium smooth text edges differently, so for a frame with text, run once on a render you know is correct. Then set `--max-diff-percent` just above the `visual.changedPercent` it reported. `--channel-tolerance N` (0–255) ignores color shifts of up to N per channel.
  - Keep icons strict with `--region NODE_ID=0`. The icon's `x`, `y`, `width` and `height` must be mapped.
  - Flag cut-off labels with `--reject-truncation NODE_ID`.
- `--evidence-dir` saves `actual.png` and `report.json`, plus `reference.png` and `diff.png` when the snapshot has an image.

Done when verify exits 0, or every difference it reports is fixed or explained.

## 5. Report

Report:
- the snapshot's `version`; for sources without versions, when Figma was read (`sourceObservedAt`, else `capturedAt`),
- the number of fields checked,
- whether pixels were compared (`"visual": null` means they were not).

If a difference persists and the snapshot may be stale, refresh it (step 3). Escalate to a `get_screenshot` or `get_design_context` call only on that one layer.
