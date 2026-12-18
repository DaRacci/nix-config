"""ThreadCut - printed internal threads as a parametric feature.

Draw a circle (or several) in a sketch on the face you want threaded, select that
sketch, and this creates one feature in the Body.

On an imported mesh there is no sketch to draw in, so circles can also be picked
straight off the model: select four short edges round a hole (or their vertices),
or one circular edge, and the sketch the feature needs is built from the fit.

The thread follows the sketch: move the circle and the thread moves, change its
diameter and the thread follows too, because nothing is baked - execute() re-reads
the geometry.

Nothing here is position-specific: the sketch supplies the centre, the axis and
the radius, so a wall, a boss, a lifted face or a rotated plane all behave the
same. There is no boss step and no drain: those are ops you do beforehand.

Parameters are ordinary properties, so any of them can carry an expression
(``=Spreadsheet.Pitch`` and so on).
"""

# FreeCAD raises generic exceptions from geometry and GUI calls.
# A macro must not take the application down, so broad catches are deliberate.
# ruff: noqa: BLE001, S110, S112

import json
import math
import os

import FreeCAD as App
import Mesh
import Part
import Sketcher

__version__ = "2026.12.18a"

PRESETS = [
    ("M5 x 0.8 (calibrated)", 5.18, 0.80, 4.20),
    ("M5 x 0.8 (ISO)", 5.00, 0.80, 4.13),
    ("M4 x 0.7", 4.00, 0.70, 3.24),
    ("M3 x 0.5", 3.00, 0.50, 2.46),
]
DEFAULTS = {
    "Major": 5.18,
    "Pitch": 0.80,
    "Length": 6.0,
    "Minor": 4.20,
    "ReliefDia": 6.0,
    "ReliefLen": 1.5,
    "DrainDia": 1.5,
}


# --------------------------------------------------------------- geometry
def rot_to(direction):
    """Rotation taking +Z onto `direction`."""
    d = App.Vector(direction)
    d.normalize()
    z = App.Vector(0, 0, 1)
    if (d - z).Length < 1e-9:
        return App.Rotation()
    if (d + z).Length < 1e-9:
        return App.Rotation(App.Vector(1, 0, 0), 180)
    axis = z.cross(d)
    axis.normalize()
    return App.Rotation(axis, math.degrees(z.getAngle(d)))


def cutter_inner_radius(major, pitch):
    """Innermost radius a helical cutter reaches (the sleeve it can leave)."""
    h = pitch * math.cos(math.radians(30))
    return major / 2.0 - 0.875 * h + 0.025 * pitch * math.sqrt(3.0)


def minor_from_major(major, pitch):
    """ISO internal-thread minor diameter, when Minor is left at 0."""
    return major - 1.0825 * pitch


def cutter_ridge(pitch, length, r_major, r_minor, seg=64):
    """Thread as a helical band subtracted from a cylinder.

    Mesh-based because OCC's boolean on a swept helix is both slow and, on some
    bodies, a segfault - the band is tessellated, welded, then cut once.
    """
    dz = pitch / float(seg)
    n = max(8, round(length / dz))
    dz = length / float(n)
    half = pitch * 0.25
    verts = []
    for i in range(n + 1):
        z = i * dz
        ang = 2.0 * math.pi * (z / pitch)
        ca, sa = math.cos(ang), math.sin(ang)
        for radius, offset in (
            (r_minor, 0.0),
            (r_major, half),
            (r_major, -half),
            (r_minor, 0.0),
        ):
            verts.append(App.Vector(radius * ca, radius * sa, z + offset))
    facets = []
    for i in range(n):
        a, b = i * 4, (i + 1) * 4
        for k in range(4):
            k2 = (k + 1) % 4
            facets.append((verts[a + k], verts[a + k2], verts[b + k2]))
            facets.append((verts[a + k], verts[b + k2], verts[b + k]))
    for k in range(1, 3):
        facets.append((verts[0], verts[k], verts[k + 1]))
        facets.append((verts[n * 4], verts[n * 4 + k + 1], verts[n * 4 + k]))
    mesh = Mesh.Mesh()
    mesh.addFacets(facets)
    mesh.removeDuplicatedPoints()
    mesh.removeDuplicatedFacets()
    shell = Part.Shape()
    shell.makeShapeFromMesh(mesh.Topology, 0.01)
    if not shell.Faces:
        raise ValueError("the helical band did not tessellate")
    # Part.Solid() on an open shell is an abort inside OCC, not an exception.
    if not shell.isClosed():
        raise ValueError(
            "the helical band came out open - refusing to build a solid from it"
        )
    return Part.makeCylinder(r_major, length).cut(Part.Solid(shell))


_CUTTER_CACHE = {}


def make_cutter(major, pitch, length, minor):
    """The thread ribbon, from the Fasteners workbench when it is installed.

    CreateInnerThreadCutter sweeps the thread PROFILE along a helix, so it is a
    thin ribbon (~26 mm3 for M5 x 6) meant to be cut into a bore. That is the
    right cutter: no tessellation, a real OCC solid, and it only removes thread
    material. The built-in band is the fallback, and it is a different tool - it
    removes the whole thread void including the bore.
    """
    key = (round(major, 5), round(pitch, 5), round(length, 5), round(minor, 5))
    if key in _CUTTER_CACHE:
        return _CUTTER_CACHE[key][0].copy(), _CUTTER_CACHE[key][1]
    try:
        import screw_maker

        cutter = screw_maker.Screw().CreateInnerThreadCutter(major, pitch, length)
        if cutter is not None and cutter.Solids:
            _CUTTER_CACHE[key] = (cutter, "fasteners")
            return cutter.copy(), "fasteners"
    except Exception:
        pass
    # Tessellating the band costs seconds; keep it, since the sketch moving asks
    # for the same thread again.
    band = cutter_ridge(pitch, length, major / 2.0, minor / 2.0)
    _CUTTER_CACHE[key] = (band, "ridge")
    return band.copy(), "ridge"


def hole_sites(sketch):
    """Every thread site in the sketch as (centre, axis, radius).

    A circle carries its own axis; a plain point takes the sketch's normal, which
    is what you want when the sketch sits on the face to be threaded. Points and
    circles can be mixed in one sketch.
    """
    sites = []
    for geo in sketch.Geometry:
        name = geo.__class__.__name__
        if name == "Circle":
            sites.append(
                (App.Vector(geo.Center), App.Vector(geo.Axis), float(geo.Radius))
            )
        elif name == "Point":
            sites.append((App.Vector(geo.X, geo.Y, geo.Z), App.Vector(0, 0, 1), 0.0))
    return sites


def hole_circles(sketch):
    """Kept for older callers: circles and points both count as a hole now."""
    return hole_sites(sketch)


def _unit(vector):
    """Unit vector. Base.Vector has normalize() in place, not normalized()."""
    vec = App.Vector(vector)
    vec.normalize()
    return vec


def _nearest_face_normal(shape, point):
    """Normal of the face closest to `point`, or None.

    The bounding-box prefilter is not a micro-optimisation. `distToShape` on
    every face of a 20k-face imported part is a multi-minute freeze on the GUI
    thread - indistinguishable from a crash from the outside, and it runs before
    the first cut. Rank by box distance, then let OCC measure the closest few.
    """
    centre = App.Vector(point)
    ranked = []
    for face in shape.Faces:
        box = face.BoundBox
        dx = max(box.XMin - centre.x, 0.0, centre.x - box.XMax)
        dy = max(box.YMin - centre.y, 0.0, centre.y - box.YMax)
        dz = max(box.ZMin - centre.z, 0.0, centre.z - box.ZMax)
        ranked.append((dx * dx + dy * dy + dz * dz, face))
    if not ranked:
        return None
    ranked.sort(key=lambda pair: pair[0])
    best = None
    for _gap, face in ranked[:24]:
        try:
            gap = face.distToShape(Part.Vertex(centre))[0]
        except Exception:
            continue
        if best is not None and gap >= best[0]:
            continue
        try:
            best = (gap, App.Vector(face.normalAt(0.5, 0.5)))
        except Exception:
            continue
    return None if best is None else _unit(best[1])


