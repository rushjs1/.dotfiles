# Audit manifest

The trusted JSON manifest has an `app` and a nonempty `cases` array. The following example checks two states on one route. Replace the example frame IDs, versions and selectors with the ones in the design handoff.

```json
{
  "app": {"cwd": ".", "command": ["npm", "run", "dev", "--", "--host", "127.0.0.1", "--port", "{port}", "--strictPort"]},
  "cases": [
    {
      "name": "Checkout summary",
      "route": "/checkout",
      "ready": "[data-testid='summary-ready']",
      "snapshot": "design/summary.json",
      "design": {"fileKey":"CheckoutDesign","frameId":"1:2","version":"319"},
      "rejectTruncation": ["1:5"],
      "sources": {"1:5":"src/CheckoutHeading.tsx"}
    },
    {
      "name": "Delivery options open",
      "route": "/checkout",
      "actions": [{"op":"click","selector":"button[aria-label='Delivery options']"}],
      "ready": "[role='listbox']",
      "snapshot": "design/delivery.json",
      "design": {"fileKey":"CheckoutDesign","frameId":"1:8","version":"319"}
    }
  ]
}
```

- `app.staticRoot` is a directory relative to the checkout root. Use it for a static app, e.g. `{"staticRoot":"public"}`. For a built app, use `{"prepare":["npm","run","build"],"staticRoot":"dist"}`. A development server instead takes an argument array in `app.command`, with its own unused port supplied as `{port}` and `PORT`. The runner verifies that the server process it started owns that port and asks it for a short-lived, random checkout-specific file. It tries public, web, wwwroot, static and the command directory at URL prefix /. For a different static mount, add `"proof":{"directory":"client/public","urlPrefix":"/assets"}`. The proof file is removed immediately. A service without a static mount can expose a local test endpoint returning the launch environment value `FIGMA_AUDIT_NONCE` and use `"proof":{"route":"/__test/checkout"}`. `app.cwd` sets the command working directory within the checkout. `app.timeoutSeconds` defaults to 60 for build/startup. An ignored static artifact must have been created or rewritten by this run’s build. For both static serving and a verified public mount, the runner checks browser-requested ignored assets against their pre-build file inventory. Use the normal fresh production build when incremental output is stale. Checkout proof for a server-rendered route identifies the launched process. Its templates, API responses and any assets served through custom rewrites still depend on the declared server and build. A build can create or regenerate untracked files in a dedicated output directory. The report records them and the resulting checkout fingerprint. Build errors include the final 1,200 bytes of combined build output in the local report. Use trusted commands from the project. The runner targets POSIX Git worktrees and Chromium.
- A command-based server in a checkout containing ignored files runs in a disposable copy of its Git index and Git-visible worktree files, including uncommitted edits. Configure `app.prepare` to install dependencies from the lockfile and produce any necessary build output there. Use the project’s package cache for repeated installs. A custom build directory can be named in `app.outputRoot`. Put local runtime configuration in the launch environment. The report includes the last part of the local server log on incomplete runs.
- `route` is a same-origin path including any intended query or fragment. If a real interaction navigates, specify its expected `finalRoute`. Each case gets a fresh browser context with the snapshot’s viewport and DPR 1. `colorScheme` accepts light/dark and `reducedMotion` defaults to reduce.
- `actions` run in order before the final `ready` selector. Supported operations are `click`, `hover`, `waitVisible`, `fill`, `press` and `select`. The last three take a string `value`. Supply a state-specific ready selector for actions or URL-selected states. For synchronous states only, you may explicitly set `"settledOnLoad":true`. Candidate passes receive a second measurement. Use test accounts/data suitable for inclusion in a local recording.
- `snapshot` is relative to the manifest. The underlying skill stores the 1× PNG beside it under its digest. `design` identifies the file and frame plus a `version`, `snapshotSha256`, or both. Use the SHA-256 of the JSON file for unversioned MCP captures. A hash binds to the provided baseline. The underlying capture process establishes its provenance.
- `regions` takes strings such as `"1:7=0"` for separately checked image budgets. The mapped layer must include x, y, width and height. `rejectTruncation` takes layer IDs mapped for text. Each optional `sources` entry maps a layer to an existing checkout-relative source file.
- Default acceptance requires zero property drift and zero changed pixels. A reviewed exception can set `"visualAllowance":{"channel":12,"percent":0.5,"reason":"Approved baseline calibration, design review 42"}`. This hypothetical example is specific to its reviewed state. A nonzero region budget also needs a rationale. Exact-pixel areas are always reported.
- Outputs are written in a new directory under `--out`. Timing covers local execution against the pinned design. Checkout identity covers Git’s committed object, tracked working changes and nonignored untracked files. The report identifies the exact comparison scope and the reference digest.
