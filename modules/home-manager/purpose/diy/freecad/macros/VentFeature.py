"""VentFeature - a parametric vent cut that lives in the Body and rebuilds itself.

This is the importable module. FreeCAD restores a FeaturePython by importing the
module its Proxy class came from, so the class must live in a real .py file that
imports - a class defined inside a .FCMacro cannot be restored and the feature
comes back dead after a save/reopen.

Original notes:

Select the zone sketch (any closed profile: rectangle, L, rounded - it is only
the extent), optionally a fill sketch where a component covers the vent, and
the macro creates ONE PartDesign feature in the Body. It resolves the grid,
clips it to the zone, subtracts the fill and cuts the base - by boolean, so an
island or an L needs no special case.

Nothing is named and nothing is baked: the feature recomputes from the sketches
and from its own Aperture/Pitch properties, so a change to either follows.
"""

# FreeCAD raises generic exceptions from geometry and GUI calls.
# A macro must not take the application down, so broad catches are deliberate.
# ruff: noqa: BLE001, S110, S112

import json
import math
import os

import FreeCAD as App
import Part

__version__ = "2026.12.24b"

PATTERNS = ("Square", "Round", "Diamond", "Hex")
DEFAULTS = {
    "Pattern": "Square",
    "Aperture": 12.0,
    "Strut": 1.5,
    "Overshoot": 500.0,
    "WholeOnly": False,
}
MARGIN = 0.5  # mm of cut either side of the measured material


def _profile_faces(sketch, min_area=1e-6):
    """Every closed profile in the sketch as a planar face, in world coords.

    A sketch does not have to be one joined loop: several disconnected areas (or
    an outline with a hole) are all profiles of the one zone. FaceMakerBullseye
    nests wires, so a hole is subtracted from the face that surrounds it instead
    of being vented as a second positive area.
    """
    wires = [w for w in sketch.Shape.Wires if w.isClosed()]
    if not wires:
        raise ValueError(f"sketch {sketch.Name} has no closed profile")
    faces = []
    try:
        shape = Part.makeFace(Part.makeCompound(wires), "Part::FaceMakerBullseye")
        faces = [f for f in shape.Faces if f.Area >= min_area]
    except Exception:
        faces = []
    if not faces:
        for wire in wires:
            try:
                face = Part.Face(wire)
            except Exception:
                continue
            if face.Area >= min_area:
                faces.append(face)
    if not faces:
        raise ValueError(f"sketch {sketch.Name} has no closed profile")
    return faces


def _outer_face(sketch, min_area=1e-6):
    """The sketch's biggest closed profile as a planar face."""
    return max(_profile_faces(sketch, min_area), key=lambda face: face.Area)


def _prism(face, normal, half):
    """A slab through the profile, thick enough to pass through the wall."""
    solid = face.extrude(normal * (2.0 * half))
    solid.translate(normal * -half)
    return solid


def _ring_points(wire, inverse, deflection=0.05):
    """A wire as a closed polyline in sketch coordinates (curves sampled)."""
    pts = []
    try:
        raw = wire.discretize(Deflection=deflection)
    except Exception:
        raw = [v.Point for v in wire.Vertexes]
    for point in raw:
        local = inverse.multVec(point)
        pair = (local.x, local.y)
        if (
            not pts
            or abs(pair[0] - pts[-1][0]) > 1e-9
            or abs(pair[1] - pts[-1][1]) > 1e-9
        ):
            pts.append(pair)
    if (
        len(pts) > 1
        and abs(pts[0][0] - pts[-1][0]) < 1e-9
        and abs(pts[0][1] - pts[-1][1]) < 1e-9
    ):
        pts.pop()
    return pts


def _polygons_from_faces(faces, placement):
    """Each profile face as (outer ring, [hole rings]) in sketch coordinates."""
    inverse = placement.inverse()
    polygons = []
    for face in faces:
        outer = _ring_points(face.OuterWire, inverse)
        holes = [
            _ring_points(wire, inverse)
            for wire in face.Wires
            if not wire.isSame(face.OuterWire)
        ]
        polygons.append((outer, holes))
    return polygons


def _profile_polygons(sketch):
    return _polygons_from_faces(_profile_faces(sketch), sketch.Placement)


def _clip_half(pts, axis, value, keep_greater):
    """Sutherland-Hodgman clip of a polygon by one axis-aligned half-plane."""
    if not pts:
        return []
    out = []
    prev = pts[-1]
    prev_in = prev[axis] >= value if keep_greater else prev[axis] <= value
    for cur in pts:
        cur_in = cur[axis] >= value if keep_greater else cur[axis] <= value
        if cur_in != prev_in:
            denom = cur[axis] - prev[axis]
            ratio = (value - prev[axis]) / denom if denom else 0.0
            if axis == 0:
                out.append((value, prev[1] + ratio * (cur[1] - prev[1])))
            else:
                out.append((prev[0] + ratio * (cur[0] - prev[0]), value))
        if cur_in:
            out.append(cur)
        prev, prev_in = cur, cur_in
    return out


def _poly_area(pts):
    if len(pts) < 3:
        return 0.0
    area = 0.0
    for i, (ax, ay) in enumerate(pts):
        bx, by = pts[(i + 1) % len(pts)]
        area += ax * by - bx * ay
    return abs(area) * 0.5


def _convex_clip_area(subject, clip):
    """Area of subject polygon inside a CCW convex clip polygon."""
    out = list(subject)
    for i in range(len(clip)):
        if not out:
            return 0.0
        ax, ay = clip[i]
        bx, by = clip[(i + 1) % len(clip)]
        ex, ey = bx - ax, by - ay

        def side(point, ax=ax, ay=ay, ex=ex, ey=ey):
            return ex * (point[1] - ay) - ey * (point[0] - ax)

        inp = out
        out = []
        prev = inp[-1]
        pv = side(prev)
        pin = pv >= -1e-12
        for cur in inp:
            cv = side(cur)
            cin = cv >= -1e-12
            if cin != pin:
                denom = pv - cv
                t = pv / denom if abs(denom) > 1e-15 else 0.0
                out.append(
                    (
                        prev[0] + t * (cur[0] - prev[0]),
                        prev[1] + t * (cur[1] - prev[1]),
                    )
                )
            if cin:
                out.append(cur)
            prev, pv, pin = cur, cv, cin
    return _poly_area(out)


OUTLINE_SEGMENTS = 128
_OUTLINE_CACHE = {}