_TRIANGLE_CACHE = {}
# Two entries, not "as many as there are shapes". A 100k-triangle part is tens of
# MB of Python tuples, and every recompute of the base hands over a Shape with a
# new hashCode - an unbounded cache here grows until the machine swaps, and an
# OOM kill takes the whole desktop session with it, not just FreeCAD.
_TRIANGLE_CACHE_LIMIT = 2


def _cache_put(cache, key, value, limit=2):
    cache[key] = value
    while len(cache) > limit:
        cache.pop(next(iter(cache)))


def _triangles(shape, tol=0.05, max_faces=120000):
    """Triangulate a shape once, for the measurements below.

    `shape.common(edge)` is what these used to measure with, and it is a crash:
    it reaches BRepClass3d_SClassifier -> Extrema_ExtCC, which takes the whole
    process down on a complex imported solid - a mesh-converted part is exactly
    that. Tessellating and doing the arithmetic in Python cannot kill FreeCAD,
    and on a mesh it is a copy of triangles that already exist.
    """
    if len(shape.Faces) > max_faces:
        # Bigger than a measurement is worth: the callers all degrade to "no
        # idea", which keeps the geometry checkable by eye instead of spending
        # hundreds of MB to answer a question about a 6 mm thread.
        raise ValueError(f"{len(shape.Faces)} faces is too many to ray-cast")
    key = (shape.hashCode(), round(float(tol), 6), len(shape.Faces))
    hit = _TRIANGLE_CACHE.get(key)
    if hit is not None:
        return hit
    vertices, facets = shape.tessellate(tol)
    points = [(p.x, p.y, p.z) for p in vertices]
    faces = [(f[0], f[1], f[2]) for f in facets]
    box = [min(p[i] for p in points) for i in range(3)]
    box.extend(max(p[i] for p in points) for i in range(3))
    _cache_put(_TRIANGLE_CACHE, key, (points, faces, box), _TRIANGLE_CACHE_LIMIT)
    return points, faces, box


def _ray_triangle(origin, direction, p0, p1, p2):
    """Distance along the ray to the triangle, or None (Moller-Trumbore)."""
    e1 = p1 - p0
    e2 = p2 - p0
    h = direction.cross(e2)
    det = e1.dot(h)
    if abs(det) < 1e-12:
        return None
    inv = 1.0 / det
    s = origin - p0
    u = s.dot(h) * inv
    if u < 0.0 or u > 1.0:
        return None
    q = s.cross(e1)
    v = direction.dot(q) * inv
    if v < 0.0 or u + v > 1.0:
        return None
    return e2.dot(q) * inv


def _crossings(points, faces, low, high, origin, step, length):
    """Distances along the ray at which it meets a triangle.

    Crossings that land on the same point - two triangles sharing an edge - are
    folded together, or the parity below flips on a seam and the answer comes
    back inside-out.
    """
    hits = []
    for a, b, c in faces:
        p0 = App.Vector(points[a])
        p1 = App.Vector(points[b])
        p2 = App.Vector(points[c])
        if (
            min(p0.x, p1.x, p2.x) > high[0]
            or max(p0.x, p1.x, p2.x) < low[0]
            or min(p0.y, p1.y, p2.y) > high[1]
            or max(p0.y, p1.y, p2.y) < low[1]
            or min(p0.z, p1.z, p2.z) > high[2]
            or max(p0.z, p1.z, p2.z) < low[2]
        ):
            continue
        hit = _ray_triangle(origin, step, p0, p1, p2)
        # A crossing at the origin is the surface the ray starts on; which side
        # of it we are on is settled by _inside(), so it is not a crossing.
        if hit is not None and 1e-4 < hit <= length:
            hits.append(hit)
    hits.sort()
    folded = []
    for hit in hits:
        if not folded or hit - folded[-1] > 1e-4:
            folded.append(hit)
    return folded


_INSIDE_CACHE = {}


def _inside(shape, point, tol=0.05):
    """True when the point is inside the solid, by parity along one fixed ray.

    The ray has to be counted to outside the shape, so it cannot be
    bounding-box filtered - but the answer only depends on the point, and
    every caller asks about the same handful of points, so it is cached.
    """
    key = (
        shape.hashCode(),
        round(point.x, 4),
        round(point.y, 4),
        round(point.z, 4),
        round(float(tol), 6),
    )
    hit = _INSIDE_CACHE.get(key)
    if hit is not None:
        return hit
    try:
        points, faces, box = _triangles(shape, tol)
    except Exception:
        return False
    step = _unit(App.Vector(0.13, 0.71, -0.69))
    size = math.sqrt(sum((box[i + 3] - box[i]) ** 2 for i in range(3))) + 1.0
    count = 0
    for a, b, c in faces:
        gap = _ray_triangle(
            point,
            step,
            App.Vector(points[a]),
            App.Vector(points[b]),
            App.Vector(points[c]),
        )
        if gap is not None and 0.0 < gap <= size:
            count += 1
    answer = (count % 2) == 1
    _cache_put(_INSIDE_CACHE, key, answer, 64)
    return answer


def _solid_spans(shape, origin, direction, length, tol=0.05):
    """Intervals of the ray that lie inside the solid.

    Parity of the crossings: a watertight solid is entered and left an even
    number of times - but only if the ray starts outside, which is why the start
    point is tested first. A mesh with holes in it can still misreport; that is
    the trade against `shape.common()`, which does not report at all, it dies.
    """
    try:
        points, faces, box = _triangles(shape, tol)
    except Exception:
        return []
    start_point = App.Vector(origin)
    step = _unit(direction)
    end = start_point + step * length
    low = [min(start_point[i], end[i]) for i in range(3)]
    high = [max(start_point[i], end[i]) for i in range(3)]
    for i in range(3):
        if high[i] < box[i] - 0.05 or low[i] > box[i + 3] + 0.05:
            return []
    hits = _crossings(points, faces, low, high, start_point, step, length)
    # Asked a hair along the ray, so a start point sitting exactly on a face
    # answers "is there material that way" instead of flipping a coin.
    inside = _inside(shape, start_point + step * 1e-4, tol)
    spans = []
    start = 0.0 if inside else None
    for hit in hits:
        if inside:
            spans.append((start, hit))
            inside = False
            start = None
        else:
            start = hit
            inside = True
    if inside and start is not None and length > start:
        spans.append((start, length))
    return spans


def _material_length(shape, point, direction, length):
    """How much solid sits ahead of `point` along `direction`, up to `length`."""
    return sum(hi - lo for lo, hi in _solid_spans(shape, point, direction, length))


def drill_axis(shape, point, sketch_normal, length):
    """Which way to drill.

    A sketch drawn on a plane rather than on a face keeps whatever normal it was
    created with - on a wall that is often ALONG the wall, so the thread cuts a
    groove inside the material and the hole it was meant to open stays full. If
    the sketch normal does not agree with the face nearest the sketch point, the
    face wins; then the direction with more material ahead is taken.
    """
    axis = _unit(sketch_normal)
    face_normal = _nearest_face_normal(shape, point)
    if face_normal is not None and abs(abs(axis.dot(face_normal)) - 1.0) > 0.03:
        axis = face_normal
    ahead = _material_length(shape, point, axis, length)
    behind = _material_length(shape, point, -axis, length)
    return axis if ahead >= behind else -axis


def _into_material(shape, point, normal):
    """Point the axis at the material, not at fresh air."""
    centre = App.Vector(shape.BoundBox.Center)
    return normal if (centre - point).dot(normal) >= 0 else normal * -1.0


def _exit_distance(shape, start, direction, reach):
    """Distance to where the material ends along `direction`, or None."""
    spans = _solid_spans(shape, start, direction, reach)
    if not spans:
        return None
    low, high = spans[0]
    if low > 0.5 or high >= reach - 0.5:
        return None
    return high


def find_drain(shape, start, axis, reach=40.0):
    """A direction in which a drain from the thread's end actually exits.

    Straight on first, then radially, so a blind hole in a thin wall drains out
    of the side rather than nowhere.
    """
    axis = _unit(axis)
    ref = App.Vector(1, 0, 0) if abs(axis.x) < 0.9 else App.Vector(0, 1, 0)
    u = _unit(ref.cross(axis))
    v = _unit(axis.cross(u))
    candidates = [axis, -axis]
    for i in range(8):
        angle = math.radians(45.0 * i)
        candidates.append(_unit(u * math.cos(angle) + v * math.sin(angle)))
    for vec in candidates:
        went = _exit_distance(shape, start, vec, reach)
        if went is not None:
            return vec, went
    return None


