"""Render the same verdict and evidence in Markdown, HTML and JSON."""

import base64
import html
import json

LABELS = {
    "x": "horizontal position",
    "y": "vertical position",
    "backgroundColor": "background color",
    "color": "text color",
    "borderRadius": "corner radius",
    "fontWeight": "font weight",
    "fontSize": "font size",
    "frameImage": "frame image",
    "regionImage": "region image",
    "imageLoad": "image asset",
    "textTruncation": "visible label",
    "paddingTop": "top padding",
    "paddingRight": "right padding",
    "paddingBottom": "bottom padding",
    "paddingLeft": "left padding",
}


def summary(r):
    states = r["cases"]
    completed = sum(c["state"] == "compared" for c in states)
    issues = sum(c.get("result", {}).get("differenceCount", 0) for c in states)
    facts = sum(c.get("result", {}).get("checkedFacts", 0) for c in states)
    states_label = "state" if completed == 1 else "states"
    unseen = [c["name"] for c in states if c.get("visual") is False]
    note = " Frame image not compared: " + ", ".join(unseen) + "." if unseen else ""
    if r["verdict"] == "PASS":
        different = sum(c.get("exact", {}).get("pixels", 0) for c in states)
        if not different and not unseen:
            return f"All {facts} properties and every frame pixel matched across {completed} declared {states_label}."
        text = f"All {facts} properties matched across {completed} declared {states_label}."
        if different:
            text += f" The images had {different:,} exact-pixel differences within the documented allowances."
        return text + note
    parts = []
    highlights = []
    for c in states:
        differences = list(findings(c))
        if differences:
            primary = next(
                (
                    d
                    for d in differences
                    if d["field"] not in ("frameImage", "regionImage")
                ),
                differences[0],
            )
            val = lambda v: show(v) if len(show(v)) <= 52 else show(v)[:49] + "…"
            highlights.append(
                f"{c['name']}: {primary['selector']} {LABELS.get(primary['field'], primary['field'])} expected {val(primary['expected'])}, observed {val(primary['actual'])}"
            )
    if issues:
        parts.append(
            f"{issues} measured {plural(issues, 'difference')}. "
            + ". ".join(highlights[:2])
            + "."
        )
    if r["errors"] or completed < len(states):
        first = (r["errors"] + [c["error"] for c in states if c.get("error")])[0]
        parts.append(
            f"Verification incomplete ({completed}/{len(states)} states). "
            + first.rstrip(".")
            + "."
        )
    return " ".join(parts) + note


def plural(n, word):
    return word if n == 1 else word + "s"


def show(x):
    if isinstance(x, str):
        return x
    return json.dumps(x, ensure_ascii=False)


def findings(c):
    selectors = {t["id"]: t["selector"] for t in c.get("targets", [])}
    for d in c.get("result", {}).get("differences", []):
        node = d["id"]
        field = d.get("field", "element lookup")
        loc = selectors.get(node, node)
        expected, actual = d.get("expected", ""), d.get("actual", d.get("error", ""))
        if field == "frameImage":
            vis = c["result"]["visual"]
            if "sizeMismatch" in vis:
                expected, actual = vis["sizeMismatch"]
                fix = (
                    f"Match the frame dimensions at {loc} before comparing its artwork."
                )
            else:
                expected = f"≤ {c['allowance']['percent']}% different"
                actual = f"{vis['changedPixels']:,} {plural(vis['changedPixels'], 'pixel')} ({vis['changedPercent']:.4f}%)"
                fix = "Open the highlighted areas and compare the visible artwork, type and spacing against the reference."
        elif field == "regionImage":
            region = c["result"]["visual"]["regions"][node]
            expected = f"≤ {region['maxDiffPercent']}% different"
            actual = f"{region['changedPercent']:.4f}% different"
            fix = f"Compare the artwork inside {loc} with its design crop at {region['box']}."
        elif field == "imageLoad":
            fix = "Restore the image asset or correct its URL and MIME type, then reload this state."
        elif field == "textTruncation":
            expected, actual = "Full label visible", "Visible text is truncated"
            fix = f"Give {loc} enough room to display the full label at this viewport."
        elif "error" in d:
            expected = "One visible mapped element"
            fix = (
                f"Check that {loc} identifies the intended visible layer in this state."
            )
        elif field in ("x", "y"):
            fix = f"Adjust the parent layout so {loc} starts at {expected} CSS px on the {field} axis."
        elif field == "text":
            fix = f"Restore the design copy in {loc}."
        else:
            unit = (
                " CSS px"
                if field in ("width", "height", "fontSize", "borderRadius")
                or field.startswith("padding")
                else ""
            )
            fix = f"Set {LABELS.get(field, field)} on {loc} to {show(expected)}{unit}."
        source = c.get("sources", {}).get(node)
        if source:
            fix += " Inspect " + source + "."
        yield dict(
            node=node,
            selector=loc,
            field=field,
            expected=expected,
            actual=actual,
            fix=fix,
        )


