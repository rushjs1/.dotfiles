#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["playwright==1.65.3","pillow==13.0.0","psutil>=6,<8"]
# ///
"""Verify a selected checkout against pinned Figma frames and write a portable evidence report."""

import argparse
import contextlib
import hashlib
import importlib.util
import inspect
import json
import shutil
import sys
import tempfile
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright

from checkout import (
    checkout,
    git,
    identity,
    launch,
    prepare_output,
    require,
    runtime_checkout,
)
from pixels import changes, zooms
from reporting import write_reports, summary


def engine(path):
    path = (
        path
        or Path(__file__).resolve().parents[2]
        / "figma-frame-check/scripts/frame_check.py"
    )
    if path.is_dir():
        path = path / "scripts/frame_check.py"
    require(
        path.is_file(),
        "Install figma-frame-check alongside this skill, or pass --engine /path/to/figma-frame-check",
    )
    spec = importlib.util.spec_from_file_location("audit_frame_engine", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    require(
        "full_details" in inspect.signature(module.check_page).parameters,
        "Upgrade figma-frame-check to the version included with figma-repo-audit for complete findings.",
    )
    return module


def ms(start):
    return round((time.perf_counter() - start) * 1000, 1)


def error_text(exc):
    return (str(exc).split("Call log:", 1)[0].strip() or type(exc).__name__)[:2000]


def design(case, base, fc):
    require(
        set(case)
        <= {
            "name",
            "route",
            "snapshot",
            "design",
            "ready",
            "actions",
            "regions",
            "rejectTruncation",
            "visualAllowance",
            "sources",
            "colorScheme",
            "reducedMotion",
            "finalRoute",
            "settledOnLoad",
            "visual",
        },
        "Unknown case setting",
    )
    path = (base / Path(case["snapshot"]).expanduser()).resolve()
    require(
        path.is_file(),
        f"Capture the Figma snapshot for {case['name']} or correct its manifest path: {path}",
    )
    raw = path.read_bytes()
    snap = fc.validate_snapshot(json.loads(raw))
    digest = hashlib.sha256(raw).hexdigest()
    if "design" in case:
        pin = case["design"]
        require(
            isinstance(pin, dict)
            and set(pin) <= {"fileKey", "frameId", "version", "snapshotSha256"},
            "Invalid design pin",
        )
        require(
            all(pin.get(k) == snap["map"][k] for k in ("fileKey", "frameId")),
            "Design pin and snapshot identify different Figma frames",
        )
        require(
            pin.get("version") or pin.get("snapshotSha256"),
            "Pin the design version or snapshot SHA-256",
        )
        if "version" in pin:
            require(
                pin["version"] and pin["version"] == snap["version"],
                "Design version differs from the requested pin",
            )
        if "snapshotSha256" in pin:
            require(
                pin["snapshotSha256"] == digest,
                "Snapshot bytes differ from the requested pin",
            )
    visual = case.get("visual", True)
    require(
        visual is True or visual is False,
        'Set "visual": false to compare properties only, or omit it',
    )
    if not visual:
        require(
            "regions" not in case and "visualAllowance" not in case,
            'A "visual": false case compares no image. Remove its regions and visualAllowance.',
        )
        # The engine compares the frame image only when the snapshot names a reference.
        return path, dict(snap, referenceSha256=None), digest
    sha = snap.get("referenceSha256")
    require(
        sha and fc.reference_ok(path.parent, sha),
        'A verified reference PNG is required. Recapture this frame with figma-frame-check, or set "visual": false to compare properties only.',
    )
    return path, snap, digest


def allowance(case):
    a = case.get("visualAllowance")
    if a is None:
        return 0, 0, None
    require(
        isinstance(a, dict)
        and set(a) == {"channel", "percent", "reason"}
        and isinstance(a["reason"], str)
        and a["reason"].strip(),
        "Document the reason for a visual allowance",
    )
    require(
        type(a["channel"]) is int
        and 0 <= a["channel"] < 255
        and type(a["percent"]) in (float, int)
        and 0 <= a["percent"] < 100,
        "Invalid visual allowance",
    )
    return a["channel"], a["percent"], a["reason"]


def route(value):
    require(
        isinstance(value, str)
        and value.startswith("/")
        and not value.startswith("//")
        and "\\" not in value
        and not urlsplit(value).netloc
        and not urlsplit(value).scheme,
        "Use a checkout-relative route beginning with a single /",
    )
    return value


def steps(page, actions):
    require(isinstance(actions, list), "Actions must be a list")
    for i, step in enumerate(actions, 1):
        try:
            op, sel = step["op"], step["selector"]
            loc = page.locator(sel)
            require(
                set(step)
                == (
                    {"op", "selector", "value"}
                    if op in ("fill", "press", "select")
                    else {"op", "selector"}
                ),
                "Invalid action fields",
            )
            if op == "click":
                loc.click()
            elif op == "hover":
                loc.hover()
            elif op == "fill":
                loc.fill(step["value"])
            elif op == "press":
                loc.press(step["value"])
            elif op == "select":
                loc.select_option(step["value"])
            elif op == "waitVisible":
                loc.wait_for(state="visible")
            else:
                raise ValueError("Unsupported action " + str(op))
        except Exception as exc:
            raise ValueError(
                f"Action {i} ({step.get('op', 'unknown')}) did not complete on its selector"
            ) from exc


def check_state(
    fc, browser, origin, check_server, case, base, root, work, item, timeout
):
    start = time.perf_counter()
    path, snap, digest = design(case, base, fc)
    channel, limit, reason = allowance(case)
    m = snap["map"]
    item.update(
        route=route(case["route"]),
        frame=m["frameId"],
        fileKey=m["fileKey"],
        version=snap["version"],
        capture=snap.get("observedAt") or snap["capturedAt"],
        snapshotSha256=digest,
        referenceSha256=snap["referenceSha256"],
        visual=case.get("visual", True),
        designSource=snap["source"],
        viewport=m["viewport"],
        expectedFacts=sum(len(t["fields"]) for t in m["targets"]),
        targets=m["targets"],
        colorScheme=case.get("colorScheme", "light"),
        reducedMotion=case.get("reducedMotion", "reduce"),
        actions=[
            {k: v for k, v in step.items() if k != "value"}
            for step in case.get("actions", [])
        ],
        allowance={"channel": channel, "percent": limit, "reason": reason},
        regions=case.get("regions", []),
        rejectTruncation=case.get("rejectTruncation", []),
    )
    sources = case.get("sources", {})
    require(
        isinstance(sources, dict) and set(sources) <= set(snap["values"]),
        "Source hints must name mapped Figma nodes",
    )
    for name in sources.values():
        require(
            isinstance(name, str)
            and (root / name).resolve().is_relative_to(root)
            and (root / name).is_file(),
            "Missing checkout source hint: " + str(name),
        )
    item["sources"] = sources
    if any(float(entry.rsplit("=", 1)[-1]) for entry in item["regions"]):
        require(reason, "Document nonzero region budgets in visualAllowance.reason")
    fc.checked_regions(snap, item["regions"])
    require(
        "settledOnLoad" not in case or case["settledOnLoad"] is True,
        "settledOnLoad must be true when explicitly supplied",
    )
    if (
        case.get("actions")
        or urlsplit(item["route"]).query
        or urlsplit(item["route"]).fragment
    ):
        require(
            case.get("ready") or case.get("settledOnLoad") is True,
            "Identify the post-action or URL-selected state with a ready selector. Use settledOnLoad only for content known to settle synchronously.",
        )
    item["ready"] = case.get("ready") or "document load and fonts"
    location = work / item["directory"]
    location.mkdir()
    video_scale = min(1, 1280 / max(m["viewport"].values()))
    context = browser.new_context(
        viewport=m["viewport"],
        device_scale_factor=1,
        color_scheme=case.get("colorScheme", "light"),
        reduced_motion=case.get("reducedMotion", "reduce"),
    )
    video_size = {
        k: max(2, 2 * round(v * video_scale / 2)) for k, v in m["viewport"].items()
    }
    recording = False
    context.set_default_timeout(timeout)
    page = None
    try:
        page = context.new_page()
        external = set()
        local_paths = set()
        missing_resources = set()

        def record_host(request):
            target = urlsplit(request.url)
            if (
                target.scheme in ("http", "https")
                and target.netloc != urlsplit(origin).netloc
            ):
                external.add(target.hostname)
            elif target.scheme == "http" and target.netloc == urlsplit(origin).netloc:
                local_paths.add(target.path)

        def record_failure(request, message):
            if request.resource_type in {"script", "stylesheet", "font"}:
                missing_resources.add(urlsplit(request.url).path + " (" + message + ")")

        page.on("request", record_host)
        page.on(
            "requestfailed",
            lambda req: record_failure(req, req.failure or "request failed"),
        )
        page.on(
            "response",
            lambda resp: (
                record_failure(resp.request, f"HTTP {resp.status}")
                if resp.status >= 400
                else None
            ),
        )
        check_server(local_paths)
        reply = page.goto(origin + item["route"], wait_until="load", timeout=timeout)
        require(
            reply and reply.ok,
            f"Application route returned HTTP {reply.status if reply else 'no response'}",
        )
        require(
            urlsplit(page.url).netloc == urlsplit(origin).netloc
            and urlsplit(page.url).scheme == "http",
            "Application redirected away from the selected checkout",
        )
        page.evaluate(
            "new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))"
        )
        if case.get("actions"):
            page.screenshot(path=location / "before-action.png")
        page.screencast.start(path=location / "browser.webm", size=video_size, fps=20)
        recording = True
        if case.get("actions"):
            page.wait_for_timeout(350)
        steps(page, case.get("actions", []))
        ready = case.get("ready")
        if ready:
            try:
                page.locator(ready).wait_for(state="visible")
            except Exception as exc:
                raise ValueError(
                    f"The ready selector {ready} did not become visible. Check the route and how this state is entered."
                ) from exc
        broken_images = page.evaluate(
            """async ({selector, timeout}) => {
                const root = document.querySelector(selector);
                const images = root ? [...root.querySelectorAll("img"), ...(root.matches("img") ? [root] : [])] : [];
                const visible = images.filter(img => img.getClientRects().length && img.currentSrc &&
                    (img.loading !== "lazy" || (img.getBoundingClientRect().top < innerHeight && img.getBoundingClientRect().bottom > 0)));
                const issues = [];
                const jobs = visible.map(async img => {
                    try { await img.decode(); } catch {
                        issues.push({path: new URL(img.currentSrc).pathname, alt: img.alt});
                    }
                });
                let timer;
                try {
                    await Promise.race([Promise.all([document.fonts.ready, ...jobs]), new Promise((_,reject) => {
                       timer=setTimeout(()=>reject(Error("Fonts or images did not settle")), timeout);
                    })]);
                } finally {clearTimeout(timer);}
                return issues;
            }""",
            {"selector": m["frameSelector"], "timeout": timeout},
        )
        # Finish the viewport recording before Chromium takes clipped element screenshots.
        page.wait_for_timeout(180)
        page.screencast.stop()
        recording = False
        expected = urlsplit(origin + route(case.get("finalRoute", case["route"])))
        # Static directory redirects append a slash while preserving the view and query.
        observed_url = urlsplit(page.url)
        if "finalRoute" not in case and observed_url == expected._replace(
            path=expected.path.rstrip("/") + "/"
        ):
            expected = observed_url
        item["finalRoute"] = (
            expected.path
            + ("?" + expected.query if expected.query else "")
            + ("#" + expected.fragment if expected.fragment else "")
        )
        require(
            observed_url == expected,
            "Browser finished on a different route or origin. Declare the intended finalRoute.",
        )
        check_server(local_paths)
        started = time.perf_counter()
        evidence = fc.check_page(
            page,
            snap,
            0,
            path.parent,
            channel,
            limit,
            evidence_dir=location,
            regions=item["regions"],
            reject_truncation=item["rejectTruncation"],
            full_details=True,
        )
        for issue in broken_images:
            evidence["differences"].append(
                {
                    "id": m["frameId"],
                    "field": "imageLoad",
                    "expected": "Visible image decoded",
                    "actual": "Could not decode "
                    + issue["path"]
                    + (" (" + issue["alt"] + ")" if issue["alt"] else ""),
                }
            )
        if broken_images:
            evidence["status"] = "mismatch"
            evidence["differenceCount"] += len(broken_images)
        item["compareMs"] = ms(started)
        item["result"] = evidence
        directory = Path(evidence.pop("evidenceDirectory"))
        for file in directory.iterdir():
            if file.name != "report.json":
                file.replace(location / file.name)
        shutil.rmtree(directory)
        if item["visual"] and (location / "actual.png").exists():
            require(
                hashlib.sha256((location / "reference.png").read_bytes()).hexdigest()
                == snap["referenceSha256"],
                "Reference changed during verification",
            )
            item["exact"] = changes(
                location / "reference.png",
                location / "actual.png",
                location / "exact-diff.png" if channel else None,
            )
        priority = [
            (node, area["box"])
            for node, area in (evidence.get("visual") or {}).get("regions", {}).items()
            if not area["passed"]
        ]
        item["zoom"] = zooms(location, item.get("exact", {}).get("areas", []), priority)
        item["state"] = "compared"
        require(
            evidence["differenceCount"] == len(evidence["differences"]),
            "Frame engine omitted detailed differences",
        )
        require(
            not item["visual"] or evidence.get("visual") is not None,
            "The target frame could not be captured and compared",
        )
        if evidence["status"] == "match":
            require(
                evidence["checkedFacts"] == item["expectedFacts"],
                "Some mapped properties were skipped",
            )
        page.wait_for_timeout(240)
        if evidence["status"] == "match":
            confirmed = fc.check_page(
                page,
                snap,
                0,
                path.parent,
                channel,
                limit,
                regions=item["regions"],
                reject_truncation=item["rejectTruncation"],
                full_details=True,
            )
            require(
                confirmed["status"] == "match"
                and confirmed["checkedFacts"] == evidence["checkedFacts"],
                "The state no longer matched at the confirmation sample. Set a state-specific ready selector and rerun.",
            )
        require(
            urlsplit(page.url) == expected, "Browser route changed during measurement"
        )
        check_server(local_paths)
        require(
            not missing_resources,
            "Restore the required page resources and rerun: "
            + ", ".join(sorted(missing_resources)),
        )
    finally:
        if recording:
            with contextlib.suppress(Exception):
                page.screencast.stop()
        if page and not (location / "actual.png").exists():
            with contextlib.suppress(Exception):
                page.screenshot(path=location / "last-page.png", timeout=2000)
        if page:
            item["externalHosts"] = sorted(h for h in external if h)
        context.close()
    video = location / "browser.webm"
    require(
        video.is_file() and video.stat().st_size > 0, "The runtime recording is missing"
    )
    item["elapsedMs"] = ms(start)


def publish(work, out):
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".figma-audit-", dir=out) as tmp:
        staging = Path(tmp) / "verified"
        shutil.copytree(work, staging)
        destination = out.resolve() / ("audit-" + uuid.uuid4().hex[:12])
        staging.rename(destination)
        return destination