def thread_count(length, pitch):
    return math.floor(length / pitch + 1e-9)


# ------------------------------------------------------------------ picking
# A thread site does not have to be drawn. On an imported mesh there is no
# sketch to draw in, and often no circular edge either: a tessellated bore is a
# ring of short straight edges, so the only thing clickable is four of those or
# their corner vertices. Those ends lie on the true circle, so a least-squares
# fit recovers centre, axis and radius, and the sketch the feature insists on is
# then built from the fit - the pick is an input, not a second code path.


def _solve3(rows, rhs):
    """Solve a 3x3 system by elimination with partial pivoting."""
    work = [[float(rows[r][c]) for c in range(3)] + [float(rhs[r])] for r in range(3)]
    for col in range(3):
        pivot = col
        for row in range(col + 1, 3):
            if abs(work[row][col]) > abs(work[pivot][col]):
                pivot = row
        if abs(work[pivot][col]) < 1e-12:
            raise ValueError("the picked points are collinear")
        work[col], work[pivot] = work[pivot], work[col]
        for row in range(col + 1, 3):
            factor = work[row][col] / work[col][col]
            for c in range(col, 4):
                work[row][c] -= factor * work[col][c]
    out = [0.0, 0.0, 0.0]
    for row in (2, 1, 0):
        total = work[row][3]
        for c in range(row + 1, 3):
            total -= work[row][c] * out[c]
        out[row] = total / work[row][row]
    return out


