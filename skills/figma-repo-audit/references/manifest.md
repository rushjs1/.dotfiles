# Audit manifest

A JSON object with an `app` and a nonempty `cases` array. A relative `snapshot` resolves from the manifest's folder. Every `app` path resolves from the checkout root. [The order preview manifest](../examples/order-preview/audit.json) is a runnable static example.

## Static app

```json
{
  "app": {"staticRoot": "web"},
  "cases": [
    {"name": "Desktop order preview", "route": "/", "ready": ".tile[aria-expanded=false]",
     "snapshot": "design/desktop/spec.json"},
    {"name": "Expanded order preview", "route": "/", "ready": ".tile[aria-expanded=true]",
     "actions": [{"op": "click", "selector": ".tile"}], "snapshot": "design/expanded/spec.json"}
  ]
}
```

## Dev server

```json
{
  "app": {
    "prepare": ["npm", "ci", "--prefer-offline", "--no-audit", "--no-fund"],
    "command": ["npm", "run", "dev", "--", "--host", "127.0.0.1", "--port", "{port}", "--strictPort"],
    "timeoutSeconds": 600
  },
  "cases": [
    {"name": "Checkout summary", "route": "/checkout", "ready": "[data-testid='summary-ready']",
     "snapshot": "~/.cache/figma-frame-check/AbC123/1-2/spec.json",
     "rejectTruncation": ["1:5"], "sources": {"1:5": "src/CheckoutHeading.tsx"}},
    {"name": "Delivery options open", "route": "/checkout", "ready": "[role='listbox']",
     "actions": [{"op": "click", "selector": "button[aria-label='Delivery options']"}],
     "snapshot": "~/.cache/figma-frame-check/AbC123/1-8/spec.json", "visual": false}
  ]
}
```

## `app` keys

| Key | Meaning |
| --- | --- |
| `staticRoot` | Folder served as is, e.g. `"public"`. Set this or `command`. |
| `command` | Argument list that starts the app's server. `{port}` becomes a free port, also passed as `PORT` with `HOST=127.0.0.1`. The server must listen on that port. |
| `cwd` | Folder that runs `prepare` and `command`. Default `"."`. |
| `prepare` | Argument list run once before serving, to install dependencies or build. Required when the served files live in an ignored folder such as `dist`, so this run builds them. |
| `timeoutSeconds` | Limit for `prepare`, and again for the server to start listening. Default 60, maximum 1800. |
| `proof` | Where the audit checks that the launched server serves this checkout. See the notes. |
| `outputRoot` | Build output folder, when `prepare` writes untracked files outside `staticRoot` and `proof.directory`. |

## Case keys

| Key | Meaning |
| --- | --- |
| `name` | Unique state label for the report. Required. |
| `route` | Path beginning with `/`, including any query or fragment. Required. |
| `snapshot` | figma-frame-check `spec.json`, with its PNG beside it. Required. Absolute and `~` paths work, e.g. the cache path `init` prints. |
| `ready` | Selector that is visible once the state is ready. Required after `actions` and on a route with a query or fragment. |
| `actions` | Steps run in order after load: `click`, `hover` or `waitVisible` as `{"op", "selector"}`, and `fill`, `press` or `select` with a string `value` as well. |
| `finalRoute` | Expected route when an action navigates. |
| `settledOnLoad` | `true` in place of `ready`, for a state that is complete as soon as the page loads. |
| `colorScheme` | `"light"` (default) or `"dark"`. |
| `reducedMotion` | `"reduce"` (default) or `"no-preference"`. |
| `visual` | `false` compares mapped properties only, so the snapshot needs no PNG. The report says the frame image was not compared. |
| `design` | Optional pin that fails the audit when the snapshot no longer matches: `fileKey` and `frameId`, plus `version`, `snapshotSha256` (`shasum -a 256 spec.json`) or both. MCP captures have no version, so pin their hash. |
| `visualAllowance` | `{"channel": 0–254, "percent": under 100, "reason": "..."}`: the per-channel difference a pixel may have and the share of changed pixels to accept. Calibrate it as SKILL.md's Gotchas describe. |
| `regions` | `["NODE_ID=PERCENT"]`: a separate changed-pixel budget inside a mapped layer with `x`, `y`, `width` and `height`, e.g. an icon. A nonzero budget needs a `visualAllowance` with its `reason`. |
| `rejectTruncation` | IDs of layers mapped with `text` whose full label must fit, with no ellipsis or line clamp. |
| `sources` | `{"layerId": "src/File.tsx"}`: an existing checkout file named in that layer's fix. |

## Notes

- Each case opens a fresh browser context at the snapshot's viewport and DPR 1, and records it. Use test accounts and data you are comfortable keeping in a local video.
- **When to set `app.proof`.** For a `command` app, the audit writes a short-lived file into `public`, `web`, `wwwroot`, `static` or the `cwd` folder and fetches it at `/`. Set `proof` when the server mounts its public folder elsewhere, as `{"directory": "client/public", "urlPrefix": "/assets"}` with the folder relative to the checkout root. For a server with no static folder, add a test route that returns the `FIGMA_AUDIT_NONCE` environment value and set `{"route": "/__test/checkout"}`.
