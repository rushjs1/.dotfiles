#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["playwright==1.65.3", "pillow==13.0.0"]
# ///
"""Capture scoped Figma facts and verify them against a rendered browser frame."""
import argparse
import base64
import hashlib
import io
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
PIXELS = {"x", "y", "width", "height", "fontSize", "borderRadius",
          "paddingTop", "paddingRight", "paddingBottom", "paddingLeft"}
COLORS = {"backgroundColor", "color"}
FIELDS = PIXELS | COLORS | {"text", "fontWeight"}
SCHEMA = 1
LIMIT = 32 * 1024 * 1024
# Snapshots live outside the repository so every branch and worktree reuses them.
CACHE = Path(os.environ.get("FIGMA_FRAME_CACHE") or Path.home() / ".cache/figma-frame-check")


def need(condition, message):
    if not condition:
        raise ValueError(message)


def number(value):
    return type(value) in (float, int) and math.isfinite(value)


def read_json(path):
    return json.loads(Path(path).read_bytes())


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"),
                                      allow_nan=False).encode()).hexdigest()


def save(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)


def mapping(m):
    need(isinstance(m, dict), "expected a mapping object")
    missing = [k for k in ("fileKey", "frameId", "frameSelector", "viewport", "targets") if k not in m]
    need(not missing, "map is missing " + ", ".join(missing))
    need(isinstance(m["fileKey"], str) and re.fullmatch(r"[a-zA-Z0-9]+", m["fileKey"]),
         "fileKey must be the Figma file or branch key")
    need(isinstance(m["frameSelector"], str) and m["frameSelector"].strip(), "missing frameSelector")
    vp = m["viewport"]
    need(isinstance(vp, dict) and all(type(vp.get(k)) is int and 0 < vp[k] <= 10000 for k in ("width", "height")),
         "viewport must have a positive CSS width and height (maximum 10000)")
    targets = m["targets"]
    need(isinstance(targets, list) and 1 <= len(targets) <= 40,
         "map 1–40 targets; split a busier frame across several maps")
    need(all(isinstance(t, dict) and {"id", "selector", "fields"} <= t.keys() for t in targets),
         "each target needs id, selector and fields")
    ancestors = m.get("ancestorIds", [])
    need(isinstance(ancestors, list), "ancestorIds must be a list of intermediate Figma layer IDs")
    target_ids = set()
    for node_id in ids(m):
        need(isinstance(node_id, str) and re.fullmatch(r"I?\d+:\d+(?:;I?\d+:\d+)*", node_id),
             f"invalid node ID {node_id!r}; use colon notation")
    for t in targets:
        need(t["id"] not in target_ids, "duplicate target ID")
        target_ids.add(t["id"])
        need(isinstance(t["selector"], str) and t["selector"].strip(), "missing CSS selector")
        f = t["fields"]
        need(isinstance(f, list) and f and len(set(f)) == len(f) and set(f) <= FIELDS,
             f"invalid fields for {t['id']}: {f}; choose from {', '.join(sorted(FIELDS))}")
    return m


def parse_url(url):
    """Return (fileKey, nodeId) from a Figma link. A branch link yields the branch key."""
    url = url.strip()
    parts = urllib.parse.urlsplit(url if "://" in url else "https://" + url)
    path = re.fullmatch(r"/(?:design|file|proto)/([A-Za-z0-9]+)(?:/branch/([A-Za-z0-9]+))?(?:/.*)?", parts.path)
    need(parts.hostname in ("figma.com", "www.figma.com") and path,
         "expected a figma.com/design/<fileKey>/... link")
    node = urllib.parse.parse_qs(parts.query).get("node-id", [""])[0]
    need(node, "the link has no node-id; in Figma, right-click the frame and choose Copy link to selection")
    # Links write node IDs as 12-345; the API uses 12:345.
    return path[2] or path[1], node.replace("-", ":")