def run(args):
    started = time.perf_counter()
    diagnostics = {}
    report = {
        "verdict": "FAIL",
        "requestedRepo": str(args.repo.resolve()),
        "requestedRef": args.ref,
        "cases": [],
        "errors": [],
        "startedAt": datetime.now(timezone.utc).isoformat(),
        "timing": {},
    }
    with tempfile.TemporaryDirectory(prefix="figma-audit-stage-") as temp:
        work = Path(temp)
        try:
            fc = engine(args.engine)
            manifest_bytes = args.manifest.read_bytes()
            report["manifestSha256"] = hashlib.sha256(manifest_bytes).hexdigest()
            manifest = json.loads(manifest_bytes)
            require(
                isinstance(manifest, dict)
                and set(manifest) == {"app", "cases"}
                and isinstance(manifest["cases"], list)
                and manifest["cases"],
                "Declare app and at least one case in the audit manifest",
            )
            for i, c in enumerate(manifest["cases"], 1):
                require(
                    isinstance(c, dict)
                    and isinstance(c.get("name"), str)
                    and c["name"].strip(),
                    "Each case needs a name",
                )
                report["cases"].append(
                    {
                        "name": c["name"],
                        "directory": f"state-{i:02d}",
                        "state": "unverified",
                    }
                )
            require(
                len(set(c["name"] for c in report["cases"])) == len(report["cases"]),
                "Case names must be unique",
            )
            require(0 < args.timeout <= 1800, "Invalid browser timeout")
            with (
                checkout(args.repo, args.ref) as selected,
                contextlib.ExitStack() as stack,
            ):
                before = identity(selected)
                report["checkout"] = before
                root = stack.enter_context(runtime_checkout(selected, manifest["app"]))
                if root != selected:
                    require(
                        identity(root) == before and identity(selected) == before,
                        "Could not reproduce all Git-visible files and edits from the selected checkout.",
                    )
                    report["sourceIsolation"] = (
                        "Copied the Git index and working files, including local edits, into a disposable checkout. Pre-existing ignored files were excluded."
                    )

                destination = prepare_output(root, manifest["app"])
                # Only a separate, wholly generated directory can contain pre-existing
                # untracked files that are allowed to be rewritten by a build.
                old_outputs = set()
                if (
                    destination
                    and destination != root
                    and not git(
                        root, "ls-files", "--", str(destination.relative_to(root))
                    )
                ):
                    old_outputs = {
                        n
                        for n in before["untrackedPaths"]
                        if (root / n).resolve().is_relative_to(destination)
                    }
                source_before = (
                    identity(root, exclude_new=old_outputs) if old_outputs else before
                )
                t = time.perf_counter()
                with (
                    launch(root, manifest["app"], diagnostics) as (
                        origin,
                        check_server,
                        binding,
                    ),
                    sync_playwright() as pw,
                ):
                    report["checkoutBinding"] = binding
                    ready_tree = identity(root)
                    source_tree = ready_tree
                    if "prepare" in manifest["app"] and (
                        ready_tree != before or old_outputs
                    ):
                        built = {
                            n
                            for n in ready_tree["untrackedPaths"]
                            if (n not in before["untrackedPaths"] or n in old_outputs)
                            and (root / n).resolve().is_relative_to(destination or root)
                        }
                        source_tree = identity(root, exclude_new=built)
                        report["generatedPaths"] = sorted(built)
                        report["builtTreeDigest"] = ready_tree["treeDigest"]
                    require(
                        source_tree == source_before,
                        "Preparation changed the checkout under review. Use a build that keeps source inputs intact.",
                    )
                    browser = pw.chromium.launch(executable_path=args.chromium)
                    report["browser"] = browser.version
                    report["timing"]["setupMs"] = ms(t)
                    for case, item in zip(manifest["cases"], report["cases"]):
                        t = time.perf_counter()
                        try:
                            check_state(
                                fc,
                                browser,
                                origin,
                                check_server,
                                case,
                                args.manifest.resolve().parent,
                                root,
                                work,
                                item,
                                int(args.timeout * 1000),
                            )
                        except Exception as exc:
                            item.update(
                                state="unverified",
                                error=error_text(exc),
                                elapsedMs=ms(t),
                            )
                    browser.close()
                require(
                    identity(root) == ready_tree
                    and (root == selected or identity(selected) == before),
                    "Checkout contents changed during verification. Rerun against a stable checkout.",
                )
        except Exception as exc:
            report["errors"].append(error_text(exc))
        incomplete = bool(report["errors"]) or any(
            c["state"] != "compared" for c in report["cases"]
        )
        if incomplete and diagnostics.get("runtimeLogTail"):
            report.update(diagnostics)
        mismatches = any(
            c.get("result", {}).get("status") == "mismatch" for c in report["cases"]
        )
        report["verdict"] = "FAIL" if incomplete or mismatches else "PASS"
        report["exitCode"] = 2 if incomplete else 1 if mismatches else 0
        report["timing"]["totalMs"] = ms(started)
        report["reason"] = summary(report)
        write_reports(work, report)
        try:
            dest = publish(work, args.out)
        except OSError as exc:
            report["verdict"], report["exitCode"] = "FAIL", 2
            report["errors"].append(
                "Cannot publish evidence in the requested directory. Select a writable --out path. "
                + error_text(exc)
            )
            report["reason"] = summary(report)
            write_reports(work, report)
            dest = publish(
                work, Path(tempfile.gettempdir()) / "figma-repo-audit-recovery"
            )
    print(report["verdict"], flush=True)
    print(report["reason"])
    if report["verdict"] == "FAIL":
        print("How to fix: " + report["fixes"][0])
    print(dest / "report.html")
    return report["exitCode"]


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument(
        "--repo",
        type=Path,
        required=True,
        help="checkout or worktree to audit, including its uncommitted edits",
    )
    p.add_argument(
        "--ref", help="audit this committed branch, tag or SHA in an isolated worktree"
    )
    p.add_argument("--manifest", type=Path, required=True, help="audit manifest JSON")
    p.add_argument(
        "--out",
        type=Path,
        default=Path(tempfile.gettempdir()) / "figma-repo-audits",
        help="each run writes a new audit-* report directory here (default: %(default)s)",
    )
    p.add_argument("--engine", type=Path, help="figma-frame-check directory or script")
    p.add_argument(
        "--chromium",
        default=shutil.which("chromium"),
        help="Chromium executable (default: chromium on PATH, else Playwright's)",
    )
    p.add_argument(
        "--timeout",
        type=float,
        default=15,
        help="seconds each browser step may take (default 15)",
    )
    sys.exit(run(p.parse_args()))
