#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["mcp==1.30.0", "pillow==13.0.0"]
# ///
"""Measure actual scoped Figma MCP reads without printing the design or image data."""
import argparse
import asyncio
import base64
import json
import os
import sys
import time
import xml.etree.ElementTree as ET
from datetime import timedelta
from pathlib import Path
from urllib.parse import urlsplit

import httpx
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client

from frame_check import mapping, need, outline_frame, png_size, read_json, save

REMOTE = "https://mcp.figma.com/mcp"
DESKTOP = "http://127.0.0.1:3845/mcp"
READ_TOOLS = ("get_metadata", "get_design_context", "get_screenshot")


def elapsed(start):
    return round(1000 * (time.perf_counter() - start), 1)


def message(error):
    if isinstance(error, BaseExceptionGroup):
        return " / ".join(message(e) for e in error.exceptions)[:800]
    return str(error)[:800]


async def measure(args, report):
    m = mapping(read_json(args.map))
    endpoint = {"remote": REMOTE, "desktop": DESKTOP}.get(args.server, args.server)
    parsed = urlsplit(endpoint)
    need(endpoint == REMOTE or (parsed.scheme == "http" and parsed.hostname in ("127.0.0.1", "localhost", "::1")),
         "select remote, desktop, or a loopback HTTP MCP URL")
    headers = {}
    if endpoint == REMOTE and (token := os.environ.get("FIGMA_MCP_ACCESS_TOKEN")):
        headers["Authorization"] = "Bearer " + token
    async with httpx.AsyncClient(headers=headers, timeout=args.timeout) as client:
        start = time.perf_counter()
        async with streamable_http_client(endpoint, http_client=client) as (reader, writer, _):
            async with ClientSession(reader, writer, read_timeout_seconds=timedelta(seconds=args.timeout)) as session:
                info = await session.initialize()
                report.update(server=info.serverInfo.name, initializeMs=elapsed(start))
                start = time.perf_counter()
                available = {}
                cursor = None
                while True:
                    page = await session.list_tools(cursor=cursor)
                    available.update({tool.name: tool for tool in page.tools})
                    cursor = page.nextCursor
                    if not cursor:
                        break
                report["listToolsMs"] = elapsed(start)
                for name in args.tool:
                    need(name in available, f"server does not advertise {name}")
                    schema = available[name].inputSchema
                    props = schema.get("properties", {})
                    need("nodeId" in props, f"{name} does not advertise nodeId; cannot scope the call")
                    fields = {"nodeId": m["frameId"]}
                    if "fileKey" in props:
                        fields["fileKey"] = m["fileKey"]
                    for key, value in (("clientLanguages", args.languages), ("clientFrameworks", args.frameworks)):
                        if key in props and (value != "unknown" or key in schema.get("required", [])):
                            fields[key] = value
                    if name == "get_screenshot" and args.save_png and "enableBase64Response" in props:
                        fields["enableBase64Response"] = True
                    need(set(schema.get("required", [])) <= fields.keys(),
                         f"{name} needs additional arguments; use the connected agent tool for this server")
                    call = {"tool": name, "frameId": m["frameId"], "status": "error"}
                    report["calls"].append(call)
                    start = time.perf_counter()
                    try:
                        res = await session.call_tool(name, fields)
                    finally:
                        call["elapsedMs"] = elapsed(start)
                    call["responseJsonBytes"] = len(res.model_dump_json(exclude_none=True).encode())
                    call["contentTypes"] = [c.type for c in res.content]
                    if res.isError:
                        reason = next((c.text[:320] for c in res.content if c.type == "text"), "MCP tool error")
                        raise ValueError(f"{name}: {reason}")
                    if name == "get_metadata" and args.save_outline:
                        for c in res.content:
                            if c.type != "text":
                                continue
                            try:
                                frame = outline_frame(c.text, m["frameId"])
                            except (ValueError, ET.ParseError):
                                continue
                            if frame.get("hidden") == "true" or frame.get("visible") == "false":
                                continue
                            save(args.save_outline, ET.tostring(frame, encoding="utf-8"))
                            break
                        else:
                            raise ValueError(f"result did not contain a complete visible outline for frame {m['frameId']}")
                    if name == "get_screenshot" and args.save_png:
                        png = next((c for c in res.content if c.type == "image" and c.mimeType == "image/png"), None)
                        need(png, "no inline PNG; save the scoped Figma image using your connected agent")
                        data = base64.b64decode(png.data, validate=True)
                        png_size(data)
                        save(args.save_png, data)
                    call["status"] = "ok"


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--map", required=True, type=Path)
    p.add_argument("--server", default="desktop", help="desktop, remote, or loopback HTTP MCP URL")
    p.add_argument("--tool", action="append", choices=READ_TOOLS, help="repeat for multiple reads; default get_metadata")
    p.add_argument("--timeout", type=int, default=90)
    p.add_argument("--languages", default="unknown")
    p.add_argument("--frameworks", default="unknown")
    p.add_argument("--save-outline", type=Path)
    p.add_argument("--save-png", type=Path, help="save an inline PNG when the server provides it")
    p.add_argument("--out", type=Path, help="save the compact timing report")
    args = p.parse_args()
    args.tool = args.tool or ["get_metadata"]
    if args.timeout <= 0:
        p.error("timeout must be positive")
    if (args.save_outline and "get_metadata" not in args.tool) or (args.save_png and "get_screenshot" not in args.tool):
        p.error("choose the corresponding read tool when saving an artifact")
    report = {"status": "error", "calls": []}
    try:
        asyncio.run(measure(args, report))
        report["status"] = "ok"
    except Exception as exc:
        report["error"] = message(exc)
    data = json.dumps(report, ensure_ascii=False)
    if args.out:
        save(args.out, data.encode())
    print(data)
    return 0 if report["status"] == "ok" else 2


if __name__ == "__main__":
    sys.exit(main())
