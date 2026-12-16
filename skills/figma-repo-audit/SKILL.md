---
name: figma-repo-audit
description: Audit a branch, commit or worktree against Figma frames for a final PASS/FAIL implementation review with screenshots, recordings and fixes. Use before merge or handoff. While building, use figma-frame-check for fast per-edit checks.
---

# Figma repo audit

Start the reply with **PASS** or **FAIL** on its own line, then one sentence on why. On FAIL, put **How to fix:** next with the first corrections. Link `report.html` and the images or recording that show each problem. On exit 2, say "verification incomplete". Change application code only when the user also asks for repairs.

The audit makes no Figma calls. It launches the app from the checkout and checks each declared state in Chromium. A PASS covers the mapped properties and any compared pixels at the captured revision. Report property-only cases explicitly. Current comments and collaborator activity require separate evidence.

## 1. Snapshots

Capture each frame with figma-frame-check, steps 1–3 of [its SKILL.md](../figma-frame-check/SKILL.md). Reuse the snapshots captured while building. Run `init` to locate them. If the user asks for the latest design, [check freshness](../figma-frame-check/references/capture.md) before pinning the snapshots. Use the same pins across branches so a teammate's design edits cannot change the comparison halfway through.

Use design evidence independent of the code under review. Map every property the review must cover. Each visual case needs the frame's 1× PNG beside `spec.json`. If the capture lacks a PNG, set `"visual": false` for a property-only check. That check can miss artwork, shadows and spacing outside the mapped fields.

Done when every frame, viewport, theme and interaction state in the brief has a snapshot, with a PNG for each visual case.

## 2. Manifest

Write the manifest per [references/manifest.md](references/manifest.md): one `app` and one case per state. Keep a requested state as a case even when its evidence is missing, so the gap fails the audit instead of shrinking it. To audit several branches against one design, keep the manifest outside the branches.

Done when every state in the brief is a case with its route, actions, ready selector and snapshot.

## 3. Run

```sh
uv run "$SKILL/scripts/audit.py" --repo /path/to/worktree \
  --manifest /path/to/audit.json --out /path/to/reports
```

Set `SKILL` to this skill's directory. `--repo` audits the working tree with its uncommitted edits. Add `--ref BRANCH_OR_SHA` to audit a commit in a temporary worktree instead. `--help` lists the other flags. On a new machine, install the browser and video encoder once with `uv run --python 3.12 --with playwright==1.65.3 playwright install chromium ffmpeg`.

Done when the command exits and stdout ends with the report path.

## 4. Read and report

Link `report.html` for remote review. The file includes the images, browser recordings, and downloadable JSON and Markdown reports. Click an image to see it at its original size. Click again to collapse it.

The report starts with the same verdict, reason and fixes as stdout. Each state lists every difference with its selector, design value, rendered value and fix. Compare the overlay with the reference before tying a visual-only difference to a CSS rule. Name the component or stylesheet you confirmed in each fix.

Done when the reply opens with the verdict and every finding has a fix and a link to its evidence.

## Exit codes

- `0`: every declared state passed.
- `1`: the comparison finished and found differences.
- `2`: verification incomplete, sometimes alongside differences.

Exits 1 and 2 are both FAIL.

## Gotchas

- **Dev servers run in a copy.** When `app.command` runs in a checkout with ignored files, the audit copies only the Git-visible files, so `node_modules`, `.env` and build output are absent. Install dependencies in `app.prepare` and raise `app.timeoutSeconds` (default 60) to cover the install. Export runtime settings as environment variables in the shell that runs the audit, and the server inherits them.
- **Calibrate the pixel allowance once.** Browser text rarely matches Figma pixel for pixel. For a text-heavy frame, audit a reviewed known-good build, set `visualAllowance` just above the measured difference, and record who approved it and why in `reason`. Keep that value fixed afterwards, and treat a later image failure as a finding to fix or take to the design owner.
- **Geometry is exact.** Positions and sizes compare at 0 CSS px, while figma-frame-check's `verify` allows ±0.5, so a state that passed while building can fail here. Map `x`, `y`, `width` and `height` on boxes that must be exact. Check text through `text`, font and color fields, and leave text boxes to the frame image.
