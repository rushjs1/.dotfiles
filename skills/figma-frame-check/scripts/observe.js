// Playwright page.evaluate function. All coordinates are relative to the mapped frame.
(map) => {
  const roots = document.querySelectorAll(map.frameSelector);
  const rows = {};
  const pixels = (s) => /^-?(?:\d*\.)?\d+px$/.test(s) ? Number.parseFloat(s) : s;
  const pixel = document.createElement("canvas");
  pixel.width = pixel.height = 1;
  const canvas = pixel.getContext("2d", {colorSpace: "srgb", willReadFrequently: true});
  function srgb(css) {
    canvas.clearRect(0, 0, 1, 1);
    canvas.fillStyle = css;
    canvas.fillRect(0, 0, 1, 1);
    const bytes = Array.from(canvas.getImageData(0, 0, 1, 1).data);
    if (bytes[3] === 255) bytes.pop();
    return "#" + bytes.map(n => n.toString(16).padStart(2, "0")).join("");
  }
  for (const target of map.targets) {
    const frameRoot = roots.length === 1 ? roots[0] : null;
    const matches = frameRoot ? Array.from(frameRoot.querySelectorAll(target.selector)) : [];
    if (frameRoot?.matches(target.selector)) matches.unshift(frameRoot);
    if (roots.length !== 1 || matches.length !== 1) {
      rows[target.id] = {error: "expected one frame and one element inside it (" + roots.length + ", " + matches.length + ")"};
      continue;
    }
    const el = matches[0];
    if (target.id === map.frameId && el !== roots[0]) {
      rows[target.id] = {error: "frame target and frame selector resolve to different elements"};
      continue;
    }
    if (!el.checkVisibility({opacityProperty: true, visibilityProperty: true}) || !el.getClientRects().length) {
      rows[target.id] = {error: "element is hidden"};
      continue;
    }
    const style = getComputedStyle(el);
    let translucent = false;
    if (target.fields.includes("color") || target.fields.includes("backgroundColor")) {
      for (let a = el; a; a = a.parentElement) {
        if (Number(getComputedStyle(a).opacity) < 1) { translucent = true; break; }
      }
    }
    const box = el.getBoundingClientRect();
    const frame = roots[0].getBoundingClientRect();
    const result = {};
    for (const k of target.fields) {
      if (k === "x" || k === "y") result[k] = box[k] - frame[k];
      else if (k === "width" || k === "height") result[k] = box[k];
      else if (k === "text") result[k] = el.innerText;
      else if (k === "fontWeight") result[k] = Number(style[k]);
      else if (k === "color" || k === "backgroundColor") {
        if (translucent) result[k] = "translucent element or ancestor";
        else if (k === "backgroundColor" && style.backgroundImage !== "none") result[k] = "layered background";
        else result[k] = srgb(style[k]);
      } else result[k] = pixels(style[k]);
    }
    if (map.truncationChecks?.includes(target.id)) {
      const clips = v => ["hidden", "clip"].includes(v);
      const ellipsis = style.textOverflow === "ellipsis" && clips(style.overflowX);
      const clamped = Number.parseInt(style.webkitLineClamp, 10) > 0 && clips(style.overflowY);
      result.truncated = (ellipsis && el.scrollWidth > el.clientWidth)
        || (clamped && el.scrollHeight > el.clientHeight);
    }
    rows[target.id] = result;
  }
  return rows;
}