def _aperture_points(pattern, aperture):
    """CCW outline of one aperture at the origin in sketch coordinates.

    Aperture is the side (Square), diameter (Round), tip-to-tip diagonal
    (Diamond), or flat-to-flat width across X (Hex, pointy-top).
    """
    key = (pattern, round(float(aperture), 6))
    cached = _OUTLINE_CACHE.get(key)
    if cached is not None:
        return cached
    a = float(aperture)
    if pattern == "Square":
        pts = [
            (-a / 2.0, -a / 2.0),
            (a / 2.0, -a / 2.0),
            (a / 2.0, a / 2.0),
            (-a / 2.0, a / 2.0),
        ]
    elif pattern == "Diamond":
        pts = [(a / 2.0, 0.0), (0.0, a / 2.0), (-a / 2.0, 0.0), (0.0, -a / 2.0)]
    elif pattern == "Hex":
        r = a / math.sqrt(3.0)
        pts = [
            (
                r * math.cos(math.radians(30 + 60 * k)),
                r * math.sin(math.radians(30 + 60 * k)),
            )
            for k in range(6)
        ]
    elif pattern == "Round":
        r = a / 2.0
        pts = [
            (
                r * math.cos(2.0 * math.pi * k / OUTLINE_SEGMENTS),
                r * math.sin(2.0 * math.pi * k / OUTLINE_SEGMENTS),
            )
            for k in range(OUTLINE_SEGMENTS)
        ]
    else:
        raise ValueError(f"unknown pattern {pattern}")
    _OUTLINE_CACHE[key] = pts
    return pts


def _aperture_face(pattern, aperture):
    """One aperture as a planar face at the origin, z=0."""
    if pattern == "Round":
        circle = Part.Circle(App.Vector(0, 0, 0), App.Vector(0, 0, 1), aperture / 2.0)
        return Part.Face(Part.Wire([Part.Edge(circle)]))
    pts = _aperture_points(pattern, aperture)
    vecs = [App.Vector(x, y, 0.0) for x, y in pts]
    vecs.append(vecs[0])
    return Part.Face(Part.makePolygon(vecs))


def _aperture_poly_area(pattern, aperture):
    return _poly_area(_aperture_points(pattern, aperture))


def _pattern_pitch(pattern, aperture, strut):
    px = aperture + strut
    if pattern == "Hex":
        return px, math.sqrt(3.0) / 2.0 * px
    return px, px


def _pattern_half_extents(pattern, aperture):
    if pattern == "Hex":
        return aperture / 2.0, aperture / math.sqrt(3.0)
    return aperture / 2.0, aperture / 2.0


def _poly_rect_area(poly, x0, y0, x1, y1):
    """Area of a polygon inside an axis-aligned rectangle."""
    pts = _clip_half(poly, 0, x0, True)
    pts = _clip_half(pts, 0, x1, False)
    pts = _clip_half(pts, 1, y0, True)
    pts = _clip_half(pts, 1, y1, False)
    return _poly_area(pts)


def _profile_area_in_rect(polygons, x0, y0, x1, y1):
    """Area of the union of profile polygons inside a rectangle."""
    area = 0.0
    for outer, holes in polygons:
        part = _poly_rect_area(outer, x0, y0, x1, y1)
        if part <= 0.0:
            continue
        for hole in holes:
            part -= _poly_rect_area(hole, x0, y0, x1, y1)
        if part > 0.0:
            area += part
    return area


def _profile_area_in_convex(polygons, clip_pts, cx, cy):
    shifted = [(cx + x, cy + y) for x, y in clip_pts]
    area = 0.0
    for outer, holes in polygons:
        part = _convex_clip_area(outer, shifted)
        if part <= 0.0:
            continue
        for hole in holes:
            part -= _convex_clip_area(hole, shifted)
        if part > 0.0:
            area += part
    return area


def _profile_area_in_aperture(polygons, pattern, aperture, cx, cy):
    if pattern == "Square":
        half = aperture / 2.0
        return _profile_area_in_rect(
            polygons, cx - half, cy - half, cx + half, cy + half
        )
    return _profile_area_in_convex(
        polygons, _aperture_points(pattern, aperture), cx, cy
    )


def _profile_area(polygons):
    area = 0.0
    for outer, holes in polygons:
        part = _poly_area(outer)
        for hole in holes:
            part -= _poly_area(hole)
        area += max(part, 0.0)
    return area


def _whole_in(polygons, cx, cy, aperture, tolerance=1e-4, pattern="Square"):
    if pattern == "Square":
        half = aperture / 2.0
        got = _profile_area_in_rect(
            polygons, cx - half, cy - half, cx + half, cy + half
        )
        return got >= aperture * aperture - tolerance
    full = _aperture_poly_area(pattern, aperture)
    got = _profile_area_in_aperture(polygons, pattern, aperture, cx, cy)
    return got >= full - max(tolerance, 1e-6 * full)


def _material_span(shape, point, normal, reach=1000.0):
    """How far the material under a point extends along the normal.

    A line through the point is intersected with the solid and the intervals are
    measured, so the cut is exactly as deep as the wall the sketch sits on - not
    500 mm of whatever else happens to be in that column. Returns (low, high)
    around the point, or None when the point is not on material.
    """
    line = Part.makeLine(point - normal * reach, point + normal * reach)
    hits = shape.common(line)
    spans = []
    for edge in hits.Edges:
        a = (edge.Vertexes[0].Point - point).dot(normal)
        b = (edge.Vertexes[-1].Point - point).dot(normal)
        spans.append((min(a, b), max(a, b)))
    spans.sort()
    merged = []
    for low, high in spans:
        if merged and low <= merged[-1][1] + 1e-6:
            merged[-1] = (merged[-1][0], max(merged[-1][1], high))
        else:
            merged.append((low, high))
    for low, high in merged:
        if low - 1e-6 <= 0.0 <= high + 1e-6:
            return low, high
    return None


def _extent(faces, placement):
    """The profile's bounds in sketch coordinates, from its sampled outline."""
    if not isinstance(faces, (list, tuple)):
        faces = [faces]
    inverse = placement.inverse()
    xs = []
    ys = []
    for face in faces:
        for x, y in _ring_points(face.OuterWire, inverse):
            xs.append(x)
            ys.append(y)
    return min(xs), min(ys), max(xs), max(ys)