def init(args):
    key, frame = parse_url(args.url)
    width, _, height = args.viewport.lower().partition("x")
    need(width.isdigit() and height.isdigit(), "use --viewport WIDTHxHEIGHT, e.g. 1440x900")
    m = mapping({"fileKey": key, "frameId": frame, "frameSelector": args.selector,
                 "viewport": {"width": int(width), "height": int(height)},
                 "targets": [{"id": frame, "selector": args.selector, "fields": ["width", "height"]}]})
    folder = args.dir or CACHE / key / re.sub(r"[:;]", "-", frame)
    path = folder / "map.json"
    created = not path.exists()
    report = {"dir": str(folder), "map": str(path), "created": created, "fileKey": key, "frameId": frame,
              "snapshot": str(folder / "spec.json"), "snapshotExists": False, "ready": False, "figmaCalls": 0}
    if created:
        save(path, json.dumps(m, indent=2).encode())
    else:
        # Keep the agent's edited targets, but only for the frame this link names.
        old = read_json(path)
        need(isinstance(old, dict) and (old.get("fileKey"), old.get("frameId")) == (key, frame),
             f"{path} belongs to another frame; choose a different --dir")
        kept = [k for k in ("frameSelector", "viewport") if old.get(k) != m[k]]
        if kept:
            report["keptFromExistingMap"] = kept
    try:
        s = load_snapshot(folder / "spec.json")
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError):
        return report
    # A snapshot only answers for the targets it was captured with.
    sha = s.get("referenceSha256")
    matches = s["map"] == read_json(path)
    image_ok = not sha or reference_ok(folder, sha)
    # ready: verify can run from this snapshot without another Figma read.
    report.update(snapshotExists=True, snapshotMatchesMap=matches, ready=matches and image_ok,
                  version=s["version"], capturedAt=s.get("observedAt") or s["capturedAt"],
                  hasReferencePng=bool(sha) and image_ok)
    return report


def ids(m):
    return list(dict.fromkeys([m["frameId"], *m.get("ancestorIds", []), *(t["id"] for t in m["targets"])]))


def validate_values(m, values):
    need(isinstance(values, dict) and set(values) == {t["id"] for t in m["targets"]},
         "captured target IDs differ from the map")
    for t in m["targets"]:
        row = values[t["id"]]
        need(isinstance(row, dict) and set(row) == set(t["fields"]), f"incomplete facts for {t['id']}")
        for k, v in row.items():
            ok = number(v) if k in PIXELS or k == "fontWeight" else isinstance(v, str)
            if ok and k in COLORS:
                ok = re.fullmatch(r"#[0-9a-f]{6}", v)
            need(ok, f"unsupported or missing {k} for {t['id']}")


def solid(node, k):
    need((k == "color") == (node["type"] == "TEXT"), f"{k} does not apply to this layer type")
    paints = [p for p in node["fills"] if p.get("visible", True)]
    need(len(paints) == 1 and paints[0]["type"] == "SOLID" and paints[0].get("opacity", 1) == 1,
         "only one opaque solid paint is supported")
    color = paints[0]["color"]
    need(color.get("a", 1) == 1 and all(number(color[c]) and 0 <= color[c] <= 1 for c in "rgb"),
         "expected opaque sRGB paint")
    return "#" + "".join(f"{math.floor(color[c] * 255 + 0.5):02x}" for c in "rgb")


def rest_field(k, n, origin):
    if k in ("x", "y"):
        return n["absoluteBoundingBox"][k] - origin[k]
    if k in ("width", "height"):
        return n["absoluteBoundingBox"][k]
    if k == "text":
        case = n.get("style", {}).get("textCase", "ORIGINAL")
        need(not any(n.get("characterStyleOverrides", [])) and case in {"ORIGINAL", "UPPER", "LOWER"},
             "mixed or unsupported text case needs visual review")
        text = n["characters"]
        return text.upper() if case == "UPPER" else text.lower() if case == "LOWER" else text
    if k in ("fontSize", "fontWeight") or (k == "color" and n["type"] == "TEXT"):
        need(not any(n.get("characterStyleOverrides", [])), "mixed character styles need a visual check")
    if k in COLORS:
        return solid(n, k)
    if k in ("fontSize", "fontWeight"):
        return n["style"][k]
    if k == "borderRadius":
        radii = n.get("rectangleCornerRadii")
        if radii is not None:
            need(len(radii) == 4 and len(set(radii)) == 1, "nonuniform corner radii")
            return radii[0]
        need(n["type"] in {"FRAME", "RECTANGLE", "COMPONENT", "INSTANCE", "COMPONENT_SET"},
             "corner radius unsupported for this layer")
        return n.get("cornerRadius", 0)
    need(n.get("layoutMode") in {"HORIZONTAL", "VERTICAL", "GRID"}, "padding requires auto layout")
    return n.get(k, 0)