def fit_circle(points):
    """Circle through picked points: (centre, normal, radius, spread).

    `spread` is how far the worst pick sits off the fitted circle, so a
    selection that is not one hole reports a number instead of quietly cutting a
    thread in the wrong place. No numpy: a 3x3 solve is a few lines and this
    module must run under freecadcmd too.
    """
    pts = [App.Vector(p) for p in points]
    if len(pts) < 3:
        raise ValueError(f"need at least 3 points, got {len(pts)}")
    middle = App.Vector(0, 0, 0)
    for point in pts:
        middle = middle + point
    middle.multiply(1.0 / len(pts))
    # Plane from the widest triangle we can make: points round a bore give a
    # stable normal, two edges of the same chord do not.
    first = max(pts, key=lambda p: (p - middle).Length)
    second = max(pts, key=lambda p: (p - first).Length)
    spans = [(second - first).cross(point - first) for point in pts]
    best = max(spans, key=lambda vector: vector.Length)
    if best.Length < 1e-9:
        raise ValueError("the picked points are collinear")
    normal = _unit(best)
    e1 = _unit(second - first)
    e2 = _unit(normal.cross(e1))
    rows = [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
    rhs = [0.0, 0.0, 0.0]
    for point in pts:
        offset = point - middle
        x = offset.dot(e1)
        y = offset.dot(e2)
        coeffs = (2.0 * x, 2.0 * y, 1.0)
        value = x * x + y * y
        for i in range(3):
            for j in range(3):
                rows[i][j] += coeffs[i] * coeffs[j]
            rhs[i] += coeffs[i] * value
    cx, cy, const = _solve3(rows, rhs)
    squared = const + cx * cx + cy * cy
    if squared <= 0.0:
        raise ValueError("the picked points do not lie on a circle")
    radius = math.sqrt(squared)
    centre = middle + e1 * cx + e2 * cy
    spread = max(abs((point - centre).Length - radius) for point in pts)
    return centre, normal, radius, spread


def circle_from_edge(edge):
    """(centre, normal, radius) when one closed circular edge was picked."""
    try:
        curve = edge.Curve
        if edge.isClosed() and hasattr(curve, "Radius"):
            return App.Vector(curve.Center), App.Vector(curve.Axis), float(curve.Radius)
    except Exception:
        pass
    return None


def _label(obj):
    return str(getattr(obj, "Label", None) or getattr(obj, "Name", "?"))


def _mouth_normal(shape, elements, normal):
    """The rim face's own outward normal, or None.

    A picked rim element lies on the mouth face as well as on the bore wall,
    and the mouth face points out of the part - which settles which way the
    thread has to run. On an imported mesh the mouth is a fan of triangles, so
    the area-weighted sum of the ones parallel to the fitted plane is taken.
    """
    want = _unit(normal)
    total = App.Vector(0, 0, 0)
    for element in elements:
        try:
            parents = shape.ancestorsOfType(element, Part.Face)
        except Exception:
            continue
        for face in parents:
            try:
                face_normal = App.Vector(face.normalAt(0.5, 0.5))
            except Exception:
                continue
            if abs(face_normal.dot(want)) < 0.95:
                continue
            weight = face.Area if face.Area > 0.0 else 1.0
            total = total + face_normal * weight
    if total.Length < 1e-9:
        return None
    return _unit(total)


def _two_clusters(points):
    """Split a bag of points in two by distance, or None if that fails."""
    middle = App.Vector(0, 0, 0)
    for point in points:
        middle = middle + point
    middle.multiply(1.0 / len(points))
    seed_a = max(points, key=lambda p: (p - middle).Length)
    seed_b = max(points, key=lambda p: (p - seed_a).Length)
    if (seed_b - seed_a).Length < 1e-6:
        return None
    centres = [App.Vector(seed_a), App.Vector(seed_b)]
    groups = ([], [])
    for _ in range(12):
        groups = ([], [])
        for point in points:
            near_a = (point - centres[0]).Length
            near_b = (point - centres[1]).Length
            groups[0 if near_a <= near_b else 1].append(point)
        if not groups[0] or not groups[1]:
            return None
        moved = 0.0
        for index in (0, 1):
            average = App.Vector(0, 0, 0)
            for point in groups[index]:
                average = average + point
            average.multiply(1.0 / len(groups[index]))
            moved += (average - centres[index]).Length
            centres[index] = average
        if moved < 1e-9:
            break
    if len(groups[0]) < 3 or len(groups[1]) < 3:
        return None
    return [list(groups[0]), list(groups[1])]


def _fit_or_split(points, tol, depth=0):
    """Sites from a bag of points: one circle if they make one, else two."""
    unique = []
    for point in points:
        if not any((point - other).Length < 1e-6 for other in unique):
            unique.append(point)
    if len(unique) < 3:
        return None, (
            f"{len(unique)} point(s) - pick 4 edges round the circle, or 1 full "
            "circular edge"
        )
    try:
        centre, normal, radius, spread = fit_circle(unique)
    except ValueError as exc:
        return None, str(exc)
    # Three picks fit any circle exactly; from five up this catches a selection
    # that is not one hole at all.
    limit = max(tol, 0.02 * radius)
    if spread <= limit:
        return [
            {"centre": centre, "normal": normal, "radius": radius, "spread": spread}
        ], ""
    if depth >= 2:
        return None, (
            f"picks are {spread:.2f} mm off one circle - pick the edges of one "
            "hole at a time"
        )
    halves = _two_clusters(unique)
    if halves is None:
        return None, (
            f"picks are {spread:.2f} mm off one circle - pick the edges of one "
            "hole at a time"
        )
    found = []
    for half in halves:
        sites, why = _fit_or_split(half, tol, depth + 1)
        if not sites:
            return None, why
        found.extend(sites)
    return found, ""


def _midpoint(element):
    """A picked element's own point: vertices have no centre of mass."""
    if element.ShapeType == "Vertex":
        return App.Vector(element.Point)
    return App.Vector(element.CenterOfMass)


def _note(site):
    return "{}: O{:.2f} at ({:.2f}, {:.2f}, {:.2f}), spread {:.3f} mm".format(
        site["from"],
        2.0 * site["radius"],
        site["centre"].x,
        site["centre"].y,
        site["centre"].z,
        site["spread"],
    )


def sites_from_selection(selection, tol=0.4):
    """Thread sites from picked sub-elements: (sites, notes).

    `selection` is a sequence of (object, [sub-element names]) - what
    Gui.Selection.getSelectionEx() holds, passed in so this runs headless. One
    closed circular edge is read directly; anything else contributes its edge
    ends and any picked vertices to the fit. Several objects and several rims
    can be picked at once, and the panel accumulates picks across presses.
    """
    sites = []
    notes = []
    for obj, names in selection:
        shape = getattr(obj, "Shape", None)
        if shape is None:
            notes.append(f"{_label(obj)} has no shape")
            continue
        edges = []
        vertices = []
        for name in names:
            try:
                element = shape.getElement(name)
            except Exception:
                notes.append(f"{_label(obj)}: {name} not found")
                continue
            if element.ShapeType == "Vertex":
                vertices.append(element)
            elif element.ShapeType == "Edge":
                edges.append(element)
            else:
                notes.append(
                    f"{_label(obj)}: {name} is a {element.ShapeType} - pick edges or vertices"
                )

        direct = circle_from_edge(edges[0]) if len(edges) == 1 else None
        if direct is not None:
            site = {
                "centre": direct[0],
                "normal": direct[1],
                "radius": direct[2],
                "spread": 0.0,
                "from": _label(obj),
            }
            site["outward"] = _mouth_normal(shape, edges, site["normal"])
            sites.append(site)
            notes.append(_note(site))
            continue

        points = []
        for edge in edges:
            points.append(App.Vector(edge.Vertexes[0].Point))
            points.append(App.Vector(edge.Vertexes[-1].Point))
        for vertex in vertices:
            points.append(App.Vector(vertex.Point))
        if not points:
            notes.append(f"{_label(obj)}: nothing picked on it")
            continue
        found, why = _fit_or_split(points, tol)
        if not found:
            notes.append(f"{_label(obj)}: {why}")
            continue
        elements = edges + vertices
        for site in found:
            site["from"] = _label(obj)
            # Only this rim's own faces can say which way is out of the part.
            reach = 1.6 * site["radius"] + 1.0
            near = [
                el for el in elements if (_midpoint(el) - site["centre"]).Length < reach
            ]
            site["outward"] = _mouth_normal(shape, near, site["normal"])
            sites.append(site)
            notes.append(_note(site))
    return sites, notes


# ------------------------------------------------------------------ feature
def _solid_base(body):
    """The last feature in the Body that actually has solids to cut into."""
    tip = body.Tip
    if tip is not None and getattr(tip, "Shape", None) is not None and tip.Shape.Solids:
        return tip
    for candidate in reversed(list(body.Group)):
        shape = getattr(candidate, "Shape", None)
        if shape is not None and shape.Solids:
            return candidate
    # An un-recomputed base feature has no Tip yet, but it is still the solid.
    base = getattr(body, "BaseFeature", None)
    if (
        base is not None
        and getattr(base, "Shape", None) is not None
        and base.Shape.Solids
    ):
        return base
    return None


# ------------------------------------------------------------ result cache
# FreeCAD re-executes this feature whenever anything upstream is touched - and a
# spreadsheet edit touches every object downstream of it, so an unrelated cell
# costs a full thread rebuild. Nothing in execute() depends on *when* it runs, so
# remember the last result and hand it back when the inputs are provably the same.
#
# The key is exact, not approximate: `Shape.hashCode()` is OCC's own topology
# hash (measured 3 ms on the 6-face pad here, against 1.7 s to rebuild), so a
# base that changed at all - a moved hole included, which keeps volume, face
# count and bounding box identical - misses the cache and rebuilds.
_RESULT_CACHE = {}


def _shape_fingerprint(shape):
    """Exact identity for a solid; None when there is nothing to hash."""
    if shape is None:
        return None
    try:
        if shape.isNull():
            return None
        return shape.hashCode()
    except Exception:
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


def _site_key(holes, placement):
    """Where the threads go: every centre, axis and radius, plus the placement."""
    sites = [
        (
            round(centre.x, 7),
            round(centre.y, 7),
            round(centre.z, 7),
            round(axis.x, 7),
            round(axis.y, 7),
            round(axis.z, 7),
            round(radius, 7),
        )
        for centre, axis, radius in holes
    ]
    rot = placement.Rotation
    base = placement.Base
    return (
        tuple(sites),
        round(base.x, 7),
        round(base.y, 7),
        round(base.z, 7),
        round(rot.Q[0], 7),
        round(rot.Q[1], 7),
        round(rot.Q[2], 7),
        round(rot.Q[3], 7),
    )


def clear_cache(doc=None):
    """Drop remembered results, so the next recompute rebuilds for real.

    Also drops the triangulations: they are the biggest thing this module holds
    (megabytes per part) and nothing needs them once the result cache is gone.
    """
    _TRIANGLE_CACHE.clear()
    _INSIDE_CACHE.clear()
    if doc is None:
        _RESULT_CACHE.clear()
        return
    for slot in [s for s in _RESULT_CACHE if s[0] == doc.Name]:
        del _RESULT_CACHE[slot]


class ThreadCut:
    """Proxy: rebuilds the thread from the sketch on every recompute."""

    def __init__(self, obj):
        obj.Proxy = self
        # Stamped so repair() can tell "same code, new class object" from "new
        # code". importlib.reload() replaces the class, so the launcher's
        # `type(obj.Proxy) is not ThreadCut` was true after every launch - it
        # rebound every feature and recomputed the document with a cold cache,
        # which is a full thread rebuild per feature before the panel even opens.
        self.version = __version__

    def execute(self, obj):
        base = obj.BaseFeature.Shape if obj.BaseFeature else None
        keep = base if base is not None else Part.Shape()
        if base is None or obj.Hole is None:
            obj.Shape = keep
            obj.Status = "no base or no hole sketch"
            return
        try:
            major = float(obj.Major)
            pitch = float(obj.Pitch)
            length = float(obj.Length)
            minor = float(obj.Minor) or minor_from_major(major, pitch)
            # OCC aborts the process on a zero-radius cylinder or a degenerate
            # sweep; refuse the numbers here where it is still catchable.
            if not 0.0 < major <= 100.0 or not 0.0 < pitch <= 20.0:
                raise ValueError(
                    f"thread size out of range: major {major:.2f} pitch {pitch:.2f}"
                )
            if not 0.0 < length <= 500.0:
                raise ValueError(f"length {length:.2f} is out of range")
            if minor >= major:
                raise ValueError(
                    f"minor O{minor:.2f} is not smaller than major O{major:.2f}"
                )
            if thread_count(length, pitch) < 1:
                raise ValueError(
                    f"length {length:.2f} is shorter than one turn of {pitch:.2f}"
                )
            holes = hole_sites(obj.Hole)
            if not holes:
                raise ValueError(f"sketch {obj.Hole.Name} has no circles or points")
            placement = obj.Hole.Placement
            bore = float(obj.Bore)
            # The ribbon only cuts thread material, so the bore is always cleared
            # to the cutter's inner radius - otherwise a sleeve of the old hole
            # survives between the bore wall and the thread. Measured: the inner
            # radius is 2.018 mm for M5.18 x 0.8, not minor/2 = 2.1.
            clear_r = max(bore, 2.0 * (cutter_inner_radius(major, pitch) + 0.02)) / 2.0
            # makeCylinder() with a zero radius aborts the process, so the
            # relief has to have a diameter as well as a length.
            relief = (
                bool(obj.Relief)
                and float(obj.ReliefLen) > 0.0
                and float(obj.ReliefDia) > 0.0
            )
            drain = bool(obj.Drain) and float(obj.DrainDia) > 0.0
            # Everything below this line is expensive: per hole, a handful of
            # ray casts against the tessellation to find the surface and the
            # drain (they were `shape.common(line)` booleans, which segfault).
            # Only do it when the inputs really moved.
            key = (
                obj.Hole.Name,
                round(major, 7),
                round(pitch, 7),
                round(length, 7),
                round(minor, 7),
                round(bore, 7),
                relief,
                round(float(obj.ReliefDia), 7),
                round(float(obj.ReliefLen), 7),
                drain,
                round(float(obj.DrainDia), 7),
                round(float(obj.Axis.x), 7),
                round(float(obj.Axis.y), 7),
                round(float(obj.Axis.z), 7),
                _site_key(holes, placement),
                _shape_fingerprint(base),
            )
            slot = (obj.Document.Name, obj.Name)
            hit = _RESULT_CACHE.get(slot)
            if hit is not None and hit["key"] == key and hit["status"].startswith("ok"):
                obj.Shape = hit["shape"]
                obj.Holes = hit["holes"]
                obj.Threads = hit["threads"]
                obj.Removed = hit["removed"]
                obj.Status = hit["status"]
                return
            tools = []
            modes = set()
            notes = []
            for centre, sketch_axis, _radius in holes:
                where = placement.multVec(centre)
                wanted = App.Vector(obj.Axis)
                if wanted.Length > 1e-9:
                    axis = _unit(wanted)
                    ahead = _material_length(base, where, axis, length)
                    behind = _material_length(base, where, -axis, length)
                    axis = axis if ahead >= behind else -axis
                else:
                    axis = drill_axis(
                        base, where, placement.Rotation.multVec(sketch_axis), length
                    )
                # The sketch may sit on the surface or inside the material; the
                # run has to start at the surface or the mouth of the hole keeps
                # a cap of material over it.
                back = _material_length(base, where, -axis, 50.0)
                entry = where - axis * back
                place = App.Placement(entry, rot_to(axis))
                far = entry + axis * length

                tool, mode = make_cutter(major, pitch, length, minor)
                modes.add(mode)
                tool.Placement = place
                tools.append(tool)

                # Runs from just outside the surface to the thread's far end -
                # not `back + length`, which would clear a second time past it.
                deep = _material_length(base, entry, axis, length)
                if deep < length - 0.05:
                    if deep > 0.05:
                        notes.append(f"blind: {deep:.1f} of {length:.1f} mm")
                    else:
                        # No material on the axis at all: the bore is already
                        # open, which is what a picked hole looks like.
                        notes.append("bore already open")
                clearing = Part.makeCylinder(clear_r, length + 0.4)
                clearing.Placement = App.Placement(entry - axis * 0.2, rot_to(axis))
                tools.append(clearing)

                if relief:
                    beyond = Part.makeCylinder(
                        float(obj.ReliefDia) / 2.0, float(obj.ReliefLen)
                    )
                    beyond.Placement = App.Placement(far, rot_to(axis))
                    tools.append(beyond)

                if drain:
                    got = find_drain(base, far, axis)
                    if got is not None:
                        vec, went = got
                        pipe = Part.makeCylinder(float(obj.DrainDia) / 2.0, went + 0.3)
                        pipe.Placement = App.Placement(far, rot_to(vec))
                        tools.append(pipe)
                        notes.append(f"drain {went:.1f} mm")
                    else:
                        notes.append("drain skipped (no open face)")

            cutter = [tool for tool in tools if _usable_tool(tool)]
            if not cutter:
                raise ValueError("no cutter survived the checks - nothing to cut with")
            # One multi-tool cut rather than fusing the tools first: the ribbon
            # and the clearing cylinder overlap, and fusing overlapping solids
            # into an intermediate is where OCC produces an invalid body that
            # segfaults the *next* boolean instead of failing.
            shape = base.cut(cutter)
            if len(base.Faces) < 2000 and not shape.isValid():
                raise ValueError(
                    "the cut produced an invalid solid - kept the previous shape"
                )
            if not shape.Solids:
                raise ValueError("the cut removed the whole body")
            obj.Shape = shape
            obj.Holes = len(holes)
            obj.Threads = thread_count(length, pitch)
            obj.Removed = round(base.Volume - obj.Shape.Volume, 3)
            detail = ", ".join(notes)
            obj.Status = "ok ({} cutter){}".format(
                "+".join(sorted(modes)),
                " - " + detail if detail else "",
            )
            _RESULT_CACHE[slot] = {
                "key": key,
                "shape": obj.Shape,
                "holes": len(holes),
                "threads": thread_count(length, pitch),
                "removed": obj.Removed,
                "status": obj.Status,
            }
        except Exception as exc:
            # Never wipe the Body because a sketch was mid-edit - and never let a
            # cached result stand in for a build that just failed.
            _RESULT_CACHE.pop((obj.Document.Name, obj.Name), None)
            obj.Shape = keep
            obj.Status = f"failed: {exc}"
            App.Console.PrintWarning(f"ThreadCut: {exc}\n")


class ThreadCutViewProvider:
    """Minimal view provider, so opening the feature does not raise."""

    def __init__(self, vobj):
        vobj.Proxy = self

    def attach(self, vobj):
        self.ViewObject = vobj
        self.Object = vobj.Object

    def getIcon(self):
        return ""

    def getDisplayModes(self, obj):
        return ["Flat Lines", "Shaded"]

    def getDefaultDisplayMode(self):
        return "Flat Lines"

    def setDisplayMode(self, mode):
        return mode

    def getEditDialog(self, mode=0, create=False):
        return None

    def claimChildren(self):
        """Show the consumed hole sketch under the feature, like a Pad."""
        obj = getattr(self, "Object", None)
        if obj is None and getattr(self, "ViewObject", None) is not None:
            obj = getattr(self.ViewObject, "Object", None)
        hole = getattr(obj, "Hole", None) if obj is not None else None
        return [hole] if hole is not None else []

    def doubleClicked(self, vobj):
        try:
            show_panel(vobj.Object)
        except Exception as exc:
            App.Console.PrintWarning(f"ThreadCut: {exc}\n")
        return True

    def __getstate__(self):
        return None

    def __setstate__(self, state):
        return None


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
    hole,
    major=None,
    pitch=None,
    length=None,
    minor=None,
    bore=None,
    axis=None,
    name="Threads",
):
    obj = doc.addObject("PartDesign::FeaturePython", name)
    obj.addProperty(
        "App::PropertyLink", "Hole", "Thread", "Sketch whose circles are the holes"
    )
    obj.addProperty("App::PropertyLength", "Major", "Thread", "Thread major diameter")
    obj.addProperty("App::PropertyLength", "Pitch", "Thread", "Thread pitch")
    obj.addProperty("App::PropertyLength", "Length", "Thread", "Threaded length")
    obj.addProperty(
        "App::PropertyLength",
        "Minor",
        "Thread",
        "Minor diameter; 0 derives it from major and pitch",
    )
    obj.addProperty(
        "App::PropertyLength",
        "Bore",
        "Thread",
        "Bore to cut first; 0 assumes the hole already exists",
    )
    obj.addProperty(
        "App::PropertyVector",
        "Axis",
        "Thread",
        "Drill direction; zero means take it from the sketch and the surface",
    )
    obj.addProperty(
        "App::PropertyBool",
        "Relief",
        "Thread",
        "Cut a relief cylinder behind the thread",
    )
    obj.addProperty("App::PropertyLength", "ReliefDia", "Thread", "Relief diameter")
    obj.addProperty("App::PropertyLength", "ReliefLen", "Thread", "Relief length")
    obj.addProperty(
        "App::PropertyBool", "Drain", "Thread", "Cut a drain that reaches an open face"
    )
    obj.addProperty("App::PropertyLength", "DrainDia", "Thread", "Drain diameter")
    obj.addProperty("App::PropertyInteger", "Holes", "Thread", "Holes found").Holes = 0
    obj.addProperty(
        "App::PropertyInteger", "Threads", "Thread", "Turns over the length"
    ).Threads = 0
    obj.addProperty(
        "App::PropertyFloat", "Removed", "Thread", "Volume removed"
    ).Removed = 0.0
    obj.addProperty(
        "App::PropertyString", "Status", "Thread", "Last build result"
    ).Status = ""
    for readonly in ("Holes", "Threads", "Removed", "Status"):
        try:
            obj.setPropertyStatus(readonly, "ReadOnly")
        except Exception:
            pass
    obj.Hole = hole
    obj.Major = DEFAULTS["Major"] if major is None else major
    obj.Pitch = DEFAULTS["Pitch"] if pitch is None else pitch
    obj.Length = DEFAULTS["Length"] if length is None else length
    obj.Minor = DEFAULTS["Minor"] if minor is None else minor
    obj.Bore = (DEFAULTS["Minor"] if minor is None else minor) if bore is None else bore
    obj.Axis = App.Vector(0, 0, 0) if axis is None else App.Vector(axis)
    obj.Relief = False
    obj.ReliefDia = DEFAULTS["ReliefDia"]
    obj.ReliefLen = DEFAULTS["ReliefLen"]
    obj.Drain = True
    obj.DrainDia = DEFAULTS["DrainDia"]
    base = _solid_base(body)
    if base is None:
        raise ValueError(
            f"body {body.Name} has no solid to cut into - add the wall first"
        )
    obj.BaseFeature = base
    ThreadCut(obj)
    if App.GuiUp:
        ThreadCutViewProvider(obj.ViewObject)
    body.addObject(obj)
    _hide_sketch(hole)
    doc.recompute()
    return obj


