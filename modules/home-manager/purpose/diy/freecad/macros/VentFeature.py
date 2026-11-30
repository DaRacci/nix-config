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

__version__ = "2026.11.29a"

DEFAULTS = {"Aperture": 12.0, "Strut": 1.5, "Overshoot": 500.0}
MARGIN = 0.5  # mm of cut either side of the measured material


def _outer_face(sketch, min_area=1e-6):
    """The sketch's biggest closed wire as a planar face, in world coordinates."""
    best = None
    for wire in sketch.Shape.Wires:
        if not wire.isClosed():
            continue
        try:
            face = Part.Face(wire)
        except Exception:
            continue
        if face.Area < min_area:
            continue
        if best is None or face.Area > best.Area:
            best = face
    if best is None:
        raise ValueError(f"sketch {sketch.Name} has no closed profile")
    return best


def _prism(face, normal, half):
    """A slab through the profile, thick enough to pass through the wall."""
    solid = face.extrude(normal * (2.0 * half))
    solid.translate(normal * -half)
    return solid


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


def _extent(face, placement):
    """The profile's bounds in sketch coordinates, from its vertices."""
    inverse = placement.inverse()
    pts = [inverse.multVec(v.Point) for v in face.OuterWire.Vertexes]
    xs = [p.x for p in pts]
    ys = [p.y for p in pts]
    return min(xs), min(ys), max(xs), max(ys)


def _centres(face, placement, aperture, pitch, offx=0.0, offy=0.0):
    """Centre of every aperture, plus the column and row counts."""
    x0, y0, x1, y1 = _extent(face, placement)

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


def preview(zone, aperture, strut, offx=0.0, offy=0.0):
    """What the vent would be, without creating it - for live panel feedback."""
    face = _outer_face(zone)
    pitch = aperture + strut
    spots, nx, ny = _centres(face, zone.Placement, aperture, pitch, offx, offy)
    x0, y0, x1, y1 = _extent(face, zone.Placement)
    area = 0.0
    for cx, cy in spots:
        wide = min(cx + aperture / 2.0, x1) - max(cx - aperture / 2.0, x0)
        tall = min(cy + aperture / 2.0, y1) - max(cy - aperture / 2.0, y0)
        if wide > 1e-6 and tall > 1e-6:
            area += wide * tall
    # The open area between the bars is the same for both directions of a
    # rectangular profile, so the strut covered is the aperture minus the width
    # of one bar - report the fraction of the profile the holes occupy.
    box = (x1 - x0) * (y1 - y0)
    return {
        "nx": nx,
        "ny": ny,
        "pitch": pitch,
        "count": len(spots),
        "open": area,
        "box": box,
        "openness": (area / box) if box else 0.0,
        "profile": face.Area,
    }


def _grid(
    face, placement, aperture, pitch, half, offx=0.0, offy=0.0, zmin=None, zmax=None
):
    """Every aperture as a solid, laid out symmetrically about the profile."""
    spots, nx, ny = _centres(face, placement, aperture, pitch, offx, offy)
    solids = []
    for cx, cy in spots:
        low, high = (-half, half) if zmin is None else (zmin, zmax)
        tool = Part.makeBox(
            aperture,
            aperture,
            high - low,
            App.Vector(-aperture / 2.0, -aperture / 2.0, low),
        )
        tool.Placement = placement.multiply(
            App.Placement(App.Vector(cx, cy, 0.0), App.Rotation())
        )
        solids.append(tool)
    return solids, nx, ny


class Vent:
    """Proxy: recomputed by FreeCAD whenever a linked sketch or a property moves."""

    def __init__(self, obj):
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
            face = _outer_face(obj.Zone)
            # PropertyLength comes back as a Quantity; the maths below is in mm.
            aperture = float(obj.Aperture)
            pitch = aperture + float(obj.Strut)
            offx, offy = float(obj.OffsetX), float(obj.OffsetY)
            # Depth: the wall the zone sits on, measured - or the override.
            span = None
            thickness = 0.0
            depth = float(obj.CutDepth)
            if depth > 0.0:
                span = (-depth, depth)
                thickness = 2.0 * depth
            elif base is not None:
                found = _material_span(base, face.CenterOfMass, normal)
                if found is not None:
                    thickness = found[1] - found[0]
                    span = (found[0] - MARGIN, found[1] + MARGIN)
            if span is None:
                half = max(float(obj.Overshoot), 1.0)
                span = (-half, half)
                thickness = 2.0 * half
                obj.Depth = "override %.2f mm" % (2 * half)
            else:
                obj.Depth = "%.2f mm" % (span[1] - span[0])
            reach = max(abs(span[0]), abs(span[1]))
            zone_solid = _prism(face, normal, reach)
            solids, nx, ny = _grid(
                face,
                obj.Zone.Placement,
                aperture,
                pitch,
                reach,
                offx,
                offy,
                span[0],
                span[1],
            )
            if not solids:
                obj.Shape = keep
                obj.Status = "no apertures fit the zone"
                return
            cutter = solids[0]
            for solid in solids[1:]:
                cutter = cutter.fuse(solid)
            if obj.Fill is not None:
                cutter = cutter.cut(_prism(_outer_face(obj.Fill), normal, reach))
            cutter = cutter.common(zone_solid)
            if base is None:
                raise ValueError("no base solid - the Body's tip has no material")
            obj.Shape = base.cut(cutter)
            obj.Grid = f"{nx} x {ny}"
            # openness = the area actually cut / the profile's own area, so a
            # fill or an L both land on the truth rather than on the grid maths.
            cut = base.Volume - obj.Shape.Volume if base is not None else 0.0
            profile = float(face.Area)
            obj.Openness = (
                round((cut / max(thickness, 1e-6)) / profile, 4) if profile > 0 else 0.0
            )
            obj.Removed = (
                round((base.Volume - obj.Shape.Volume), 2) if base is not None else 0.0
            )
            obj.Status = "ok"
        except Exception as exc:
            # Never wipe the Body because a sketch was mid-edit: hand back the
            # shape the feature was given and say what went wrong.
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