def _centres(faces, placement, aperture, pitch, offx=0.0, offy=0.0, pattern="Square"):
    """Centre of every aperture in the grid, plus the column and row counts."""
    x0, y0, x1, y1 = _extent(faces, placement)
    if pattern == "Hex":
        px = pitch
        py = math.sqrt(3.0) / 2.0 * px
        width = aperture
        height = 2.0 * aperture / math.sqrt(3.0)
        span_x = x1 - x0
        span_y = y1 - y0
        cx0 = (x0 + x1) / 2.0
        cy0 = (y0 + y1) / 2.0
        ny = max(2 * (math.ceil((span_y / 2.0 + height / 2.0) / py - 1e-9) - 1) + 1, 1)
        n0 = max(2 * (math.ceil((span_x / 2.0 + width / 2.0) / px - 1e-9) - 1) + 1, 1)
        n1 = 2 * max(math.ceil((1.0 + (span_x - width) / px) / 2.0 - 1e-9), 1)
        mid = (ny - 1) // 2
        spots = []
        per_row = []
        for j in range(ny):
            y = cy0 + (j - mid) * py + offy
            if (j - mid) % 2 == 0:
                count = n0
                offsets = [(k - (n0 // 2)) * px for k in range(n0)]
            else:
                count = n1
                offsets = [(k - (n1 // 2) + 0.5) * px for k in range(n1)]
            per_row.append(count)
            for dx in offsets:
                spots.append((cx0 + dx + offx, y))
        return spots, max(per_row), ny

    def run(low, high):
        span = high - low
        count = max(
            2 * (math.ceil((span / 2.0 + aperture / 2.0) / pitch - 1e-9) - 1) + 1,
            1,
        )
        start = (low + high) / 2.0 - (count - 1) / 2.0 * pitch - aperture / 2.0
        return count, start

    nx, sx = run(x0, x1)
    ny, sy = run(y0, y1)
    spots = []
    for i in range(nx):
        for j in range(ny):
            spots.append(
                (
                    sx + aperture / 2.0 + i * pitch + offx,
                    sy + aperture / 2.0 + j * pitch + offy,
                )
            )
    return spots, nx, ny


def _boundary_coords(faces, placement):
    """Every meaningful profile boundary coordinate, in sketch coordinates."""
    inverse = placement.inverse()
    xs = []
    ys = []
    for face in faces:
        for wire in face.Wires:
            for edge in wire.Edges:
                try:
                    pts = [inverse.multVec(p) for p in edge.discretize(Deflection=0.05)]
                except Exception:
                    pts = [inverse.multVec(v.Point) for v in edge.Vertexes]
                if not pts:
                    continue
                xs.extend(
                    (pts[0].x, pts[-1].x, min(p.x for p in pts), max(p.x for p in pts))
                )
                ys.extend(
                    (pts[0].y, pts[-1].y, min(p.y for p in pts), max(p.y for p in pts))
                )
    return xs, ys


def _phase_values(coords, start, size, pitch):
    """Candidate grid offsets (one axis): edge-aligned phases plus midpoints."""
    half = pitch / 2.0
    values = {0.0}
    for coord in coords:
        for edge in (coord, coord - size):
            phase = (edge - start) % pitch
            if phase > half:
                phase -= pitch
            values.add(round(phase, 6))
    ordered = sorted(values)
    extra = []
    for i, low in enumerate(ordered):
        high = ordered[i + 1] if i + 1 < len(ordered) else ordered[0] + pitch
        middle = (low + high) / 2.0
        if middle > half:
            middle -= pitch
        extra.append(round(middle, 6))
    return sorted(values.union(extra))


def _centroid_of_faces(faces, placement):
    total = sum(face.Area for face in faces)
    if total <= 0:
        return 0.0, 0.0
    point = App.Vector(
        sum(face.CenterOfMass.x * face.Area for face in faces) / total,
        sum(face.CenterOfMass.y * face.Area for face in faces) / total,
        sum(face.CenterOfMass.z * face.Area for face in faces) / total,
    )
    local = placement.inverse().multVec(point)
    return local.x, local.y


# ------------------------------------------------------------ result + fit caches
_RESULT_CACHE = {}
_FIT_CACHE = {}
_CACHE_LIMIT = 8


def _shape_fingerprint(shape):
    """Exact identity for a solid; None when there is nothing to hash."""
    if shape is None:
        return None
    try:
        if shape.isNull():
            return None
        return shape.hashCode()
    except Exception:
        try:
            box = shape.BoundBox
            return (
                len(shape.Faces),
                len(shape.Edges),
                round(shape.Volume, 6),
                round(box.XMin, 6),
                round(box.XMax, 6),
                round(box.YMin, 6),
                round(box.YMax, 6),
                round(box.ZMin, 6),
                round(box.ZMax, 6),
            )
        except Exception:
            return None


def _sketch_fingerprint(sketch):
    """Profile + placement identity; what the fit and the cutter depend on."""
    if sketch is None:
        return None
    try:
        shapes = [w.hashCode() for w in sketch.Shape.Wires if w.isClosed()]
    except Exception:
        shapes = []
    try:
        place = sketch.Placement
        rot = place.Rotation
        placed = (
            round(place.Base.x, 7),
            round(place.Base.y, 7),
            round(place.Base.z, 7),
            round(rot.Q[0], 7),
            round(rot.Q[1], 7),
            round(rot.Q[2], 7),
            round(rot.Q[3], 7),
        )
    except Exception:
        placed = ()
    return (tuple(shapes), placed)


def _fit_key(faces, placement, aperture, pitch, pattern):
    """Key for _fit_offsets: profile geometry + grid parameters.

    Vertex positions (in sketch coordinates) are part of the signature: areas
    and edge lengths alone would collide when a profile is dragged to a new
    place unchanged, and the fit offset is a position.
    """
    try:
        inverse = placement.inverse()
    except Exception:
        inverse = None
    try:
        rows = []
        for face in faces:
            pts = []
            for wire in face.Wires:
                for vertex in wire.Vertexes:
                    point = vertex.Point
                    if inverse is not None:
                        point = inverse.multVec(point)
                    pts.append((round(point.x, 6), round(point.y, 6)))
            lengths = tuple(sorted(round(e.Length, 6) for e in face.OuterWire.Edges))
            rows.append((round(face.Area, 6), tuple(sorted(set(pts))), lengths))
        sig = tuple(sorted(rows))
    except Exception:
        sig = ()
    try:
        rot = placement.Rotation
        base = placement.Base
        placed = (
            round(base.x, 7),
            round(base.y, 7),
            round(base.z, 7),
            round(rot.Q[0], 7),
            round(rot.Q[1], 7),
            round(rot.Q[2], 7),
            round(rot.Q[3], 7),
        )
    except Exception:
        placed = ()
    return (
        sig,
        placed,
        round(float(aperture), 7),
        round(float(pitch), 7),
        pattern,
    )


def _cache_put(cache, slot, value, limit=_CACHE_LIMIT):
    cache[slot] = value
    while len(cache) > limit:
        cache.pop(next(iter(cache)))


def clear_cache(doc=None):
    """Drop remembered results, so the next recompute rebuilds for real.

    The cached shapes are the biggest thing this module holds (a dense vent's
    cut solid is megabytes); dropping the cache releases them.
    """
    _FIT_CACHE.clear()
    if doc is None:
        _RESULT_CACHE.clear()
        return
    for slot in [s for s in _RESULT_CACHE if s[0] == doc.Name]:
        del _RESULT_CACHE[slot]


def _fit_offsets(faces, placement, aperture, pitch, pattern="Square"):
    """Offset (dx, dy) that fits the most whole apertures, centred on the profile."""
    fit_key = _fit_key(faces, placement, aperture, pitch, pattern)
    hit = _FIT_CACHE.get(fit_key)
    if hit is not None:
        return hit
    result = _fit_offsets_uncached(faces, placement, aperture, pitch, pattern)
    _cache_put(_FIT_CACHE, fit_key, result)
    return result


def _fit_offsets_uncached(faces, placement, aperture, pitch, pattern="Square"):
    """Memoised by _fit_offsets. Exact prunes (same winner/tie-breaks):
    merged-span bounds, corners-first ordering, bbox-intersect clipping."""
    spots, _nx, _ny = _centres(faces, placement, aperture, pitch, 0.0, 0.0, pattern)
    if not spots:
        return 0.0, 0.0
    polygons = _polygons_from_faces(faces, placement)
    xs, ys = _boundary_coords(faces, placement)
    half_x, half_y = _pattern_half_extents(pattern, aperture)
    _px, py = _pattern_pitch(pattern, aperture, pitch - aperture)
    base_sx = spots[0][0] - half_x
    base_sy = spots[0][1] - half_y
    dxs = _phase_values(xs, base_sx, 2.0 * half_x, pitch)
    if pattern == "Hex":
        shifted = []
        for value in dxs:
            other = value + pitch / 2.0
            if other > pitch / 2.0:
                other -= pitch
            shifted.append(round(other, 6))
        dxs = sorted(set(dxs).union(shifted))
    dys = _phase_values(ys, base_sy, 2.0 * half_y, py)
    target_x, target_y = _centroid_of_faces(faces, placement)
    best = None
    best_key = None

    outline_pts = _aperture_points(pattern, aperture)
    ahx = max(abs(x) for x, _y in outline_pts)
    ahy = max(abs(y) for _x, y in outline_pts)
    profile_bboxes = []
    for outer, _holes in polygons:
        if outer:
            profile_bboxes.append(
                (
                    min(x for x, _y in outer),
                    max(x for x, _y in outer),
                    min(y for _x, y in outer),
                    max(y for _x, y in outer),
                )
            )
        else:
            profile_bboxes.append(None)
    full_area = _aperture_poly_area(pattern, aperture)
    whole_tol = max(1e-4, 1e-6 * full_area)

    def whole_local(mx, my):
        # Clip only against profiles whose bbox intersects the aperture bbox;
        # the rest contribute zero area. Exact under union semantics.
        cands = []
        for i, bbox in enumerate(profile_bboxes):
            if bbox is None:
                continue
            x0, x1, y0, y1 = bbox
            if (
                mx - ahx <= x1 + 1e-9
                and mx + ahx >= x0 - 1e-9
                and my - ahy <= y1 + 1e-9
                and my + ahy >= y0 - 1e-9
            ):
                cands.append(polygons[i])
        if not cands:
            return False
        got = _profile_area_in_aperture(cands, pattern, aperture, mx, my)
        return got >= full_area - whole_tol

    def kept_at(dx, dy):
        """Whole-hole centres at a phase, clipping only span-passing spots."""
        if x_ok and y_ok:
            passing = x_ok.get(dx, set()) & y_ok.get(dy, set())
        else:
            passing = None
        kept = []
        for index, (cx, cy) in enumerate(spots):
            if passing is not None and index not in passing:
                continue
            mx, my = cx + dx, cy + dy
            if whole_local(mx, my):
                kept.append((mx, my))
        return kept

    def evaluate(dx, dy):
        nonlocal best, best_key
        kept = kept_at(dx, dy)
        if kept:
            mid_x = (min(p[0] for p in kept) + max(p[0] for p in kept)) / 2.0
            mid_y = (min(p[1] for p in kept) + max(p[1] for p in kept)) / 2.0
            centre_dist = abs(mid_x - target_x) + abs(mid_y - target_y)
            key = (len(kept), -centre_dist, -(abs(dx) + abs(dy)))
        else:
            key = (0, 0.0, -(abs(dx) + abs(dy)))
        if best_key is None or key > best_key:
            best_key = key
            best = (dx, dy)

    def merged_spans(spans):
        merged = []
        for lo, hi in sorted(spans):
            if merged and lo <= merged[-1][1] + 1e-9:
                merged[-1] = (merged[-1][0], max(merged[-1][1], hi))
            else:
                merged.append((lo, hi))
        return merged

    profile_spans_x = merged_spans(
        [
            (min(x for x, _y in outer), max(x for x, _y in outer))
            for outer, _holes in polygons
            if outer
        ]
    )
    profile_spans_y = merged_spans(
        [
            (min(y for _x, y in outer), max(y for _x, y in outer))
            for outer, _holes in polygons
            if outer
        ]
    )

    def fits_some_span(value, half, spans):
        # Margin covers phase rounding and _whole_in's area tolerance, so a
        # hole it would accept is never filtered out here.
        lo = value - half
        hi = value + half
        for span_lo, span_hi in spans:
            if lo >= span_lo - 0.05 and hi <= span_hi + 0.05:
                return True
        return False

    def axis_filter(centres, phases, half, spans):
        """Per phase, the set of spot indices whose interval fits some span."""
        kept_by_phase = {}
        for phase in phases:
            kept = set()
            for index, centre in enumerate(centres):
                if fits_some_span(centre + phase, half, spans):
                    kept.add(index)
            kept_by_phase[phase] = kept
        return kept_by_phase

    centres_x = [sx for sx, _sy in spots]
    centres_y = [sy for _sx, sy in spots]
    if profile_spans_x and profile_spans_y:
        x_ok = axis_filter(centres_x, dxs, half_x, profile_spans_x)
        y_ok = axis_filter(centres_y, dys, half_y, profile_spans_y)
        counts_x = {phase: len(kept) for phase, kept in x_ok.items()}
        counts_y = {phase: len(kept) for phase, kept in y_ok.items()}
    else:
        x_ok = {}
        y_ok = {}
        counts_x = {dx: len(spots) for dx in dxs}
        counts_y = {dy: len(spots) for dy in dys}

    corners = []
    for cdx in (dxs[0], dxs[-1]):
        for cdy in (dys[0], dys[-1]):
            if (cdx, cdy) not in corners:
                corners.append((cdx, cdy))
    for cdx, cdy in corners:
        evaluate(cdx, cdy)

    rest = [(dx, dy) for dx in dxs for dy in dys if (dx, dy) not in corners]
    rest.sort(key=lambda pair: -min(counts_x[pair[0]], counts_y[pair[1]]))
    for dx, dy in rest:
        if best_key is not None and min(counts_x[dx], counts_y[dy]) < best_key[0]:
            continue
        evaluate(dx, dy)
    return best if best is not None else (0.0, 0.0)


def preview(
    zone,
    aperture,
    strut,
    offx=0.0,
    offy=0.0,
    fill=None,
    whole_only=False,
    pattern="Square",
):
    """What the vent would be, without creating it - for live panel feedback."""
    pattern = pattern if pattern in PATTERNS else "Square"
    faces = _profile_faces(zone)
    polygons = _polygons_from_faces(faces, zone.Placement)
    pitch_x, pitch_y = _pattern_pitch(pattern, aperture, strut)
    if whole_only:
        dx, dy = _fit_offsets(faces, zone.Placement, aperture, pitch_x, pattern)
        offx += dx
        offy += dy
    spots, nx, ny = _centres(
        faces, zone.Placement, aperture, pitch_x, offx, offy, pattern
    )
    fill_polygons = _profile_polygons(fill) if fill is not None else []
    profile = _profile_area(polygons)
    full_area = _aperture_poly_area(pattern, aperture)
    whole_tol = max(1e-4, 1e-6 * full_area)
    kept = 0
    area = 0.0
    for cx, cy in spots:
        inside = _profile_area_in_aperture(polygons, pattern, aperture, cx, cy)
        if whole_only and inside < full_area - whole_tol:
            continue
        kept += 1
        open_part = inside
        if fill_polygons:
            covered = _profile_area_in_aperture(
                fill_polygons, pattern, aperture, cx, cy
            )
            open_part = max(0.0, open_part - covered)
        area += open_part
    x0, y0, x1, y1 = _extent(faces, zone.Placement)
    box = (x1 - x0) * (y1 - y0)
    return {
        "nx": nx,
        "ny": ny,
        "pitch": pitch_x,
        "pitch_x": pitch_x,
        "pitch_y": pitch_y,
        "pattern": pattern,
        "count": kept,
        "open": area,
        "box": box,
        "openness": (area / profile) if profile else 0.0,
        "profile": profile,
        "profiles": len(faces),
    }


def _grid(
    faces,
    placement,
    aperture,
    pitch,
    half,
    offx=0.0,
    offy=0.0,
    zmin=None,
    zmax=None,
    whole_only=False,
    pattern="Square",
):
    """Every aperture as a solid, laid out symmetrically about the profile."""
    if whole_only:
        dx, dy = _fit_offsets(faces, placement, aperture, pitch, pattern)
        offx += dx
        offy += dy
    spots, nx, ny = _centres(faces, placement, aperture, pitch, offx, offy, pattern)
    if whole_only:
        polygons = _polygons_from_faces(faces, placement)
        spots = [
            (cx, cy)
            for cx, cy in spots
            if _whole_in(polygons, cx, cy, aperture, pattern=pattern)
        ]
    solids = []
    for cx, cy in spots:
        low, high = (-half, half) if zmin is None else (zmin, zmax)
        face = _aperture_face(pattern, aperture)
        tool = face.extrude(App.Vector(0.0, 0.0, high - low))
        tool.Placement = placement.multiply(
            App.Placement(App.Vector(cx, cy, low), App.Rotation())
        )
        solids.append(tool)
    return solids, nx, ny


class Vent:
    """Proxy: recomputed by FreeCAD whenever a linked sketch or a property moves."""

    def __init__(self, obj):
        self.version = __version__
        obj.Proxy = self

    def execute(self, obj):
        base = obj.BaseFeature.Shape if obj.BaseFeature else None
        keep = base if base is not None else Part.Shape()
        if obj.Zone is None:
            obj.Shape = keep
            obj.Status = "no zone sketch"
            return
        try:
            normal = obj.Zone.Placement.Rotation.multVec(App.Vector(0, 0, 1))
            faces = _profile_faces(obj.Zone)
            main_face = max(faces, key=lambda face: face.Area)
            profile_area = sum(face.Area for face in faces)
            whole_only = bool(getattr(obj, "WholeOnly", False))
            pattern = _pattern_of(obj)
            # PropertyLength comes back as a Quantity; the maths below is in mm.
            aperture = float(obj.Aperture)
            pitch = aperture + float(obj.Strut)
            offx, offy = float(obj.OffsetX), float(obj.OffsetY)
            # Exact-input result cache: every upstream touch re-executes us, and
            # the whole-only fit alone cost 62.6 s on the rear panel. When base,
            # sketches and properties are provably unchanged, hand back the last
            # result instead of re-running the booleans (ThreadCut does the same).
            key = (
                _shape_fingerprint(base),
                _sketch_fingerprint(obj.Zone),
                _sketch_fingerprint(obj.Fill),
                round(aperture, 7),
                round(float(obj.Strut), 7),
                pattern,
                whole_only,
                round(offx, 7),
                round(offy, 7),
                round(float(obj.CutDepth), 7),
                round(float(obj.Overshoot), 7),
            )
            slot = (obj.Document.Name, obj.Name)
            hit = _RESULT_CACHE.get(slot)
            if (
                hit is not None
                and hit["key"] == key
                and str(hit["status"]).startswith("ok")
                and hit["shape"] is not None
                and not hit["shape"].isNull()
            ):
                obj.Shape = hit["shape"]
                obj.Grid = hit["grid"]
                obj.Depth = hit["depth"]
                obj.Openness = hit["openness"]
                obj.Removed = hit["removed"]
                obj.Status = hit["status"]
                return
            # Depth: the wall the zone sits on, measured - or the override.
            span = None
            thickness = 0.0
            depth = float(obj.CutDepth)
            if depth > 0.0:
                span = (-depth, depth)
                thickness = 2.0 * depth
            elif base is not None:
                found = _material_span(base, main_face.CenterOfMass, normal)
                if found is not None:
                    thickness = found[1] - found[0]
                    span = (found[0] - MARGIN, found[1] + MARGIN)
            if span is None:
                half = max(float(obj.Overshoot), 1.0)
                span = (-half, half)
                thickness = 2.0 * half
                obj.Depth = f"override {2 * half:.2f} mm"
            else:
                obj.Depth = f"{span[1] - span[0]:.2f} mm"
            reach = max(abs(span[0]), abs(span[1]))
            zone_solid = Part.makeCompound(
                [_prism(face, normal, reach) for face in faces]
            )
            solids, nx, ny = _grid(
                faces,
                obj.Zone.Placement,
                aperture,
                pitch,
                reach,
                offx,
                offy,
                span[0],
                span[1],
                whole_only,
                pattern,
            )
            if not solids:
                obj.Shape = keep
                obj.Status = "no apertures fit the zone"
                return
            # One compound tool instead of fusing every box into the next: the
            # cascade was N boolean ops and dominated the rebuild (27 boxes:
            # 0.17 s fused vs 0.06 s as a compound, same cut).
            cutter = Part.makeCompound(solids)
            if obj.Fill is not None:
                fill_faces = _profile_faces(obj.Fill)
                if fill_faces:
                    cutter = cutter.cut(
                        Part.makeCompound(
                            [_prism(face, normal, reach) for face in fill_faces]
                        )
                    )
            cutter = cutter.common(zone_solid)
            if not cutter.Solids:
                obj.Shape = keep
                obj.Status = "no apertures fit the zone"
                return
            if base is None:
                raise ValueError("no base solid - the Body's tip has no material")
            base_volume = base.Volume
            obj.Shape = base.cut(cutter)
            obj.Grid = f"{nx} x {ny}"
            # openness = the area actually cut / the profile's own area, so a
            # fill or an L both land on the truth rather than on the grid maths.
            cut = base_volume - obj.Shape.Volume
            obj.Openness = (
                round((cut / max(thickness, 1e-6)) / profile_area, 4)
                if profile_area > 0
                else 0.0
            )
            obj.Removed = round(cut, 2)
            obj.Status = "ok"
            _cache_put(
                _RESULT_CACHE,
                slot,
                {
                    "key": key,
                    "shape": obj.Shape,
                    "grid": obj.Grid,
                    "depth": obj.Depth,
                    "openness": obj.Openness,
                    "removed": obj.Removed,
                    "status": obj.Status,
                },
            )
        except Exception as exc:
            # Never wipe the Body because a sketch was mid-edit - and never let a
            # cached result stand in for a build that just failed.
            try:
                _RESULT_CACHE.pop((obj.Document.Name, obj.Name), None)
            except Exception:
                pass
            obj.Shape = keep
            obj.Status = f"failed: {exc}"
            App.Console.PrintWarning(f"VentFeature: {exc}\n")


def state_path():
    """Where the panel's last-used settings live, next to the other configs."""
    try:
        base = App.getUserConfigDir()
    except Exception:
        base = os.path.expanduser("~/.FreeCAD")
    try:
        os.makedirs(base, exist_ok=True)
    except Exception:
        pass
    return os.path.join(base, "VentFeature.json")


def load_state():
    try:
        with open(state_path(), "r") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def save_state(values):
    try:
        with open(state_path(), "w") as handle:
            json.dump(values, handle, indent=1, sort_keys=True)
        return True
    except Exception:
        return False


class VentViewProvider:
    """Minimal view provider for the feature.

    Without one, the object gets FreeCAD's bare default view provider, which has
    no getEditDialog - opening the feature from the tree then raises
    "<Exception> getEditDialog() not implemented" and the feature can draw as
    nothing at all even though its shape is fine.
    """

    def __init__(self, vobj):
        vobj.Proxy = self

    def attach(self, vobj):
        self.ViewObject = vobj
        self.Object = vobj.Object
        try:
            _ensure_pattern_property(self.Object)
        except Exception:
            pass

    def getIcon(self):
        return ""

    def getDisplayModes(self, obj):
        return ["Flat Lines", "Shaded"]

    def getDefaultDisplayMode(self):
        return "Flat Lines"

    def setDisplayMode(self, mode):
        return mode

    def getEditDialog(self, mode=0, create=False):
        # Implemented so double-clicking the feature does not raise; the panel
        # lives in VentFeature.FCMacro, so there is nothing to hand back here.
        return None

    def claimChildren(self):
        """Show the consumed zone/fill sketches under the feature, like a Pad."""
        obj = getattr(self, "Object", None)
        if obj is None and getattr(self, "ViewObject", None) is not None:
            obj = getattr(self.ViewObject, "Object", None)
        if obj is None:
            return []
        children = []
        for name in ("Zone", "Fill"):
            link = getattr(obj, name, None)
            if link is not None and link not in children:
                children.append(link)
        return children

    def doubleClicked(self, vobj):
        # Opens the panel on THIS feature rather than answering the double-click
        # with silence.
        try:
            show_panel(vobj.Object)
        except Exception as exc:
            App.Console.PrintWarning(f"VentFeature: {exc}\n")
        return True

    def __getstate__(self):
        return None

    def __setstate__(self, state):
        return None


def _solid_base(body):
    """The last feature in the Body that actually has solids to cut into.

    body.Tip is not good enough: adding the zone sketch to the Body makes the
    sketch the tip, and a sketch has no solids - the feature would then have no
    base at all, produce the bare cutter, and the Body would appear to lose its
    material entirely.
    """
    tip = body.Tip
    if tip is not None and getattr(tip, "Shape", None) is not None and tip.Shape.Solids:
        return tip
    for candidate in reversed(list(body.Group)):
        shape = getattr(candidate, "Shape", None)
        if shape is not None and shape.Solids:
            return candidate
    return None


def _pattern_of(obj):
    pattern = getattr(obj, "Pattern", DEFAULTS["Pattern"])
    return pattern if pattern in PATTERNS else "Square"


def _ensure_pattern_property(obj):
    if "Pattern" in obj.PropertiesList:
        return
    obj.addProperty("App::PropertyEnumeration", "Pattern", "Vent", "Aperture shape")
    obj.Pattern = list(PATTERNS)


def apply_values(obj, values):
    """Write panel values onto a feature."""
    obj.Aperture = values["Aperture"]
    obj.Strut = values["Strut"]
    obj.OffsetX = values["OffsetX"]
    obj.OffsetY = values["OffsetY"]
    if "Pattern" in values:
        _ensure_pattern_property(obj)
        pattern = values["Pattern"]
        obj.Pattern = pattern if pattern in PATTERNS else "Square"
    if "WholeOnly" in values:
        if "WholeOnly" not in obj.PropertiesList:
            obj.addProperty(
                "App::PropertyBool",
                "WholeOnly",
                "Vent",
                "Drop apertures clipped by the zone edge",
            )
        obj.WholeOnly = bool(values["WholeOnly"])
    if obj.Document:
        obj.Document.recompute()
    return obj


def _selected_sketches():
    import FreeCADGui as Gui

    picked = []
    for item in Gui.Selection.getSelectionEx():
        if item.Object.TypeId == "Sketcher::SketchObject":
            picked.append(item.Object)
    return picked


class VentTaskPanel:
    """Aperture, strut and the two nudges - with the outcome shown as you type.

    Built with `existing` it edits that feature instead of creating one; that is
    what double-clicking the feature in the tree does.
    """

    def __init__(self, existing=None):
        import FreeCADGui as Gui
        from PySide6 import QtWidgets

        self._gui = Gui
        self._existing = existing
        self.form = QtWidgets.QWidget()
        # FreeCAD docks this in the task sidebar, which is not tall. Without a
        # scroll area the last group is simply off the bottom of the panel with
        # nothing to hint that it exists - measured 761 px against a panel that
        # showed only the first two groups.
        _outer = QtWidgets.QVBoxLayout(self.form)
        _outer.setContentsMargins(0, 0, 0, 0)
        _scroll = QtWidgets.QScrollArea()
        _scroll.setWidgetResizable(True)
        _scroll.setFrameShape(QtWidgets.QFrame.NoFrame)
        _page = QtWidgets.QWidget()
        layout = QtWidgets.QVBoxLayout(_page)
        _scroll.setWidget(_page)
        _outer.addWidget(_scroll)

        box = QtWidgets.QGroupBox("Vent")
        form = QtWidgets.QFormLayout(box)

        def spin(low, high, value):
            widget = QtWidgets.QDoubleSpinBox()
            widget.setRange(low, high)
            widget.setDecimals(2)
            widget.setSingleStep(0.25)
            widget.setValue(value)
            return widget

        state = load_state()
        if existing is not None:
            _ensure_pattern_property(existing)
            state = {
                "Pattern": getattr(existing, "Pattern", DEFAULTS["Pattern"]),
                "Aperture": float(existing.Aperture),
                "Strut": float(existing.Strut),
                "OffsetX": float(existing.OffsetX),
                "OffsetY": float(existing.OffsetY),
                "WholeOnly": bool(getattr(existing, "WholeOnly", False)),
            }
        self.cb_pattern = QtWidgets.QComboBox()
        self.cb_pattern.addItems(PATTERNS)
        pattern = state.get("Pattern", DEFAULTS["Pattern"])
        if pattern not in PATTERNS:
            pattern = "Square"
        self.cb_pattern.setCurrentText(pattern)
        self.sp_ap = spin(
            0.5, 500.0, float(state.get("Aperture", DEFAULTS["Aperture"]))
        )
        self.sp_st = spin(0.2, 500.0, float(state.get("Strut", DEFAULTS["Strut"])))
        self.sp_ox = spin(-500.0, 500.0, float(state.get("OffsetX", 0.0)))
        self.sp_oy = spin(-500.0, 500.0, float(state.get("OffsetY", 0.0)))
        form.addRow("Pattern", self.cb_pattern)
        self.lbl_ap = QtWidgets.QLabel("Aperture mm")
        form.addRow(self.lbl_ap, self.sp_ap)
        form.addRow("Strut mm", self.sp_st)
        form.addRow("Offset X mm", self.sp_ox)
        form.addRow("Offset Y mm", self.sp_oy)
        layout.addWidget(box)

        self.chk_whole = QtWidgets.QCheckBox(
            "Whole apertures only (stop at the last full row/column)"
        )
        self.chk_whole.setChecked(bool(state.get("WholeOnly", DEFAULTS["WholeOnly"])))
        layout.addWidget(self.chk_whole)

        self.txt = QtWidgets.QLabel("")
        self.txt.setWordWrap(True)
        layout.addWidget(self.txt)

        self.note = QtWidgets.QLabel("")
        self.note.setWordWrap(True)
        self.note.setStyleSheet("color: gray;")
        layout.addWidget(self.note)

        for widget in (self.sp_ap, self.sp_st, self.sp_ox, self.sp_oy):
            widget.valueChanged.connect(self.refresh)
        self.chk_whole.toggled.connect(self.refresh)
        self.cb_pattern.currentTextChanged.connect(self._update_labels)
        self.cb_pattern.currentTextChanged.connect(self.refresh)
        self._update_labels()
        layout.addStretch(1)
        self.refresh()

    def _update_labels(self):
        suffix = {
            "Square": "side",
            "Round": "diameter",
            "Diamond": "diagonal",
            "Hex": "flat-to-flat",
        }.get(self.cb_pattern.currentText(), "size")
        self.lbl_ap.setText(f"Aperture ({suffix}) mm")

    def values(self):
        return {
            "Pattern": self.cb_pattern.currentText(),
            "Aperture": round(self.sp_ap.value(), 3),
            "Strut": round(self.sp_st.value(), 3),
            "OffsetX": round(self.sp_ox.value(), 3),
            "OffsetY": round(self.sp_oy.value(), 3),
            "WholeOnly": bool(self.chk_whole.isChecked()),
        }

    def _targets(self):
        if self._existing is not None:
            return self._existing.Zone, self._existing.Fill
        picks = _selected_sketches()
        return (picks[0] if picks else None, picks[1] if len(picks) > 1 else None)

    def refresh(self):
        zone, fill = self._targets()
        if zone is None:
            self.txt.setText(
                "Select the zone sketch\n(and a second one for the fill, if any)"
            )
            return
        try:
            p = preview(
                zone,
                self.sp_ap.value(),
                self.sp_st.value(),
                self.sp_ox.value(),
                self.sp_oy.value(),
                fill=fill,
                whole_only=self.chk_whole.isChecked(),
                pattern=self.cb_pattern.currentText(),
            )
        except Exception as exc:
            self.txt.setText(f"cannot preview: {exc}")
            return
        if abs(p["pitch_x"] - p["pitch_y"]) < 1e-9:
            pitch_text = f"{p['pitch_x']:7.2f} mm"
        else:
            pitch_text = f"{p['pitch_x']:6.2f} x {p['pitch_y']:.2f} mm"
        self.txt.setText(
            f"pitch   {pitch_text}\n"
            f"grid    {p['nx']:2d} x {p['ny']:<2d}   ({p['count']} apertures)\n"
            f"open    {p['open']:7.1f} of {p['profile']:.1f} mm2\n"
            f"        {100.0 * p['openness']:7.1f} % of the profile"
        )
        self.note.setText(
            f"zone  {zone.Name}  ({p['profiles']} profile"
            f"{'' if p['profiles'] == 1 else 's'})\n"
            f"fill  {fill.Name if fill else '(none)'}"
        )

    def getStandardButtons(self):
        from PySide6 import QtWidgets

        return QtWidgets.QDialogButtonBox.Ok | QtWidgets.QDialogButtonBox.Cancel

    def accept(self):
        doc = App.ActiveDocument
        values = self.values()
        if self._existing is not None:
            doc.openTransaction("Vent edit")
            try:
                apply_values(self._existing, values)
                doc.commitTransaction()
            except Exception as exc:
                doc.abortTransaction()
                self.txt.setText(f"ABORTED: {exc}")
                return
            save_state(values)
            self._gui.Control.closeDialog()
            return

        picks = _selected_sketches()
        if not picks:
            self.txt.setText(
                "Select the zone sketch first (and optionally a fill sketch)."
            )
            return
        body = None
        for sketch in picks:
            try:
                group = sketch.getParentGeoFeatureGroup()
            except Exception:
                group = None
            if group is not None and group.TypeId == "PartDesign::Body":
                body = group
                break
        if body is None:
            self.txt.setText("The sketches are not inside a PartDesign Body.")
            return
        doc.openTransaction("Vent feature")
        try:
            obj = make_feature(
                doc,
                body,
                picks[0],
                picks[1] if len(picks) > 1 else None,
                aperture=values["Aperture"],
                strut=values["Strut"],
                offx=values["OffsetX"],
                offy=values["OffsetY"],
                whole_only=values["WholeOnly"],
                pattern=values["Pattern"],
            )
            doc.commitTransaction()
        except Exception as exc:
            doc.abortTransaction()
            self.txt.setText(f"ABORTED: {exc}")
            return
        save_state(values)
        App.Console.PrintMessage(
            f"VentFeature: {obj.Name}, grid {obj.Grid}, {100.0 * obj.Openness:.1f}% open, removed {obj.Removed:.1f} mm3\n"
        )
        self._gui.Control.closeDialog()

    def reject(self):
        save_state(self.values())
        self._gui.Control.closeDialog()


def show_panel(existing=None):
    """Open the task panel - from the macro, or by double-clicking a feature."""
    import FreeCADGui as Gui

    # A second run must replace the open panel: FreeCAD otherwise leaves the old
    # instance docked and shows nothing new, which reads as "the button did nothing".
    try:
        Gui.Control.closeDialog()
    except Exception:
        pass
    panel = VentTaskPanel(existing)
    Gui.Control.showDialog(panel)
    return panel


def _hide_sketch(sketch):
    """Hide a sketch consumed by the feature, as PartDesign does for Pad/Pocket."""
    if sketch is None:
        return
    try:
        sketch.Visibility = False
    except Exception:
        pass
    try:
        view = getattr(sketch, "ViewObject", None)
        if view is not None:
            view.Visibility = False
    except Exception:
        pass


def make_feature(
    doc,
    body,
    zone,
    fill=None,
    aperture=None,
    strut=None,
    offx=0.0,
    offy=0.0,
    name="Vent",
    whole_only=False,
    pattern="Square",
):
    """Create the feature in a Body, taking the Body's current tip as its base."""
    obj = doc.addObject("PartDesign::FeaturePython", name)
    obj.addProperty(
        "App::PropertyLink", "Zone", "Vent", "Sketch holding the vent extent"
    )
    obj.addProperty(
        "App::PropertyLink", "Fill", "Vent", "Sketch where material must stay"
    )
    obj.addProperty("App::PropertyEnumeration", "Pattern", "Vent", "Aperture shape")
    obj.Pattern = list(PATTERNS)
    obj.addProperty("App::PropertyLength", "Aperture", "Vent", "Opening size")
    obj.addProperty(
        "App::PropertyLength", "Strut", "Vent", "Bar width between openings"
    )
    # PropertyDistance, not PropertyLength: the latter clamps negatives to 0.
    obj.addProperty(
        "App::PropertyDistance", "OffsetX", "Vent", "Nudge the grid along the zone X"
    )
    obj.addProperty(
        "App::PropertyDistance", "OffsetY", "Vent", "Nudge the grid along the zone Y"
    )
    obj.addProperty(
        "App::PropertyLength",
        "CutDepth",
        "Vent",
        "Cut this far either side of the sketch; 0 = measure the wall",
    )
    obj.addProperty(
        "App::PropertyLength",
        "Overshoot",
        "Vent",
        "Fallback reach when nothing is measured",
    )
    obj.addProperty(
        "App::PropertyBool",
        "WholeOnly",
        "Vent",
        "Drop apertures clipped by the zone edge",
    )
    obj.addProperty("App::PropertyString", "Grid", "Vent", "Columns x rows").Grid = ""
    obj.addProperty(
        "App::PropertyString", "Status", "Vent", "Last build result"
    ).Status = ""
    obj.addProperty(
        "App::PropertyString", "Depth", "Vent", "Measured cut depth"
    ).Depth = ""
    obj.addProperty(
        "App::PropertyFloat", "Openness", "Vent", "Open area / profile area"
    ).Openness = 0.0
    obj.addProperty(
        "App::PropertyFloat", "Removed", "Vent", "Volume removed"
    ).Removed = 0.0
    # Reported values: visible in the property view, but not editable - they are
    # computed by execute() and any hand-typed value would be overwritten.
    for prop in ("Grid", "Depth", "Openness", "Removed", "Status"):
        try:
            obj.setPropertyStatus(prop, "ReadOnly")
        except Exception:
            pass
    obj.Zone = zone
    obj.Fill = fill
    obj.Pattern = pattern if pattern in PATTERNS else "Square"
    obj.Aperture = aperture or DEFAULTS["Aperture"]
    obj.Strut = strut if strut is not None else DEFAULTS["Strut"]
    obj.OffsetX = offx
    obj.OffsetY = offy
    obj.CutDepth = 0.0
    obj.Overshoot = DEFAULTS["Overshoot"]
    obj.WholeOnly = bool(whole_only)
    base = _solid_base(body)
    if base is None:
        raise ValueError(
            f"body {body.Name} has no solid to cut into - add the wall first"
        )
    obj.BaseFeature = base
    Vent(obj)
    if App.GuiUp:
        VentViewProvider(obj.ViewObject)
    body.addObject(obj)
    _hide_sketch(zone)
    _hide_sketch(fill)
    doc.recompute()
    return obj


def _ours(obj):
    """True when the proxy is this module's Vent, at this version.

    Not `type(obj.Proxy) is Vent`: the launcher reloads the module on every
    launch, and a reload makes a new class object from identical source, so the
    identity test said "stale" every time and repair() rebound (and rebuilt)
    every feature in the document before the panel appeared.
    """
    proxy = obj.Proxy
    if proxy is None:
        return False
    kind = type(proxy)
    if kind.__name__ != "Vent" or kind.__module__ != __name__:
        return False
    return getattr(proxy, "version", None) == __version__


def repair(doc):
    """Re-attach the proxy to vent features that came back dead from a file load.

    FreeCAD blocks importing modules that are not FreeCAD or an installed addon
    while a document is restoring, so a feature made by a loose macro comes back
    with Proxy = None and a frozen shape. Calling this re-binds the class and the
    geometry rebuilds itself.
    """
    fixed = []
    for obj in doc.Objects:
        if obj.TypeId != "PartDesign::FeaturePython":
            continue
        if "Zone" not in obj.PropertiesList:
            continue
        if "Pattern" not in obj.PropertiesList:
            try:
                _ensure_pattern_property(obj)
            except Exception:
                pass
        if _ours(obj):
            continue
        Vent(obj)
        fixed.append(obj.Name)
    if fixed:
        doc.recompute()
    return fixed


if __name__ == "__main__":
    # FreeCAD runs a .py macro as __main__; this module has no entry point, so
    # running it looks like nothing happened. Say so instead of being silent.
    App.Console.PrintMessage(
        "VentFeature.py is the module, not the tool.\n"
        "Run VentFeature.FCMacro - that opens the task panel.\n"
    )