def esc(x):
    return html.escape(show(x), quote=True)


def md(x):
    return (
        html.escape(show(x))
        .replace("|", "&#124;")
        .replace("\n", "<br>")
        .replace("`", "&#96;")
    )


def facts(c):
    return f"{c.get('result', {}).get('checkedFacts', 0)}/{c.get('expectedFacts', '?')}"


def label(c):
    if c["state"] != "compared":
        return "Incomplete"
    if c["result"]["status"] != "match":
        return "Differences"
    if not c["visual"]:
        return "Properties match, image not compared"
    return "Within allowance" if c.get("exact", {}).get("pixels", 0) else "Exact match"


def pixels_changed(c):
    exact = c.get("exact", {})
    if c.get("visual") is False:
        return "not compared"
    if "sizeMismatch" in exact:
        sizes = ("×".join(map(str, dims)) for dims in exact["sizeMismatch"])
        return "Size mismatch " + " vs ".join(sizes)
    return exact.get("pixels", "unavailable")


def table(columns, rows, anchors=None):
    heads = "".join(f"<th>{esc(k)}</th>" for k in columns)
    body = []
    for i, row in enumerate(rows):
        cells = [esc(v) for v in row]
        if anchors:
            cells[0] = f'<a href="#{anchors[i]}">{cells[0]}</a>'
        body.append(
            "<tr>" + "".join("<td>" + value + "</td>" for value in cells) + "</tr>"
        )
    return (
        "<div class=scroll><table><thead><tr>"
        + heads
        + "</tr></thead><tbody>"
        + "".join(body)
        + "</tbody></table></div>"
    )


def data_url(path, mime):
    payload = base64.b64encode(path.read_bytes()).decode("ascii")
    return f"data:{mime};base64,{payload}"


def image_figure(path, caption):
    src = data_url(path, "image/png")
    label = esc(caption)
    return (
        f'<figure><details><summary><img loading=lazy src="{src}" alt="{label}">'
        f"</summary></details><figcaption>{label}</figcaption></figure>"
    )