def from_rest(m, payload):
    version = payload.get("version")
    need(isinstance(version, str) and version, "Figma response has no version")
    docs = {}
    for i in ids(m):
        entry = payload["nodes"].get(i)
        need(isinstance(entry, dict) and isinstance(entry.get("document"), dict), f"missing Figma node {i}")
        n = entry["document"]
        need(n["id"] == i and n.get("visible", True), f"missing or hidden Figma node {i}")
        docs[i] = n
    frame_id = m["frameId"]
    origin = docs[frame_id]["absoluteBoundingBox"]
    # Every edge in the path must be visible in the batched depth-1 results.
    opaque = {}
    pending = [(frame_id, True)]
    while pending:
        node_id, parent_opaque = pending.pop()
        if node_id in opaque:
            continue
        node = docs[node_id]
        need(node.get("opacity", 1) > 0, f"transparent Figma layer {node_id}")
        opaque[node_id] = parent_opaque and node.get("opacity", 1) == 1
        pending.extend((child["id"], opaque[node_id]) for child in node.get("children", [])
                       if child["id"] in docs)
    values = {}
    for t in m["targets"]:
        need(t["id"] in opaque, f"no path from frame to {t['id']}; check the frame and include intermediate ancestorIds")
        need(opaque[t["id"]] or not COLORS.intersection(t["fields"]), f"translucent Figma paint path to {t['id']}")
        try:
            values[t["id"]] = {k: rest_field(k, docs[t["id"]], origin) for k in t["fields"]}
        except (KeyError, TypeError, ValueError) as exc:
            raise ValueError(f"cannot capture {t['id']}: {exc}") from exc
    validate_values(m, values)
    return values


def figma_json(path, query=None):
    token = os.getenv("FIGMA_TOKEN")
    need(token, "REST sync requires FIGMA_TOKEN (a Figma personal access token)")
    url = "https://api.figma.com/v1/" + path
    if query:
        url += "?" + urllib.parse.urlencode(query)
    req = urllib.request.Request(url, headers={"Accept": "application/json"})
    req.add_unredirected_header("X-Figma-Token", token)
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            raw = response.read(LIMIT + 1)
        need(len(raw) <= LIMIT, "scoped response exceeded 32 MiB; split the map")
        return json.loads(raw), len(raw)
    except urllib.error.HTTPError as exc:
        delay = exc.headers.get("Retry-After")
        exc.close()
        raise ValueError(f"Figma HTTP {exc.code}" + (f"; Retry-After {delay}" if delay else "")) from exc


def fetch(m, suffix, query=None):
    return figma_json("files/" + m["fileKey"] + suffix, query)


def render_frame(m, version):
    frame_id = m["frameId"]
    data, size = figma_json("images/" + m["fileKey"], {
        "ids": frame_id, "version": version, "format": "png", "scale": 1,
        "use_absolute_bounds": "true",
    })
    need(isinstance(data.get("images"), dict), "Figma render failed: " + str(data.get("err") or "no image map")[:250])
    url = data["images"].get(frame_id)
    need(isinstance(url, str) and urllib.parse.urlsplit(url).scheme == "https", "Figma returned no frame PNG")
    # The asset URL is signed. Only the Figma API receives the token.
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            raw = response.read(LIMIT + 1)
    except OSError as exc:
        raise ValueError("could not download the Figma frame PNG") from exc
    need(len(raw) <= LIMIT and raw.startswith(b"\x89PNG\r\n\x1a\n"), "invalid or oversized Figma frame PNG")
    return raw, size


def make_snapshot(m, values, source, version, reference=None):
    validate_values(m, values)
    return {"schema": SCHEMA, "map": m, "source": source, "version": version,
            "capturedAt": datetime.now(timezone.utc).isoformat(), "values": values,
            "referenceSha256": reference}


def load_snapshot(path):
    return validate_snapshot(read_json(path))


def validate_snapshot(s):
    need(s["schema"] == SCHEMA, "unsupported snapshot schema")
    validate_values(mapping(s["map"]), s["values"])
    need(s.get("source") in {"rest", "mcp-read", "mcp-outline", "fig-export", "rest-fixture"}, "unknown snapshot source")
    if s["source"] in {"rest", "fig-export", "rest-fixture"}:
        need(isinstance(s["version"], str) and s["version"], "missing REST version")
    if s.get("referenceSha256") is not None:
        need(re.fullmatch("[a-f0-9]{64}", s["referenceSha256"]), "invalid reference digest")
    return s


