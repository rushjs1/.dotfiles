// Read-only body for Figma's remote use_figma tool. map and request are prepended by the CLI.
const nodeIds = [...new Set([map.frameId, ...map.targets.map(t => t.id)])];
const nodes = new Map();
for (const id of nodeIds) {
  const n = await figma.getNodeByIdAsync(id);
  if (!n || n.visible === false || n.opacity === 0 || !n.absoluteBoundingBox) throw Error("Missing or hidden node " + id);
  nodes.set(id, n);
}
const origin = nodes.get(map.frameId).absoluteBoundingBox;
let page = nodes.get(map.frameId);
while (page && page.type !== "PAGE") page = page.parent;
if (expectedPage !== null && (!page || page.name !== expectedPage)) throw Error("Frame is outside page " + expectedPage);
const values = {};
for (const t of map.targets) {
  const n = nodes.get(t.id);
  const valuesForNode = {};
  let opaque = (nodes.get(map.frameId).opacity ?? 1) === 1;
  let parent = n;
  while (parent && parent.id !== map.frameId) {
    if (parent.visible === false || parent.opacity === 0) throw Error(t.id + " is inside a hidden layer");
    opaque = opaque && (parent.opacity ?? 1) === 1;
    parent = parent.parent;
  }
  if (!parent) throw Error(t.id + " is outside the specified frame");
  for (const k of t.fields) {
    let value;
    if (k === "x" || k === "y") value = n.absoluteBoundingBox[k] - origin[k];
    else if (k === "width" || k === "height") value = n.absoluteBoundingBox[k];
    else if (k === "text") {
      const textCase = n.textCase ?? "ORIGINAL";
      if (!["UPPER", "LOWER", "ORIGINAL"].includes(textCase)) throw Error("Unsupported text case on " + t.id);
      value = textCase === "UPPER" ? n.characters.toUpperCase() : textCase === "LOWER" ? n.characters.toLowerCase() : n.characters;
    }
    else if (k === "borderRadius") value = n.cornerRadius;
    else if (k === "color" || k === "backgroundColor") {
      if (!opaque) throw Error("Translucent paint path to " + t.id);
      if ((k === "color") !== (n.type === "TEXT")) throw Error("Unexpected paint target " + t.id);
      const fills = Array.isArray(n.fills) ? n.fills.filter(p => p.visible !== false) : [];
      if (fills.length !== 1 || fills[0].type !== "SOLID" || (fills[0].opacity ?? 1) !== 1 || (fills[0].color.a ?? 1) !== 1)
        throw Error("Expected one opaque solid paint on " + t.id);
      value = "#" + ["r", "g", "b"].map(c => Math.round(fills[0].color[c] * 255).toString(16).padStart(2, "0")).join("");
    } else {
      if (k.startsWith("padding") && !["HORIZONTAL","VERTICAL","GRID"].includes(n.layoutMode))
        throw Error("Padding requires auto layout on " + t.id);
      value = n[k];
    }
    if (typeof value !== "string" && !Number.isFinite(value)) throw Error("Unsupported " + k + " on " + t.id);
    valuesForNode[k] = value;
  }
  values[t.id] = valuesForNode;
}
return {request, frameSize: {width: origin.width, height: origin.height}, fileKey: figma.fileKey || null, observedAt: new Date().toISOString(), values};