def apply_values(obj, values):
    obj.Major = values["Major"]
    obj.Pitch = values["Pitch"]
    obj.Length = values["Length"]
    obj.Minor = values["Minor"]
    if "Bore" in values:
        obj.Bore = values["Bore"]
    if "Relief" in values:
        obj.Relief = bool(values["Relief"])
        obj.ReliefDia = values["ReliefDia"]
        obj.ReliefLen = values["ReliefLen"]
    if "Axis" in values:
        obj.Axis = App.Vector(values["Axis"])
    if "Drain" in values:
        obj.Drain = bool(values["Drain"])
        obj.DrainDia = values["DrainDia"]
    if obj.Document:
        obj.Document.recompute()
    return obj


# ----------------------------------------------------- sketch from the picks
def orient_sites(shape, sites):
    """Point every picked site's axis into the material.

    The fit cannot know which side of the mouth is solid: the axis itself is
    void, that being the hole, so the feature's own "more material ahead"
    test measures zero in both directions and the fitted normal's sign would
    decide the thread's direction by luck. The rim's mouth face does know
    (it faces out), and the solid's own centre is the fallback.
    """
    out = []
    for site in sites:
        outward = site.get("outward")
        if outward is not None:
            axis = _unit(outward) * -1.0
        else:
            axis = _into_material(
                shape, App.Vector(site["centre"]), _unit(site["normal"])
            )
        copy = dict(site)
        copy["axis"] = axis
        out.append(copy)
    return out