def png_size(raw):
    from PIL import Image
    need(len(raw) <= LIMIT, "PNG exceeds 32 MiB")
    with Image.open(io.BytesIO(raw)) as im:
        need(im.format == "PNG" and im.width * im.height <= 32_000_000, "expected a PNG up to 32 megapixels")
        size = im.size
        im.verify()
    with Image.open(io.BytesIO(raw)) as im:
        im.load()
    return size


def capture_report(snapshot, out, calls, size, asset_bytes=0, reused=False):
    return {"source": snapshot["source"], "version": snapshot["version"], "reused": reused,
            "facts": sum(map(len, snapshot["values"].values())), "figmaCallsByCLI": calls,
            "responseBytesByCLI": size, "downloadedPngBytes": asset_bytes, "snapshot": str(out)}


def export_version(path):
    with path.open("rb") as stream:
        before = os.fstat(stream.fileno())
        version = "sha256:" + hashlib.file_digest(stream, "sha256").hexdigest()
        after = path.stat()
    need(os.path.samestat(before, after) and before.st_size == after.st_size
         and before.st_ctime_ns == after.st_ctime_ns, "local design export changed while hashing")
    return version


def capture(args):
    m = mapping(read_json(args.map))
    observed_at = None
    ref = None
    image_size = None
    if args.reference:
        need(Path(args.reference).stat().st_size <= LIMIT, "PNG exceeds 32 MiB")
        raw = Path(args.reference).read_bytes()
        image_size = png_size(raw)
        ref = hashlib.sha256(raw).hexdigest()
    render = getattr(args, "render", False)
    asset_bytes = 0
    calls = 0
    size = 0
    version = None
    old = None
    if args.out.exists():
        try:
            old = load_snapshot(args.out)
        except (ValueError, KeyError, IndexError, TypeError, AttributeError):
            pass  # A successful new capture can replace an unreadable prior snapshot.
    needs_image = old and old.get("referenceSha256") and not (ref or render)
    missing_image = "existing snapshot has a visual reference; supply its current PNG or choose a separate output"
    if not getattr(args, "if_current", False):
        need(not needs_image, missing_image)
    if args.command == "sync":
        version = args.version
        if args.if_current:
            meta, count = fetch(m, "/meta")
            calls, size = 1, count
            current = meta["file"]["version"]
            need(isinstance(current, str) and current, "metadata has no version")
            if old:
                if (old["source"] == "rest" and old["map"] == m and old["version"] == current
                        and (not render or old.get("referenceSource") == "figma-rest-render")
                        and (not ref or old.get("referenceSha256") == ref)
                        and (not old.get("referenceSha256") or reference_ok(args.out.parent, old["referenceSha256"]))):
                    return capture_report(old, args.out, calls, size, reused=True)
            need(not needs_image, missing_image)
            version = current
        query = {"ids": ",".join(ids(m)), "depth": 1}
        if version:
            query["version"] = version
        payload, count = fetch(m, "/nodes", query)
        size += count
        calls += 1
        need(not version or version == payload.get("version"), "scoped response version mismatch")
        version = payload.get("version")
        values, source = from_rest(m, payload), "rest"
        frame_size = payload["nodes"][m["frameId"]]["document"]["absoluteBoundingBox"]
        if render:
            raw, count = render_frame(m, version)
            calls += 1
            size += count
            asset_bytes = len(raw)
            image_size = png_size(raw)
            ref = hashlib.sha256(raw).hexdigest()
    elif args.command in {"from-fig", "import-mcp"}:
        if args.command == "from-fig":
            version = export_version(args.fig)
            if (getattr(args, "if_current", False) and old and old["source"] == "fig-export"
                    and old.get("sourcePage") == args.page and old["map"] == m and old["version"] == version
                    and (not render or old.get("referenceSource") == "local-export-render")
                    and (not ref or ref == old.get("referenceSha256"))
                    and (not old.get("referenceSha256") or reference_ok(args.out.parent, old["referenceSha256"]))):
                return capture_report(old, args.out, 0, 0, reused=True)
            need(not needs_image, missing_image)
            run = subprocess.run([args.openpencil, "eval", str(args.fig.resolve()), "--page", args.page,
                                  "--stdin", "--json"], input=mcp_script(m, args.page, render=render), capture_output=True,
                                 text=True, timeout=120)
            need(run.returncode == 0, "OpenPencil could not read this page: " + run.stderr[:450])
            need(version == export_version(args.fig), "local design export changed during capture")
            data = json.loads(run.stdout)
            if render:
                raw = base64.b64decode(data.pop("referencePng"), validate=True)
                image_size = png_size(raw)
                ref = hashlib.sha256(raw).hexdigest()
        else:
            data = read_json(args.input)
        need(data["request"] == digest(m), "MCP result came from a different mapping")
        need(data.get("fileKey") in (None, m["fileKey"]), "MCP returned a different file key")
        values = data["values"]
        frame_size = data.get("frameSize") or values.get(m["frameId"], {})
        if args.command == "import-mcp" and data.get("observedAt"):
            observed_at = datetime.fromisoformat(data["observedAt"])
            need(observed_at.tzinfo is not None, "MCP source time must include a timezone")
            observed_at = observed_at.astimezone(timezone.utc).isoformat()
        source = "fig-export" if args.command == "from-fig" else "mcp-read"
    else:
        frame = outline_frame(Path(args.input).read_text(encoding="utf-8", errors="replace"), m["frameId"])
        outline = {}
        pending = [frame]
        while pending:
            element = pending.pop()
            if element.get("hidden") == "true" or element.get("visible") == "false":
                continue
            if element.get("id"):
                outline[element.get("id")] = element
            pending.extend(element)
        frame_size = frame.attrib
        values = {}
        for t in m["targets"]:
            need(set(t["fields"]) <= {"width", "height"}, "outline supports width and height only")
            node = outline.get(t["id"])
            need(node is not None, f"missing or hidden outline layer {t['id']}")
            values[t["id"]] = {k: float(node.attrib[k]) for k in t["fields"]}
        source = "mcp-outline"
    if old and ref and not render and source in {"rest", "fig-export"} and old.get("referenceSha256") == ref:
        old_identity = (old["source"], old["version"], old["map"]["fileKey"], old["map"]["frameId"])
        identity = (source, version, m["fileKey"], m["frameId"])
        need(old_identity == identity and (not old.get("sourcePage") or old["sourcePage"] == getattr(args, "page", None)),
             "supplied PNG is identical to the previous design baseline; use --render to establish its current revision")
    if image_size:
        for dim, pixels in zip(("width","height"), image_size):
            need(dim in frame_size, "recapture frame dimensions before attaching an image")
            design = float(frame_size[dim])
            need(pixels in (math.floor(design), math.ceil(design)),
                 f"reference {dim} is {pixels}px; expected a 1x image of the {design}px frame")
    snapshot = make_snapshot(m, values, source, version, ref)
    if args.command == "from-fig":
        snapshot["sourcePage"] = args.page
    if observed_at:
        snapshot["observedAt"] = observed_at
    if ref:
        snapshot["referenceSource"] = "provided"
        if render:
            snapshot["referenceSource"] = "figma-rest-render" if source == "rest" else "local-export-render"
        save(args.out.parent / (ref + ".png"), raw)
    save(args.out, json.dumps(snapshot, ensure_ascii=False, indent=2, allow_nan=False).encode())
    return capture_report(snapshot, args.out, calls, size, asset_bytes)


