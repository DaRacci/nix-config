"""ThreadCut - printed internal threads as a parametric feature.

Draw a circle (or several) in a sketch on the face you want threaded, select that
sketch, and this creates one feature in the Body. The thread follows the sketch:
move the circle and the thread moves, change its diameter and the thread follows
too, because nothing is baked - execute() re-reads the geometry.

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

__version__ = "2026.11.29a"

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
    """Normal of the face closest to `point`, or None."""
    best = None
    for face in shape.Faces:
        try:
            gap = face.distToShape(Part.Vertex(point))[0]
        except Exception:
            continue
        if best is None or gap < best[0]:
            try:
                normal = face.normalAt(0.5, 0.5)
            except Exception:
                continue
            best = (gap, App.Vector(normal))
    return None if best is None else _unit(best[1])


def _material_length(shape, point, direction, length):
    """How much solid sits ahead of `point` along `direction`, up to `length`."""
    line = Part.makeLine(point, point + App.Vector(direction) * length)
    total = 0.0
    for edge in shape.common(line).Edges:
        total += edge.Length
    return total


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
    line = Part.makeLine(start, start + App.Vector(direction) * reach)
    spans = []
    for edge in shape.common(line).Edges:
        a = (edge.Vertexes[0].Point - start).dot(App.Vector(direction))
        b = (edge.Vertexes[-1].Point - start).dot(App.Vector(direction))
        spans.append((min(a, b), max(a, b)))
    if not spans:
        return None
    spans.sort()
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
    return None


class ThreadCut:
    """Proxy: rebuilds the thread from the sketch on every recompute."""

    def __init__(self, obj):
        obj.Proxy = self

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
            relief = bool(obj.Relief) and float(obj.ReliefLen) > 0.0
            drain = bool(obj.Drain) and float(obj.DrainDia) > 0.0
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
                    notes.append(f"blind: {deep:.1f} of {length:.1f} mm")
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

            cutter = tools[0]
            for tool in tools[1:]:
                cutter = cutter.fuse(tool)
            obj.Shape = base.cut(cutter)
            obj.Holes = len(holes)
            obj.Threads = thread_count(length, pitch)
            obj.Removed = round(base.Volume - obj.Shape.Volume, 3)
            detail = ", ".join(notes)
            obj.Status = "ok ({} cutter){}".format(
                "+".join(sorted(modes)),
                " - " + detail if detail else "",
            )
        except Exception as exc:
            # Never wipe the Body because a sketch was mid-edit.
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


def repair(doc):
    """Re-attach the proxy to threads that came back dead from a file load."""
    fixed = []
    for obj in doc.Objects:
        if obj.TypeId != "PartDesign::FeaturePython":
            continue
        if "Hole" not in obj.PropertiesList:
            continue
        if type(obj.Proxy) is not ThreadCut:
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

    def refresh(self):
        hole = self._targets()
        if hole is None:
            self.txt.setText("Select the sketch holding the hole circles or points")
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
                apply_values(self._existing, values)
                doc.commitTransaction()
            except Exception as exc:
                doc.abortTransaction()
                self.txt.setText(f"ABORTED: {exc}")
                return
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
            f"ThreadCut: {obj.Name}, {obj.Holes} hole(s), {obj.Threads} turns, {obj.Removed:.2f} mm3 removed\n"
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