def group_by_normal(sites, tol_deg=1.5):
    """One group per direction: a circle only lies in one plane."""
    groups = []
    limit = math.cos(math.radians(tol_deg))
    for site in sites:
        want = _unit(site.get("axis") or site["normal"])
        for group in groups:
            if (
                abs(want.dot(_unit(group[0].get("axis") or group[0]["normal"])))
                >= limit
            ):
                group.append(site)
                break
        else:
            groups.append([site])
    return groups


def sketch_from_sites(body, sites, name="HoleCircles"):
    """A sketch in `body` whose circles are the picked sites.

    Free-standing on purpose: the plane comes from the picked circle itself, and
    a sketch with no attachment edge cannot cycle through a face that a feature
    below it rebuilds. Move a hole by editing this sketch, like one he drew.
    """
    doc = body.Document
    # The Body may itself be moved; Placement is relative to it, coordinates
    # come in global.
    local_frame = body.getGlobalPlacement().inverse()
    first = sites[0].get("axis") or sites[0]["normal"]
    place = local_frame.multiply(
        App.Placement(App.Vector(sites[0]["centre"]), rot_to(first))
    )
    sketch = body.newObject("Sketcher::SketchObject", name)
    sketch.Placement = place
    inverse = place.inverse()
    for site in sites:
        here = inverse.multVec(App.Vector(site["centre"]))
        sketch.addGeometry(
            Part.Circle(
                App.Vector(here.x, here.y, 0.0),
                App.Vector(0, 0, 1),
                float(site["radius"]),
            ),
            False,
        )
        index = len(sketch.Geometry) - 1
        sketch.addConstraint(Sketcher.Constraint("DistanceX", index, 3, here.x))
        sketch.addConstraint(Sketcher.Constraint("DistanceY", index, 3, here.y))
        sketch.addConstraint(
            Sketcher.Constraint("Radius", index, float(site["radius"]))
        )
    sketch.Label = f"Hole circles {len(sites)}"
    doc.recompute()
    return sketch


def add_sites_to_sketch(sketch, sites, tol=0.05):
    """Append circles to a sketch he already has; return the ones added.

    An existing hole is skipped rather than duplicated, so pressing Pick twice
    on the same rim does not cut the thread twice.
    """
    inverse = sketch.getGlobalPlacement().inverse()
    added = []
    for site in sites:
        local = inverse.multVec(App.Vector(site["centre"]))
        present = False
        for geo in sketch.Geometry:
            if geo.__class__.__name__ != "Circle":
                continue
            if (App.Vector(geo.Center) - local).Length < tol and abs(
                float(geo.Radius) - float(site["radius"])
            ) < tol:
                present = True
                break
        if present:
            continue
        sketch.addGeometry(
            Part.Circle(
                App.Vector(local.x, local.y, 0.0),
                App.Vector(0, 0, 1),
                float(site["radius"]),
            ),
            False,
        )
        index = len(sketch.Geometry) - 1
        sketch.addConstraint(Sketcher.Constraint("DistanceX", index, 3, local.x))
        sketch.addConstraint(Sketcher.Constraint("DistanceY", index, 3, local.y))
        sketch.addConstraint(
            Sketcher.Constraint("Radius", index, float(site["radius"]))
        )
        added.append(site)
    return added


def build_from_sites(doc, body, sites, values):
    """One ThreadCut feature per direction, each from its own hole sketch.

    The axis is written onto the feature rather than left for the feature to
    work out: with the bore already open, `execute()` measures no material
    either way along the axis and would keep whatever sign the fit produced.
    """
    base = _solid_base(body)
    if base is None:
        raise ValueError(f"body {body.Name} has no solid to thread")
    oriented = orient_sites(base.Shape, sites)
    made = []
    for group in group_by_normal(oriented):
        sketch = sketch_from_sites(body, group)
        axis = _unit(group[0]["axis"])
        obj = make_feature(
            doc,
            body,
            sketch,
            major=values["Major"],
            pitch=values["Pitch"],
            length=values["Length"],
            minor=values["Minor"],
            axis=axis,
        )
        # apply_values() would put the panel's Axis back, zero included.
        effective = dict(values)
        effective["Axis"] = axis
        apply_values(obj, effective)
        made.append((obj, sketch))
    return made


def build_from_selection(doc, body, selection, values):
    """Everything OK does when the circles came from a pick."""
    sites, notes = sites_from_selection(selection)
    if not sites:
        raise ValueError("; ".join(notes) or "nothing picked")
    return build_from_sites(doc, body, sites, values), notes


def _ours(obj):
    """True when the proxy is this module's ThreadCut, at this version.

    Not `type(obj.Proxy) is ThreadCut`: the launcher reloads the module on every
    launch, and a reload makes a new class object from identical source, so the
    identity test said "stale" every time and repair() rebound (and rebuilt)
    every feature in the document before the panel appeared.
    """
    proxy = obj.Proxy
    if proxy is None:
        return False
    kind = type(proxy)
    if kind.__name__ != "ThreadCut" or kind.__module__ != __name__:
        return False
    return getattr(proxy, "version", None) == __version__


def _usable_tool(tool):
    """A boolean tool with nothing in it aborts OCC instead of raising."""
    try:
        if tool is None or not tool.Solids:
            return False
        if tool.Volume <= 1e-6:
            return False
        box = tool.BoundBox
        return box.XLength > 1e-6 and box.YLength > 1e-6 and box.ZLength > 1e-6
    except Exception:
        return False


def repair(doc):
    """Re-attach the proxy to threads that came back dead from a file load."""
    fixed = []
    for obj in doc.Objects:
        if obj.TypeId != "PartDesign::FeaturePython":
            continue
        if "Hole" not in obj.PropertiesList:
            continue
        if _ours(obj):
            continue
        ThreadCut(obj)
        fixed.append(obj.Name)
    if fixed:
        doc.recompute()
    return fixed


def preview(hole, major, pitch, length, minor=0.0):
    """What the thread would be, without building it."""
    holes = hole_sites(hole)
    minor = minor or minor_from_major(major, pitch)
    inner = cutter_inner_radius(major, pitch)
    return {
        "holes": len(holes),
        "threads": thread_count(length, pitch),
        "pitch": pitch,
        "major": major,
        "minor": minor,
        "inner_radius": inner,
        "wall": (inner - minor / 2.0) if minor else 0.0,
    }


# -------------------------------------------------------------------- state
def state_path():
    try:
        base = App.getUserConfigDir()
    except Exception:
        base = os.path.expanduser("~/.FreeCAD")
    try:
        os.makedirs(base, exist_ok=True)
    except Exception:
        pass
    return os.path.join(base, "ThreadCut.json")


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