# One XML start or end tag. Quoted attribute values may contain ">", as layer names often do.
TAG = re.compile(r"""<(/?)([A-Za-z][\w:.-]*)(?:\s+[^\s=/>]+\s*=\s*(?:"[^"]*"|'[^']*'))*\s*(/?)>""")


def outline_frame(text, frame_id):
    """Return the mapped frame from a get_metadata reply, ignoring prose and other layers around it."""
    def attr(tag, name):
        found = re.search(r"\s" + name + r"""\s*=\s*("[^"]*"|'[^']*')""", tag)
        return found and found[1][1:-1]

    ancestors = []
    for tag in TAG.finditer(text):
        if tag[1]:
            if ancestors:
                ancestors.pop()
            continue
        if attr(tag[0], "id") == frame_id:
            need(not any(attr(a, "hidden") == "true" or attr(a, "visible") == "false" for a in ancestors),
                 f"frame {frame_id} is inside a hidden layer")
            depth = 0
            for t in TAG.finditer(text, tag.start()):
                if not t[3]:
                    depth += -1 if t[1] else 1
                if depth == 0:
                    return ET.fromstring(text[tag.start():t.end()])
            raise ValueError("the XML outline is incomplete")
        if not tag[3]:
            ancestors.append(tag[0])
    raise ValueError(f"outline does not contain frame {frame_id}")


