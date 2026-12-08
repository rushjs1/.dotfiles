"""Locate every changed pixel in the exact comparison, retaining nearby changes together."""

from PIL import Image, ImageChops


def composite(im):
    rgba = im.convert("RGBA")
    return Image.alpha_composite(Image.new("RGBA", rgba.size, "white"), rgba).convert(
        "RGB"
    )


def changes(reference, actual, overlay=None):
    with Image.open(reference) as a, Image.open(actual) as b:
        if a.size != b.size:
            return {"sizeMismatch": [list(a.size), list(b.size)]}
        rgb = ImageChops.difference(composite(a), composite(b)).split()
        mask = ImageChops.lighter(ImageChops.lighter(rgb[0], rgb[1]), rgb[2]).point(
            lambda x: 255 if x else 0
        )
        if overlay:
            annotated = composite(b).convert("L").convert("RGB")
            annotated.paste((240, 35, 95), (0, 0, *annotated.size), mask)
            annotated.save(overlay)
    step = 8
    tiles = mask.reduce(step)
    coords = {
        (x, y)
        for y in range(tiles.height)
        for x in range(tiles.width)
        if tiles.getpixel((x, y))
    }
    groups = []
    while coords:
        stack = [coords.pop()]
        left, top, right, bottom = mask.width, mask.height, 0, 0
        changed = 0
        while stack:
            x, y = stack.pop()
            tx, ty = x * step, y * step
            tile = mask.crop(
                (tx, ty, min(mask.width, tx + step), min(mask.height, ty + step))
            )
            l, t, r, b = tile.getbbox()
            left, top, right, bottom = (
                min(left, tx + l),
                min(top, ty + t),
                max(right, tx + r),
                max(bottom, ty + b),
            )
            changed += tile.histogram()[255]
            for dx, dy in (
                (-1, -1),
                (-1, 0),
                (-1, 1),
                (0, -1),
                (0, 1),
                (1, -1),
                (1, 0),
                (1, 1),
            ):
                neighbor = x + dx, y + dy
                if neighbor in coords:
                    coords.remove(neighbor)
                    stack.append(neighbor)
        groups.append({"box": [left, top, right, bottom], "pixels": changed})
    groups.sort(key=lambda g: (-g["pixels"], g["box"]))
    return {
        "size": list(mask.size),
        "pixels": sum(g["pixels"] for g in groups),
        "areas": groups,
    }


def zooms(folder, areas, priority):
    if not areas:
        return []
    result = []
    with (
        Image.open(folder / "reference.png") as ref,
        Image.open(folder / "actual.png") as got,
    ):
        ref, got = composite(ref), composite(got)
        picks = [{"box": box, "node": node} for node, box in priority] + areas
        unique = {}
        for area in picks:
            unique.setdefault(tuple(area["box"]), area)
        for i, area in enumerate(list(unique.values())[:3], 1):
            l, t, r, b = area["box"]
            box = (
                max(0, l - 4),
                max(0, t - 4),
                min(ref.width, r + 4),
                min(ref.height, b + 4),
            )
            a, b = ref.crop(box), got.crop(box)
            diff = ImageChops.difference(a, b).split()
            mask = ImageChops.lighter(
                ImageChops.lighter(diff[0], diff[1]), diff[2]
            ).point(lambda v: 255 if v else 0)
            alert = b.convert("L").convert("RGB")
            alert.paste((240, 35, 95), (0, 0, *b.size), mask)
            factor = min(132 / a.width, 92 / a.height, 10)
            size = (max(1, round(a.width * factor)), max(1, round(a.height * factor)))
            sheet = Image.new("RGB", (size[0] * 3 + 8, size[1]), "white")
            for j, img in enumerate((a, b, alert)):
                sheet.paste(
                    img.resize(
                        size,
                        Image.Resampling.NEAREST
                        if factor >= 1
                        else Image.Resampling.LANCZOS,
                    ),
                    (j * (size[0] + 4), 0),
                )
            name = f"detail-{i}.png"
            sheet.save(folder / name)
            raw = mask.crop(
                (l - box[0], t - box[1], r - box[0], area["box"][3] - box[1])
            )
            result.append({**area, "file": name, "pixels": raw.histogram()[255]})
    return result
