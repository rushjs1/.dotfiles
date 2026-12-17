# Verify an order preview

This example audits a small HTML order preview at desktop and compact widths, then clicks to expand it. Its three snapshots come from independently drawn frames in a native Figma export. Each maps 30 properties and has a 1× reference PNG, and `audit.json` pins each one by hash with the optional `design` key.

Install Chromium and the video encoder once, then run the audit from the dotfiles repository root:

```sh
uv run --python 3.12 --with playwright==1.65.3 playwright install chromium ffmpeg
uv run skills/figma-repo-audit/scripts/audit.py --repo . \
  --manifest skills/figma-repo-audit/examples/order-preview/audit.json
```

It prints PASS, then "All 90 properties and every frame pixel matched across 3 declared states.", then the path to `report.html`.

## Reproduce a one-pixel regression

Darken the dot in the expanded state in a throwaway worktree, audit it, then remove the worktree:

```sh
git worktree add --detach /tmp/order-preview-regression HEAD
echo '.tile[aria-expanded=true] .dot {background: #515a64}' \
  >> /tmp/order-preview-regression/skills/figma-repo-audit/examples/order-preview/web/screen.css
uv run skills/figma-repo-audit/scripts/audit.py --repo /tmp/order-preview-regression \
  --manifest skills/figma-repo-audit/examples/order-preview/audit.json
git worktree remove --force /tmp/order-preview-regression
```

The desktop and compact states still pass. The expanded state reports the `.dot` background as `#515a64` where the design has `#505a64`, plus one changed pixel, so the verdict is FAIL with exit code 1. Open the expanded state in the report to see the magnified pixel.