def reference_ok(folder, sha):
    path = folder / (sha + ".png")
    return path.exists() and hashlib.sha256(path.read_bytes()).hexdigest() == sha


def visual_diff(reference, actual, channel_tolerance, diff_path=None, *, regions=None):
    from PIL import Image, ImageChops
    with Image.open(reference) as a, Image.open(io.BytesIO(actual)) as b:
        if a.size != b.size:
            return {"sizeMismatch": [a.size, b.size]}
        # Composite both images onto white so transparent RGB values have no effect.
        def composite(im):
            rgba = im.convert("RGBA")
            base = Image.new("RGBA", im.size, "white")
            return Image.alpha_composite(base, rgba).convert("RGB")
        channels = ImageChops.difference(composite(a), composite(b)).split()
        maximum = ImageChops.lighter(ImageChops.lighter(channels[0], channels[1]), channels[2])
        mask = maximum.point(lambda v: 255 if v > channel_tolerance else 0)
        pixels = mask.histogram()[255]
        if diff_path is not None:
            overlay = composite(b).convert("L").convert("RGB")
            overlay.paste((240, 35, 95), (0, 0, *overlay.size), mask)
            buf = io.BytesIO()
            overlay.save(buf, format="PNG")
            save(diff_path, buf.getvalue())
        result = {"changedPixels": pixels, "changedPercent": 100 * pixels / (a.width * a.height),
                  "diffBox": mask.getbbox()}
        if regions:
            result["regions"] = {}
            for node, (box, limit) in regions.items():
                x1, y1, x2, y2 = box
                need(-1 < x1 < x2 < a.width + 1 and -1 < y1 < y2 < a.height + 1,
                     f"visual region {node} falls outside the reference frame")
                box = [max(0, math.floor(x1)), max(0, math.floor(y1)),
                       min(a.width, math.ceil(x2)), min(a.height, math.ceil(y2))]
                need(box[0] < box[2] and box[1] < box[3], f"visual region {node} has no visible pixels")
                local = mask.crop(box)
                count = local.histogram()[255]
                percent = 100 * count / (local.width * local.height)
                result["regions"][node] = {"box": box, "changedPixels": count, "changedPercent": percent,
                                           "maxDiffPercent": limit, "passed": percent <= limit}
        return result


def checked_regions(snapshot, requested):
    regions = {}
    for entry in requested:
        node, sep, raw = entry.partition("=")
        need(sep and raw and node not in regions, "use one --region NODE_ID=PERCENT per region")
        limit = float(raw)
        need(0 <= limit <= 100, "region percentage must be between 0 and 100")
        row = snapshot["values"].get(node, {})
        need(all(k in row for k in ("x", "y", "width", "height")),
             f"map x, y, width and height for visual region {node}")
        x, y = row["x"], row["y"]
        need(row["width"] > 0 and row["height"] > 0, "visual region must have positive area")
        box = [x, y, x + row["width"], y + row["height"]]
        regions[node] = (box, limit)
    return regions


