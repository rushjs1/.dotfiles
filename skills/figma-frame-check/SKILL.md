---
name: figma-frame-check
description: Figma frame check. Measure a running web page against one Figma frame (layout, spacing, type, color, copy, pixels) using a saved snapshot, so repeat checks make zero Figma calls. Use when building or reviewing UI from a Figma link or node-id, or when Figma MCP reads of a large file are slow. For a PASS/FAIL report on a branch or worktree, use figma-repo-audit.
---

# Figma frame check

On a large file, each Figma call can take minutes. This skill reads one frame **once** into a local **snapshot**. After that, it measures the running app against the snapshot in about half a second per check, with zero Figma calls.

## Figma call budget

Verifying a frame takes two or three Figma reads: `get_metadata` for layer IDs, one capture call, and, for an MCP capture that compares pixels, one saved `get_screenshot`. Scope every read to a node ID.

- Start from a frame link that contains `node-id` (in Figma, right-click the frame and choose **Copy link to selection**). When the request has no link, ask for one. A link is much faster than browsing a large file for the frame.
- `get_metadata` on the frame is the cheap first read: layer IDs, names, types and sizes.
- `get_design_context` is for building, and it is the largest and slowest read. Call it on the one child you are building, and narrow to a smaller child when the reply is truncated.
- Call `get_screenshot` once per frame, either to see it or to save the reference PNG.
- After capture, the snapshot is the design, and every check reads it. When another skill or a ticket asks you to re-check the page against Figma, run `verify` against the snapshot. Recapture only when the design itself changed.
- A 429 or rate-limit reply ends Figma reads for this run. Report it, and keep working from the snapshot.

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

Done when it prints `dir`. Set `DIR` to that path. If `ready` is true and the user did not ask for the latest design, go to step 4. `ready` means a snapshot exists, matches this map and has its PNG.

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

Run from `$DIR`, using the first source you have. [references/capture.md](references/capture.md) has each source's flags, freshness rules and errors.

| Source | Command | Reference PNG |
| --- | --- | --- |
| `FIGMA_TOKEN` (REST, `file_content:read`) | `uv run "$CLI" sync --map map.json --out spec.json --render` | yes, at the captured version |
| Figma MCP that offers `use_figma` | `uv run "$CLI" mcp-script --map map.json`, run the output with `use_figma`, save the reply exactly as returned to `reply.json`, then `uv run "$CLI" import-mcp --map map.json --input reply.json --out spec.json` | with `--reference frame.png` |
| Figma MCP `get_metadata` only | save the outline as `frame.xml`, then `uv run "$CLI" import-outline --map map.json --input frame.xml --out spec.json` | with `--reference frame.png` |
| Local `.fig` export and OpenPencil | `uv run "$CLI" from-fig --fig design.fig --page 'Page' --map map.json --out spec.json --render` | yes |

Done when capture exits 0 and prints its summary. From here on, the snapshot is the design.

## 4. Verify after each edit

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
- **Logged-in flows:** from an existing Python Playwright test, add `$SKILL/scripts` to `sys.path` and `from frame_check import check_page, load_snapshot`. After login, call `check_page(page, load_snapshot(path), 0.5, path.parent)` with the snapshot's viewport and a device scale factor of 1.

Done when verify exits 0, or every difference it reports is fixed or explained.

## 5. Report

Report:
- the snapshot's `version`; for sources without versions, when Figma was read (`sourceObservedAt`, else `capturedAt`),
- the number of fields checked,
- whether pixels were compared (`"visual": null` means they were not).

If a difference persists and the snapshot may be stale, refresh it (step 3). Escalate to a `get_screenshot` or `get_design_context` call only on that one layer.