def write_reports(folder, r):
    errors = r["errors"] + [c["error"] for c in r["cases"] if c.get("error")]
    fixes = []
    for err in errors:
        if "ERR_EMPTY_RESPONSE" in err or "Application route returned HTTP" in err:
            fixes.append(
                "Open the failing route from a fresh build of the selected checkout. Check that its generated files and route handler are available, then rerun."
            )
        else:
            fixes.append("Resolve the incomplete check and rerun. " + err)
    all_findings = []
    for c in r["cases"]:
        fs = list(findings(c))
        c["findings"] = fs
        all_findings.extend(fs)
    for d in sorted(all_findings, key=lambda row: row["field"] == "frameImage"):
        if d["fix"] not in fixes:
            fixes.append(d["fix"])
    r["fixes"] = fixes
    code = r["verdict"]
    reason = r["reason"]
    out = [f"# {code}", "", reason, ""]
    body = [f"<h1 class={code.lower()}>{code}</h1><p class=lead>{esc(reason)}</p>"]
    if fixes:
        out += (
            ["**How to fix:**", ""]
            + [f"{i}. {md(f)}" for i, f in enumerate(fixes[:3], 1)]
            + [""]
        )
        body += [
            "<h2>How to fix:</h2><ol>"
            + "".join(f"<li>{esc(f)}</li>" for f in fixes[:3])
            + "</ol>"
        ]
    tree = r.get("checkout", {})
    who = f"{tree.get('branch', 'unknown')} · {tree.get('commit', 'unknown')} · " + (
        "local edits included"
        if tree.get("dirty")
        else "clean"
        if tree
        else "unverified"
    )
    out += [
        "## Checkout",
        "",
        md(who),
        "",
        f"Requested checkout: {md(r['requestedRepo'])}. Requested ref: {md(r['requestedRef'] or 'working tree')}.",
        "",
        f"Fingerprint: {tree.get('treeDigest', 'unverified')}",
        "",
    ]
    body += [
        f"<h2>Checkout</h2><p class=mono>{esc(who)}</p><p>{esc(r['requestedRepo'])} · {esc(r['requestedRef'] or 'working tree')}<br>Fingerprint <code>{esc(tree.get('treeDigest', 'unverified'))}</code></p>"
    ]
    if r.get("manifestSha256"):
        out += ["Manifest SHA-256: " + r["manifestSha256"], ""]
        body += [
            "<p class=mono>Manifest SHA-256 · " + esc(r["manifestSha256"]) + "</p>"
        ]
    if r.get("sourceIsolation"):
        body += ["<p>" + esc(r["sourceIsolation"]) + "</p>"]
        out += [md(r["sourceIsolation"]), ""]
    if r.get("runtimeLogTail"):
        body += [
            "<details><summary>Application diagnostics</summary><pre>"
            + esc(r["runtimeLogTail"])
            + "</pre></details>"
        ]
        out += ["Application diagnostics", "", md(r["runtimeLogTail"]), ""]
    if r.get("generatedPaths"):
        desc = (
            "Generated paths: "
            + ", ".join(r["generatedPaths"])
            + ". Built checkout SHA-256: "
            + r["builtTreeDigest"]
        )
        body += [
            "<details><summary>Build outputs</summary><p class=mono>"
            + esc(desc)
            + "</p></details>"
        ]
        out += [md(desc), ""]
    if tree.get("changedPaths"):
        dirty = ", ".join(tree["changedPaths"])
        out += ["Changed paths: " + md(dirty), ""]
        body += [
            "<details><summary>Changed checkout paths</summary><p>"
            + esc(dirty)
            + "</p></details>"
        ]
    if r.get("checkoutBinding"):
        out += ["Runtime binding: " + md(r["checkoutBinding"]), ""]
        body += ["<p>Runtime binding · " + esc(r["checkoutBinding"]) + "</p>"]
    if r["errors"]:
        out += (
            ["## Incomplete checks", ""]
            + ["- " + md(err) for err in r["errors"]]
            + [""]
        )
        body += [
            "<h2>Incomplete checks</h2><ul>"
            + "".join(f"<li>{esc(err)}</li>" for err in r["errors"])
            + "</ul>"
        ]
    rows = [
        (
            c["name"],
            label(c),
            facts(c),
            pixels_changed(c),
            c.get("elapsedMs", "—"),
        )
        for c in r["cases"]
    ]
    headers = [
        "State",
        "Result",
        "Properties",
        "Pixels changed at exact tolerance",
        "Elapsed, ms",
    ]
    body += [
        "<h2>Coverage and timing</h2>",
        table(headers, rows, [c["directory"] for c in r["cases"]]),
    ]
    out += (
        [
            "## Coverage and timing",
            "",
            "| " + " | ".join(headers) + " |",
            "| --- | --- | ---: | ---: | ---: |",
        ]
        + ["| " + " | ".join(md(v) for v in row) + " |" for row in rows]
        + [""]
    )
    clock = f"Browser and application setup {r['timing'].get('setupMs', 'unavailable')} ms. Verification run {r['timing']['totalMs']} ms. Durations include evidence recording. Figma comparisons use pinned local snapshots."
    body += ["<p>" + esc(clock) + "</p>"]
    out += [clock, ""]
    for c in r["cases"]:
        relative = c["directory"]
        detail = [f"<section id={relative}><h2>{esc(c['name'])}</h2>"]
        out += [f"## {md(c['name'])}", ""]
        if "frame" in c:
            viewport = c["viewport"]
            pin = f"{c['route']} · {viewport['width']} × {viewport['height']} · {c['fileKey']} / {c['frame']} · {c['version'] or c['capture']}"
            pin += " · " + c["colorScheme"] + " · motion " + c["reducedMotion"]
            if c.get("finalRoute") and c["route"] != c["finalRoute"]:
                pin += " → " + c["finalRoute"]
            if c["actions"]:
                pin += " · " + " → ".join(
                    str(a.get("op", "?")) + " " + str(a.get("selector", "?"))
                    for a in c["actions"]
                )
            if c["visual"]:
                settings = f"Geometry tolerance 0 CSS px. Image channel tolerance {c['allowance']['channel']}, up to {c['allowance']['percent']}% changed."
            else:
                settings = "Geometry tolerance 0 CSS px. Frame image not compared."
            if c["allowance"]["reason"]:
                settings += " Allowance rationale: " + c["allowance"]["reason"]
            if c["regions"]:
                settings += " Region budgets: " + ", ".join(c["regions"]) + "."
            if c["rejectTruncation"]:
                settings += (
                    " Full text required: " + ", ".join(c["rejectTruncation"]) + "."
                )
            detail += [f"<p class=mono>{esc(pin)}</p><p>{esc(settings)}</p>"]
            out += [md(pin), "", md(settings), ""]
            detail += [
                "<details><summary>Design capture and measurement</summary><p class=mono>"
                + esc(c["designSource"])
                + " · "
                + esc(c["capture"])
                + "<br>Snapshot "
                + esc(c["snapshotSha256"])
                + "<br>Reference "
                + esc(c["referenceSha256"] or "not compared")
                + "</p><p>Ready condition · "
                + esc(c.get("ready", "unverified"))
                + "<br>Frame verification · "
                + esc(c.get("compareMs", "unavailable"))
                + " ms</p></details>"
            ]
        if c.get("externalHosts"):
            text = (
                "External resources loaded from " + ", ".join(c["externalHosts"]) + "."
            )
            detail += ["<p>" + esc(text) + "</p>"]
            out += [md(text), ""]
        if "error" in c:
            detail += ["<p><strong>Incomplete.</strong> " + esc(c["error"]) + "</p>"]
            out += ["Incomplete. " + md(c["error"]), ""]
        cols = [
            "Figma layer / selector",
            "Detail",
            "Design",
            "Implementation",
            "How to fix",
        ]
        details = [
            (
                f"{d['node']} · {d['selector']}",
                LABELS.get(d["field"], d["field"]),
                d["expected"],
                d["actual"],
                d["fix"],
            )
            for d in c.get("findings", [])
        ]
        if details:
            grid = table(cols, details)
            detail += [
                f"<details><summary>All {len(details)} findings and fixes</summary>"
                + grid
                + "</details>"
                if len(details) > 8
                else grid
            ]
            out += (
                ["| " + " | ".join(cols) + " |", "| --- | --- | --- | --- | --- |"]
                + ["| " + " | ".join(md(x) for x in row) + " |" for row in details]
                + [""]
            )
        imgs = []
        for img, caption in (
            ("reference.png", "Figma reference"),
            ("actual.png", "Rendered checkout"),
            ("diff.png", "Pixels over channel tolerance"),
            ("exact-diff.png", "All changed pixels"),
            ("before-action.png", "Viewport before interaction"),
            ("last-page.png", "Last browser view"),
        ):
            if (folder / relative / img).is_file():
                rel = f"{relative}/{img}"
                imgs.append(image_figure(folder / rel, caption))
                out.append(f"[{caption}]({rel})")
        if imgs:
            detail += ["<div class=gallery>" + "".join(imgs) + "</div>"]
        if c.get("zoom"):
            detail += [
                "<h3>Changed detail at higher magnification</h3><p>Reference, implementation and exact difference mask, from left to right.</p><div class=gallery>"
            ]
            for z in c["zoom"]:
                rel = relative + "/" + z["file"]
                caption = (
                    (f"Layer {z['node']} · " if "node" in z else "")
                    + f"{z['pixels']} changed {plural(z['pixels'], 'pixel')} · frame bounds {z['box']}"
                )
                detail.append(image_figure(folder / rel, caption))
                out.append(f"[{md(caption)}]({rel})")
            detail += ["</div>"]
        if (folder / relative / "browser.webm").is_file():
            rel = f"{relative}/browser.webm"
            src = data_url(folder / rel, "video/webm")
            detail += [
                f'<details><summary>Browser recording</summary><video controls preload=metadata src="{src}"></video></details>'
            ]
            out += [f"[Browser recording]({rel})"]
        areas = c.get("exact", {}).get("areas", [])
        if areas:
            rows = [(a["box"], a["pixels"]) for a in areas]
            detail += [
                f"<details><summary>{len(areas)} changed {plural(len(areas), 'area')} at exact tolerance</summary>",
                table(
                    ["Left, top, right, bottom (frame pixels)", "Changed pixels"], rows
                ),
                "</details>",
            ]
            out += [
                "",
                f"{len(areas)} changed {plural(len(areas), 'area')}, in frame pixels.",
                "",
                "| Left, top, right, bottom | Changed pixels |",
                "| --- | ---: |",
            ] + [f"| {md(box)} | {n} |" for box, n in rows]
        body += detail + ["</section>"]
        out += [""]
    (folder / "report.md").write_text("\n".join(out) + "\n", encoding="utf-8")
    (folder / "report.json").write_text(
        json.dumps(r, ensure_ascii=False, indent=2, allow_nan=False) + "\n",
        encoding="utf-8",
    )
    json_url = data_url(folder / "report.json", "application/json")
    md_url = data_url(folder / "report.md", "text/markdown")
    body.append(
        f'<footer><a download="report.json" href="{json_url}">Machine-readable evidence</a> · '
        f'<a download="report.md" href="{md_url}">Markdown report</a></footer>'
    )
    css = """*{box-sizing:border-box}body{margin:0 auto;max-width:1260px;padding:36px clamp(16px,4vw,56px);font:16px/1.5 system-ui,sans-serif;color:#202c37;background:#fafbf9}h1{font-size:clamp(44px,7vw,76px);margin:0;line-height:1.03}h2{font-size:22px;margin:22px 0 6px}.fail{color:#a12c24}.pass{color:#116342}.lead{font-size:20px;margin:.5em 0}.mono,code{font-family:ui-monospace,monospace;overflow-wrap:anywhere}.scroll{overflow-x:auto}table{width:100%;border-collapse:collapse;font-size:14px;background:white;margin:8px 0}td,th{text-align:left;vertical-align:top;padding:8px;border-bottom:1px solid #cbd6d7;overflow-wrap:anywhere}th{background:#edf2f0}section{border-top:2px solid #cbd6d7;margin-top:27px}.gallery{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(215px,100%),1fr));gap:12px;margin:18px 0}figure{margin:0}figure img{width:100%;height:200px;object-fit:contain;object-position:top left;background:#f1f2f2;border:1px solid #d6dfdf}figcaption{font-size:14px}video{max-width:100%;max-height:520px}summary{cursor:pointer;font-weight:600}details{margin:12px 0}footer{margin-top:28px}a{color:#145174}"""
    css += (
        "figure details{margin:0}"
        "figure summary{display:block;cursor:zoom-in}"
        "figure:has(details[open]){grid-column:1/-1;overflow:auto}"
        "figure details[open] summary{cursor:zoom-out}"
        "figure details[open] img{width:auto;height:auto}"
    )
    (folder / "report.html").write_text(
        '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'
        + code
        + " · Figma implementation audit</title><style>"
        + css
        + "</style><main>"
        + "".join(body)
        + "</main></html>",
        encoding="utf-8",
    )