def check_page(page, snapshot, tolerance, folder, channel_tolerance=0, max_diff_percent=0, *,
               evidence_dir=None, regions=(), reject_truncation=(), full_details=False):
    validate_snapshot(snapshot)
    need(number(tolerance) and tolerance >= 0, "invalid pixel tolerance")
    need(type(channel_tolerance) is int and 0 <= channel_tolerance <= 255
         and number(max_diff_percent) and 0 <= max_diff_percent <= 100, "invalid image threshold")
    m = snapshot["map"]
    viewport = page.evaluate("() => ({width: innerWidth, height: innerHeight, dpr: devicePixelRatio})")
    need(all(viewport[k] == m["viewport"][k] for k in ("width", "height")) and viewport["dpr"] == 1,
         f"browser viewport or DPR differs from snapshot: {viewport}")
    text_targets = {t["id"] for t in m["targets"] if "text" in t["fields"]}
    need(set(reject_truncation) <= text_targets, "map the text field for each --reject-truncation target")
    observed = page.evaluate((HERE / "observe.js").read_text(), dict(m, truncationChecks=list(reject_truncation)))
    differences = []
    checks = 0
    for t in m["targets"]:
        actual = observed[t["id"]]
        if "error" in actual:
            differences.append({"id": t["id"], "selector": t["selector"], "error": actual["error"]})
            continue
        if actual.get("truncated"):
            differences.append({"id": t["id"], "field": "textTruncation"})
        for k, expected in snapshot["values"][t["id"]].items():
            checks += 1
            got = actual[k]
            same = number(got) and abs(got - expected) <= tolerance if k in PIXELS else got == expected
            if not same:
                def short(v):
                    return v[:160] + "…" if not full_details and isinstance(v, str) and len(v) > 160 else v
                differences.append({"id": t["id"], "field": k, "expected": short(expected), "actual": short(got)})
    visual = None
    sha = snapshot.get("referenceSha256")
    need(sha or not regions, "visual region checks require a reference PNG")
    regions = checked_regions(snapshot, regions)
    if sha:
        need(reference_ok(folder, sha), "reference PNG missing or changed")
    output = None
    if evidence_dir is not None:
        evidence_dir = Path(evidence_dir)
        evidence_dir.mkdir(parents=True, exist_ok=True)
        output = Path(tempfile.mkdtemp(dir=evidence_dir, prefix="check-"))
        if sha:
            save(output / "reference.png", (folder / (sha + ".png")).read_bytes())
    if sha or output:
        root = page.locator(m["frameSelector"])
        if root.count() == 1 and root.is_visible():
            png = root.screenshot(animations="disabled", scale="css", timeout=10000)
            if output:
                save(output / "actual.png", png)
            if sha:
                visual = visual_diff(folder / (sha + ".png"), png, channel_tolerance,
                                     output / "diff.png" if output else None, regions=regions)
                if "sizeMismatch" in visual or visual["changedPercent"] > max_diff_percent:
                    differences.append({"id": m["frameId"], "field": "frameImage"})
                for node, local in visual.get("regions", {}).items():
                    if not local["passed"]:
                        differences.append({"id": node, "field": "regionImage"})
        elif sha:
            differences.append({"id": m["frameId"], "error": "cannot capture reference frame"})
    report = {"status": "mismatch" if differences else "match", "source": snapshot["source"],
            "version": snapshot["version"], "capturedAt": snapshot["capturedAt"],
            "sourceObservedAt": snapshot.get("observedAt"),
            "checkedFacts": checks, "mappedTargets": len(m["targets"]),
            "differenceCount": len(differences), "differences": differences if full_details else differences[:20],
            "visual": visual, "figmaCalls": 0}
    if output:
        report["evidenceDirectory"] = str(output)
        save(output / "report.json", json.dumps(report, indent=2).encode())
    return report


def verify(args):
    from playwright.sync_api import sync_playwright
    s = load_snapshot(args.snapshot)
    need(number(args.tolerance) and args.tolerance >= 0, "invalid pixel tolerance")
    need(0 <= args.channel_tolerance <= 255 and 0 <= args.max_diff_percent <= 100,
         "invalid image threshold")
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=args.chromium)
        page = browser.new_page(viewport=s["map"]["viewport"], device_scale_factor=1, reduced_motion="reduce")
        response = page.goto(args.url, wait_until="load", timeout=30000)
        need(response is None or response.ok, "implementation page returned an HTTP error")
        for selector in args.click:
            try:
                page.locator(selector).click(timeout=15000)
            except Exception as exc:
                raise ValueError(f"could not click {selector}: {str(exc).splitlines()[0]}") from exc
        if args.ready:
            page.locator(args.ready).wait_for(state="visible", timeout=15000)
        page.evaluate("() => document.fonts.ready.then(() => true)")
        return check_page(page, s, args.tolerance, args.snapshot.parent,
                          args.channel_tolerance, args.max_diff_percent,
                          evidence_dir=getattr(args, "evidence_dir", None),
                          regions=getattr(args, "region", ()),
                          reject_truncation=getattr(args, "reject_truncation", ()))


