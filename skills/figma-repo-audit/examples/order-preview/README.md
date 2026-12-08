# Verify an order preview

This example checks a small HTML order preview at desktop and compact widths, then clicks to expand it. The three pinned design snapshots came from independently drawn frames in a native Figma export. Each snapshot includes a 1× reference PNG and 30 expected properties.

From the dotfiles repository root, run:

```sh
uv run skills/figma-repo-audit/scripts/audit.py --repo . \
  --manifest skills/figma-repo-audit/examples/order-preview/audit.json
```

The command prints the verdict and a path to the HTML report. A clean example passes all 90 properties and matches every frame pixel. Chromium and the Playwright video encoder are required. If needed, install the matching browser binaries with `uv run --with playwright==1.65.3 playwright install chromium ffmpeg`.

To reproduce a subtle failure, append this rule to `web/screen.css` in a disposable checkout and repeat the command:

```css
.tile[aria-expanded=true] .dot {background: #515a64}
```

The desktop and compact states still pass. After the click, one pixel changes from `#505a64` to `#515a64`. The overall verdict is FAIL with exit code 1. Open the expanded-state findings to see the color and the magnified pixel.