# -------------------------------------------------------------------- panel
def selected_face_normal():
    """Normal of a selected face, if exactly one is selected."""
    import FreeCADGui as Gui

    for item in Gui.Selection.getSelectionEx():
        for sub in item.SubElementNames:
            if not sub.startswith("Face"):
                continue
            try:
                face = item.Object.Shape.getElement(sub)
                normal = face.normalAt(0.5, 0.5)
            except Exception:
                continue
            return App.Vector(normal)
    return App.Vector(0, 0, 0)


def _selected_sketches():
    import FreeCADGui as Gui

    picked = []
    for item in Gui.Selection.getSelectionEx():
        if item.Object.TypeId == "Sketcher::SketchObject":
            picked.append(item.Object)
    return picked


class ThreadTaskPanel:
    """Hole sketch plus the four numbers, with the outcome shown as you type."""

    def __init__(self, existing=None):
        import FreeCADGui as Gui
        from PySide6 import QtWidgets

        self._gui = Gui
        self._existing = existing
        self._picks = []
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

        box = QtWidgets.QGroupBox("Thread")
        form = QtWidgets.QFormLayout(box)

        def spin(low, high, step, value):
            widget = QtWidgets.QDoubleSpinBox()
            widget.setRange(low, high)
            widget.setDecimals(3)
            widget.setSingleStep(step)
            widget.setValue(value)
            return widget

        state = load_state()
        if existing is not None:
            state = {
                "Major": float(existing.Major),
                "Pitch": float(existing.Pitch),
                "Length": float(existing.Length),
                "Minor": float(existing.Minor),
            }
        self.cb_preset = QtWidgets.QComboBox()
        self.cb_preset.addItem("(custom)", None)
        for label, major, pitch, minor in PRESETS:
            self.cb_preset.addItem(label, (major, pitch, minor))
        form.addRow("Preset", self.cb_preset)
        self.sp_major = spin(
            1.0, 60.0, 0.05, float(state.get("Major", DEFAULTS["Major"]))
        )
        self.sp_pitch = spin(
            0.1, 6.0, 0.05, float(state.get("Pitch", DEFAULTS["Pitch"]))
        )
        self.sp_len = spin(
            0.5, 200.0, 0.5, float(state.get("Length", DEFAULTS["Length"]))
        )
        self.sp_minor = spin(
            0.0, 60.0, 0.05, float(state.get("Minor", DEFAULTS["Minor"]))
        )
        form.addRow("Major mm", self.sp_major)
        form.addRow("Pitch mm", self.sp_pitch)
        form.addRow("Length mm", self.sp_len)
        form.addRow("Minor mm (0 = auto)", self.sp_minor)
        layout.addWidget(box)

        extra = QtWidgets.QGroupBox("Relief and drain")
        f2 = QtWidgets.QFormLayout(extra)
        self.chk_rel = QtWidgets.QCheckBox("Add relief behind the thread")
        self.chk_rel.setChecked(bool(state.get("Relief", False)))
        self.sp_rdia = spin(
            0.5, 40.0, 0.25, float(state.get("ReliefDia", DEFAULTS["ReliefDia"]))
        )
        self.sp_rlen = spin(
            0.0, 40.0, 0.25, float(state.get("ReliefLen", DEFAULTS["ReliefLen"]))
        )
        f2.addRow(self.chk_rel)
        f2.addRow("Relief O", self.sp_rdia)
        f2.addRow("Relief length", self.sp_rlen)
        self.chk_drain = QtWidgets.QCheckBox(
            "Add drain (searched direction, must reach an open face)"
        )
        self.chk_drain.setChecked(bool(state.get("Drain", True)))
        self.sp_ddia = spin(
            0.3, 20.0, 0.25, float(state.get("DrainDia", DEFAULTS["DrainDia"]))
        )
        f2.addRow(self.chk_drain)
        f2.addRow("Drain O", self.sp_ddia)
        layout.addWidget(extra)
        self.chk_rel.toggled.connect(self._relief_toggled)
        self._relief_toggled(self.chk_rel.isChecked())

        picked = QtWidgets.QGroupBox("Hole circles from the model")
        f3 = QtWidgets.QFormLayout(picked)
        hint = QtWidgets.QLabel(
            "Select four short edges round a hole (or their vertices), or one "
            "circular edge, then press Pick. An imported mesh counts: a "
            "tessellated bore has no round edge, only short straight ones."
        )
        hint.setWordWrap(True)
        f3.addRow(hint)
        buttons = QtWidgets.QHBoxLayout()
        self.btn_pick = QtWidgets.QPushButton("Pick from selection")
        self.btn_clear = QtWidgets.QPushButton("Clear picks")
        buttons.addWidget(self.btn_pick)
        buttons.addWidget(self.btn_clear)
        f3.addRow(buttons)
        self.lbl_picks = QtWidgets.QLabel("no circles picked")
        self.lbl_picks.setWordWrap(True)
        f3.addRow(self.lbl_picks)
        layout.addWidget(picked)
        self.btn_pick.clicked.connect(self._pick)
        self.btn_clear.clicked.connect(self._clear_picks)

        self.txt = QtWidgets.QLabel("")
        self.txt.setWordWrap(True)
        layout.addWidget(self.txt)

        self.note = QtWidgets.QLabel("")
        self.note.setWordWrap(True)
        self.note.setStyleSheet("color: gray;")
        layout.addWidget(self.note)

        self.cb_preset.currentIndexChanged.connect(self._preset)
        for widget in (
            self.sp_major,
            self.sp_pitch,
            self.sp_len,
            self.sp_minor,
            self.sp_rdia,
            self.sp_rlen,
            self.sp_ddia,
        ):
            widget.valueChanged.connect(self.refresh)
        self.chk_rel.toggled.connect(self.refresh)
        self.chk_drain.toggled.connect(self.refresh)
        layout.addStretch(1)
        self.refresh()

    def _relief_toggled(self, on):
        self.sp_rdia.setEnabled(on)
        self.sp_rlen.setEnabled(on)

    # -- picking circles off the model ------------------------------------
    def _target_body(self):
        """The Body the threads go into: the active one, else the pick's."""
        if self._existing is not None:
            try:
                group = self._existing.Hole.getParentGeoFeatureGroup()
            except Exception:
                group = None
            if group is not None and group.TypeId == "PartDesign::Body":
                return group
        try:
            active = self._gui.ActiveDocument.ActiveView.getActiveObject("pdbody")
        except Exception:
            active = None
        if active is not None and active.TypeId == "PartDesign::Body":
            return active
        try:
            items = self._gui.Selection.getSelectionEx()
        except Exception:
            items = []
        for item in items:
            obj = item.Object
            if obj.TypeId == "PartDesign::Body":
                return obj
            try:
                group = obj.getParentGeoFeatureGroup()
            except Exception:
                group = None
            if group is not None and group.TypeId == "PartDesign::Body":
                return group
        bodies = [
            o for o in App.ActiveDocument.Objects if o.TypeId == "PartDesign::Body"
        ]
        return bodies[0] if len(bodies) == 1 else None

    def _pick(self):
        try:
            selection = [
                (item.Object, list(item.SubElementNames))
                for item in self._gui.Selection.getSelectionEx()
            ]
        except Exception as exc:
            self.note.setText(f"cannot read the selection: {exc}")
            return
        if not selection:
            self.note.setText("Nothing selected - pick 4 edges round a hole first.")
            return
        sites, notes = sites_from_selection(selection)
        seen = []
        for site in sites:
            if any(
                (site["centre"] - old["centre"]).Length < 0.05
                and abs(site["radius"] - old["radius"]) < 0.05
                for old in self._picks
            ):
                notes.append("already picked: O%.2f" % (2.0 * site["radius"]))
                continue
            self._picks.append(site)
            seen.append(site)
        self.lbl_picks.setText(self._picks_text())
        head = (
            f"{len(self._picks)} circle(s) picked"
            if self._picks
            else "no circles picked"
        )
        self.note.setText("\n".join([head] + notes))
        self.refresh()

    def _clear_picks(self):
        self._picks = []
        self.lbl_picks.setText("no circles picked")
        self.note.setText("picks cleared")
        self.refresh()

    def _picks_text(self):
        if not self._picks:
            return "no circles picked"
        lines = []
        for site in self._picks:
            lines.append(
                "O{:.2f} at ({:.2f}, {:.2f}, {:.2f})  {}".format(
                    2.0 * site["radius"],
                    site["centre"].x,
                    site["centre"].y,
                    site["centre"].z,
                    site["from"],
                )
            )
        return "\n".join(lines)

    def _preset(self, index):
        data = self.cb_preset.itemData(index)
        if not data:
            return
        major, pitch, minor = data
        self.sp_major.setValue(major)
        self.sp_pitch.setValue(pitch)
        self.sp_minor.setValue(minor)

    def values(self):
        return {
            "Axis": selected_face_normal(),
            "Major": round(self.sp_major.value(), 3),
            "Pitch": round(self.sp_pitch.value(), 3),
            "Length": round(self.sp_len.value(), 3),
            "Minor": round(self.sp_minor.value(), 3),
            "Relief": self.chk_rel.isChecked(),
            "ReliefDia": round(self.sp_rdia.value(), 3),
            "ReliefLen": round(self.sp_rlen.value(), 3),
            "Drain": self.chk_drain.isChecked(),
            "DrainDia": round(self.sp_ddia.value(), 3),
        }

    def _targets(self):
        if self._existing is not None:
            return self._existing.Hole
        picks = _selected_sketches()
        return picks[0] if picks else None

    def _refresh_picks(self):
        """Numbers when the circles come from the model rather than a sketch."""
        count = len(self._picks)
        major = self.sp_major.value()
        pitch = self.sp_pitch.value()
        minor = self.sp_minor.value() or minor_from_major(major, pitch)
        lengths = self.sp_len.value()
        body = self._target_body()
        extras = []
        if self.chk_rel.isChecked():
            extras.append(
                f"relief O{self.sp_rdia.value():.1f} x {self.sp_rlen.value():.1f}"
            )
        if self.chk_drain.isChecked():
            extras.append(
                f"drain O{self.sp_ddia.value():.1f}, direction searched at build"
            )
        extras.append("axis from each picked circle, turned into the material")
        diameters = [2.0 * site["radius"] for site in self._picks]
        small = [d for d in diameters if d < minor * 0.9]
        if small:
            extras.append(
                f"O{min(small):.2f} is under the tap core O{minor:.2f} - looks like a "
                "clearance or drain hole, not a thread"
            )
        big = [d for d in diameters if d > major * 1.05]
        if big:
            extras.append(
                f"O{max(big):.2f} is wider than the thread's major O{major:.2f} - a "
                "ribbon cutter removes nothing from that wall"
            )
        self.txt.setText(
            f"holes   {count} circle(s) picked\n"
            f"threads {thread_count(lengths, pitch)} turns over {lengths:.2f} mm\n"
            f"major   {major:.3f}   pitch {pitch:.3f}   minor {minor:.3f}\n"
            f"picked  {', '.join(f'O{d:.2f}' for d in diameters)}"
        )
        head = (
            (f"body  {body.Label}\n")
            if body is not None
            else ("no PartDesign Body found - select it in the tree first\n")
        )
        self.note.setText(head + "\n".join(extras))

    def refresh(self):
        if self._picks:
            self._refresh_picks()
            return
        hole = self._targets()
        if hole is None:
            self.txt.setText(
                "Select the sketch holding the hole circles or points, "
                "or pick circles off the model"
            )
            return
        try:
            p = preview(
                hole,
                self.sp_major.value(),
                self.sp_pitch.value(),
                self.sp_len.value(),
                self.sp_minor.value(),
            )
        except Exception as exc:
            self.txt.setText(f"cannot preview: {exc}")
            return
        self.txt.setText(
            f"holes   {p['holes']} site(s)\n"
            f"threads {p['threads']} turns over {self.sp_len.value():.2f} mm\n"
            f"major   {p['major']:.3f}   pitch {p['pitch']:.3f}\n"
            f"minor   {p['minor']:.3f} (bore reaches r {p['inner_radius']:.3f})"
        )
        extras = []
        if self.chk_rel.isChecked():
            extras.append(
                f"relief O{self.sp_rdia.value():.1f} x {self.sp_rlen.value():.1f}"
            )
        if self.chk_drain.isChecked():
            extras.append(
                f"drain O{self.sp_ddia.value():.1f}, direction searched at build"
            )
        face = selected_face_normal()
        if face.Length > 1e-9:
            extras.append(
                f"axis from the selected face: ({face.x:.2f}, {face.y:.2f}, {face.z:.2f})"
            )
        elif self._existing is not None and self._existing.Axis.Length > 1e-9:
            extras.append(
                f"axis fixed: ({self._existing.Axis.x:.2f}, {self._existing.Axis.y:.2f}, {self._existing.Axis.z:.2f})"
            )
        else:
            extras.append("axis from the sketch plane and the nearest surface")
        self.note.setText("hole sketch  {}\n{}".format(hole.Name, "\n".join(extras)))

    def getStandardButtons(self):
        from PySide6 import QtWidgets

        return QtWidgets.QDialogButtonBox.Ok | QtWidgets.QDialogButtonBox.Cancel

    def accept(self):
        doc = App.ActiveDocument
        values = self.values()
        if self._existing is not None:
            doc.openTransaction("Thread edit")
            try:
                added = add_sites_to_sketch(self._existing.Hole, self._picks)
                apply_values(self._existing, values)
                doc.commitTransaction()
            except Exception as exc:
                doc.abortTransaction()
                self.txt.setText(f"ABORTED: {exc}")
                return
            if added:
                App.Console.PrintMessage(
                    f"ThreadCut: {len(added)} circle(s) added to "
                    f"{self._existing.Hole.Name}, "
                    f"{self._existing.Holes} hole(s) now\n"
                )
            save_state(values)
            self._gui.Control.closeDialog()
            return

        if self._picks:
            body = self._target_body()
            if body is None:
                self.txt.setText(
                    "No PartDesign Body to thread: select the Body in "
                    "the tree, or pick circles on a part inside one."
                )
                return
            doc.openTransaction("Thread cut")
            try:
                made = build_from_sites(doc, body, self._picks, values)
                doc.commitTransaction()
            except Exception as exc:
                doc.abortTransaction()
                self.txt.setText(f"ABORTED: {exc}")
                return
            for obj, sketch in made:
                App.Console.PrintMessage(
                    f"ThreadCut: {obj.Name} from {sketch.Name} "
                    f"({obj.Holes} hole(s)), {obj.Threads} turns, "
                    f"{obj.Removed:.2f} mm3 removed\n"
                )
            save_state(values)
            self._gui.Control.closeDialog()
            return

        hole = self._targets()
        if hole is None:
            self.txt.setText("Select the hole sketch first.")
            return
        body = None
        try:
            group = hole.getParentGeoFeatureGroup()
        except Exception:
            group = None
        if group is not None and group.TypeId == "PartDesign::Body":
            body = group
        if body is None:
            self.txt.setText("The sketch is not inside a PartDesign Body.")
            return
        doc.openTransaction("Thread cut")
        try:
            obj = make_feature(
                doc,
                body,
                hole,
                major=values["Major"],
                pitch=values["Pitch"],
                length=values["Length"],
                minor=values["Minor"],
                axis=values.get("Axis"),
            )
            doc.commitTransaction()
        except Exception as exc:
            doc.abortTransaction()
            self.txt.setText(f"ABORTED: {exc}")
            return
        doc.recompute()
        save_state(values)
        App.Console.PrintMessage(
            f"ThreadCut: {obj.Name}, {obj.Holes} hole(s), "
            f"{obj.Threads} turns, {obj.Removed:.2f} mm3 removed\n"
        )
        self._gui.Control.closeDialog()

    def reject(self):
        save_state(self.values())
        self._gui.Control.closeDialog()


def show_panel(existing=None):
    """Open the task panel - from the macro, or by double-clicking the feature."""
    import FreeCADGui as Gui

    # A second run must replace the open panel: FreeCAD otherwise leaves the old
    # instance docked and shows nothing new, which reads as "the button did nothing".
    try:
        Gui.Control.closeDialog()
    except Exception:
        pass
    panel = ThreadTaskPanel(existing)
    Gui.Control.showDialog(panel)
    return panel