def mcp_script(m, page=None, *, render=False):
    prefix = ("const expectedPage = " + json.dumps(page) + ";\nconst map = " + json.dumps(m)
              + ";\nconst request = " + json.dumps(digest(m)) + ";\n")
    body = (HERE / "read-nodes.js").read_text()
    if render:
        body = ("const facts = await (async () => {\n" + body + "\n})();\n"
                "const frame = await figma.getNodeByIdAsync(map.frameId);\n"
                "const png = await frame.exportAsync({format: 'PNG', useAbsoluteBounds: true});\n"
                f"if (png.length > {LIMIT}) throw Error('PNG exceeds 32 MiB');\n"
                "return { ...facts, referencePng: figma.base64Encode(png) };")
    return prefix + body


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    cmd = commands.add_parser("init", help="start map.json from a Figma frame link and report any cached snapshot")
    cmd.add_argument("--url", required=True, help="Figma link containing node-id")
    cmd.add_argument("--selector", required=True, help="CSS selector of the element that renders the frame")
    cmd.add_argument("--viewport", required=True, help="browser size WIDTHxHEIGHT, e.g. 1440x900")
    cmd.add_argument("--dir", type=Path, help=f"folder for map.json and spec.json (default {CACHE}/<fileKey>/<frameId>)")
    about = {"sync": "capture through the Figma REST API (needs FIGMA_TOKEN)",
             "mcp-script": "print read-only JavaScript for the Figma MCP use_figma tool",
             "import-mcp": "capture from a saved use_figma reply",
             "import-outline": "capture widths and heights from a saved get_metadata XML outline",
             "from-fig": "capture from a local .fig export with OpenPencil"}
    for name in ("sync", "mcp-script", "import-mcp", "import-outline", "from-fig"):
        cmd = commands.add_parser(name, help=about[name])
        cmd.add_argument("--map", type=Path, required=True)
        if name == "mcp-script":
            continue
        cmd.add_argument("--out", type=Path, required=True)
        images = cmd.add_mutually_exclusive_group()
        images.add_argument("--reference", type=Path, help="1x PNG of the same Figma frame and revision")
        if name == "sync":
            images.add_argument("--render", action="store_true", help="fetch a 1x Figma PNG at the captured REST version")
            flags = cmd.add_mutually_exclusive_group()
            flags.add_argument("--version")
            flags.add_argument("--if-current", action="store_true", help="probe /meta before syncing")
        elif name == "from-fig":
            images.add_argument("--render", action="store_true", help="render the current local frame at 1x with OpenPencil")
            cmd.add_argument("--if-current", action="store_true", help="hash the export and reuse a matching page snapshot")
            cmd.add_argument("--fig", type=Path, required=True)
            cmd.add_argument("--page", required=True, help="Figma page name in the local export")
            cmd.add_argument("--openpencil", default="openpencil")
        else:
            cmd.add_argument("--input", type=Path, required=True)
    cmd = commands.add_parser("verify", help="measure the running page against a snapshot (no Figma calls)")
    cmd.add_argument("--url", required=True)
    cmd.add_argument("--snapshot", required=True, type=Path)
    cmd.add_argument("--click", action="append", default=[], metavar="SELECTOR",
                     help="click this element after load, before --ready (repeatable, in order)")
    cmd.add_argument("--ready", help="visible CSS selector signalling that this UI state has settled")
    cmd.add_argument("--chromium", help="use an already installed Chromium executable")
    cmd.add_argument("--tolerance", type=float, default=0.5, help="CSS pixel tolerance (default 0.5)")
    cmd.add_argument("--channel-tolerance", type=int, default=0)
    cmd.add_argument("--max-diff-percent", type=float, default=0)
    cmd.add_argument("--reject-truncation", action="append", default=[], metavar="TEXT_NODE_ID",
                     help="flag CSS ellipsis or line clamp overflowing a mapped text element (repeatable)")
    cmd.add_argument("--region", action="append", default=[], metavar="NODE_ID=PERCENT",
                     help="apply a separate pixel budget inside mapped design bounds (repeatable)")
    cmd.add_argument("--evidence-dir", type=Path, help="save the checked frame, report, and available reference and pixel diff")
    args = parser.parse_args()
    start = time.perf_counter()
    try:
        if args.command == "mcp-script":
            m = mapping(read_json(args.map))
            print(mcp_script(m))
            return 0
        if args.command == "init":
            print(json.dumps(init(args)))
            return 0
        report = verify(args) if args.command == "verify" else capture(args)
        report["elapsedMs"] = round((time.perf_counter() - start) * 1000, 1)
        print(json.dumps(report, ensure_ascii=False))
        return int(report.get("status") == "mismatch")
    except Exception as exc:
        print(json.dumps({"status": "error", "message": str(exc)[:1000]}), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