def apply_values(obj, values):
    """Write panel values onto a feature."""
    obj.Aperture = values["Aperture"]
    obj.Strut = values["Strut"]
    obj.OffsetX = values["OffsetX"]
    obj.OffsetY = values["OffsetY"]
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
            state = {
                "Aperture": float(existing.Aperture),
                "Strut": float(existing.Strut),
                "OffsetX": float(existing.OffsetX),
                "OffsetY": float(existing.OffsetY),
            }
        self.sp_ap = spin(
            0.5, 500.0, float(state.get("Aperture", DEFAULTS["Aperture"]))
        )
        self.sp_st = spin(0.2, 500.0, float(state.get("Strut", DEFAULTS["Strut"])))
        self.sp_ox = spin(-500.0, 500.0, float(state.get("OffsetX", 0.0)))
        self.sp_oy = spin(-500.0, 500.0, float(state.get("OffsetY", 0.0)))
        form.addRow("Aperture mm", self.sp_ap)
        form.addRow("Strut mm", self.sp_st)
        form.addRow("Offset X mm", self.sp_ox)
        form.addRow("Offset Y mm", self.sp_oy)
        layout.addWidget(box)

        self.txt = QtWidgets.QLabel("")
        self.txt.setWordWrap(True)
        layout.addWidget(self.txt)

        self.note = QtWidgets.QLabel("")
        self.note.setWordWrap(True)
        self.note.setStyleSheet("color: gray;")
        layout.addWidget(self.note)

        for widget in (self.sp_ap, self.sp_st, self.sp_ox, self.sp_oy):
            widget.valueChanged.connect(self.refresh)
        layout.addStretch(1)
        self.refresh()

    def values(self):
        return {
            "Aperture": round(self.sp_ap.value(), 3),
            "Strut": round(self.sp_st.value(), 3),
            "OffsetX": round(self.sp_ox.value(), 3),
            "OffsetY": round(self.sp_oy.value(), 3),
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
            )
        except Exception as exc:
            self.txt.setText(f"cannot preview: {exc}")
            return
        self.txt.setText(
            (
                "pitch   {:7.2f} mm\n"
                "grid    {:2d} x {:<2d}   ({} apertures)\n"
                "open    {:7.1f} of {:.1f} mm2\n"
                "        {:7.1f} % of the profile"
            ).format(
                p["pitch"],
                p["nx"],
                p["ny"],
                p["count"],
                p["open"],
                p["box"],
                100.0 * p["openness"],
            )
        )
        self.note.setText(
            "zone  {}\nfill  {}".format(zone.Name, fill.Name if fill else "(none)")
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
            )
            doc.commitTransaction()
        except Exception as exc:
            doc.abortTransaction()
            self.txt.setText(f"ABORTED: {exc}")
            return
        doc.recompute()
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
):
    """Create the feature in a Body, taking the Body's current tip as its base."""
    obj = doc.addObject("PartDesign::FeaturePython", name)
    obj.addProperty(
        "App::PropertyLink", "Zone", "Vent", "Sketch holding the vent extent"
    )
    obj.addProperty(
        "App::PropertyLink", "Fill", "Vent", "Sketch where material must stay"
    )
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
    obj.Aperture = aperture or DEFAULTS["Aperture"]
    obj.Strut = strut if strut is not None else DEFAULTS["Strut"]
    obj.OffsetX = offx
    obj.OffsetY = offy
    obj.CutDepth = 0.0
    obj.Overshoot = DEFAULTS["Overshoot"]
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
    doc.recompute()
    return obj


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
        # `is not Vent` as well as None: after the module is reloaded, existing
        # proxies still point at the old class and would keep running old code.
        if type(obj.Proxy) is not Vent:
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
