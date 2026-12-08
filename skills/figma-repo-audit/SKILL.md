---
name: figma-repo-audit
description: Verify the rendered web UI of a specific Git checkout, branch, or worktree against Figma. Use for a verdict-first implementation review with screenshots, recordings, complete findings and fixes.
---

Start the user-facing result with **PASS** or **FAIL** on its own line. Explain why in one sentence. On failure put **How to fix:** next and give the first actionable corrections. Link the HTML report and relevant images or recording. Use “verification incomplete” when the evidence failed. The audit reviews the implementation. Change application code only if the user also requests repairs.

### Establish what the verdict covers

Read the sibling `figma-frame-check/SKILL.md` for design capture and selectors. Select the requested checkout, frames, viewports, themes and interaction states. Inspect the repository’s own app entry point, startup/build commands and components. Identify every frame/state in the brief and declare each in the manifest. If a requested comparison lacks usable evidence, retain it as a case so the overall audit fails with the gap visible. A PASS applies to the declared states, mapped properties and rendered frame pixels.

Get the reference from the design through the underlying skill. Reuse an approved pinned snapshot or refresh with its REST or local export capture path. A live “matches the latest mockup” request needs fresh design evidence. Record the version or source observation time. Never generate the expected reference from the application under test. Use independent ticket/design inputs for the manifest and pins, including when testing untrusted changes to the application. Prefer stable semantic selectors and map visible layout, typography, colors, spacing and text that matter. Add states for hover, selected/error/empty variants, theme and breakpoints when specified. Video documents the interaction. Compare each expected endpoint separately.

### Run the audit

Use the manifest format in [references/manifest.md](references/manifest.md). The [order preview example](examples/order-preview/README.md) includes a runnable manifest, three pinned references and a one-pixel regression you can reproduce. Use an actual static checkout root or start the project’s normal server in the checkout. For generated assets, declare the project’s build step and serve its output. Command-based apps may need a clean dependency install in the disposable source checkout. Use the project’s lockfile, install command and package cache. Existing deployment or localhost URLs cannot identify the checkout. Put the manifest outside an isolated branch when you want the same design oracle across branches.

```sh
uv run "$SKILL/scripts/audit.py" --repo /path/to/worktree \
  --manifest /path/to/design-audit.json --out /path/to/reports
```

Set `SKILL` to the directory containing this file. A worktree path includes its current uncommitted changes. Add `--ref branch-or-sha` for the committed revision in a temporary detached worktree. Use `--chromium /path/to/chromium` for a project-specific installation. Playwright needs its video encoder. If missing, install it in the same Playwright environment with `uv run --with playwright==1.65.3 playwright install ffmpeg`. Pass `--engine` only when the underlying skill is installed elsewhere.

The runner calls `figma-frame-check.check_page` against the actual browser, takes fresh screenshots and records each state. Geometry and pixel comparisons default to exact. Keep a separately reviewed allowance only when the design owner accepts a demonstrated rendering difference. Never increase it to clear a failing run. When an allowance is active, the report still enumerates exact changed pixel areas. Map small critical artwork as a region and use `rejectTruncation` for labels that must fit. For additional independent design observations missing from the tool’s field vocabulary, use the visual evidence and compare the relevant cropped frame or add a focused state before claiming PASS.

### Read the result

Open `report.html`. The first lines of stdout, Markdown and HTML give the same verdict. The summary lists states, checked properties, changed pixels and timings. Each state includes all recorded differences with selectors, design/actual values and fixes, links to its original images, pixel areas and the live browser recording. Inspect the overlay and reference before attributing a visual-only difference to a CSS rule. Source hints must point to real files. Link the confirmed component or stylesheet when explaining a fix.

Exit 0 means every declared state passed. Exit 1 means the comparison finished and found differences. Exit 2 means verification was incomplete, possibly alongside measured differences. Both failure modes produce an overarching FAIL. Report actual elapsed times as measurements of the observed run. Use repeated, equal-work trials before making speedup claims.
