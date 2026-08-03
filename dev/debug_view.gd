extends Node3D

## THE DEBUG VIEW. Key **0** draws what the light economy is actually doing: where every fixture
## emits from, how far it reaches, and every single ray a creature cast to decide what it can see.
##
## Attaches to: a plain `Node3D` named `DebugView` anywhere in a floor scene. It is placed in
## `dev/dev_floor.tscn`, but it has no dependency on that scene whatsoever — it finds everything
## through groups ("lamps", "lights", "creatures") and takes the camera from the viewport, so
## dropping the same node into `levels/level_1.tscn` works with no wiring.
##
## Signals in/out: none. Groups queried: "lamps", "lights", "creatures".
##
## ─────────────────────────────────────────────────────────────────────────────────────────────
## WHAT THIS NODE IS NOT ALLOWED TO DO, and the rule is the whole reason it is shaped this way.
##
## It does not compute perception. Not one ray is cast here, and no light rule is evaluated here.
## Every ray you see was cast by the creature itself and recorded in `creature.gd`'s trace; every
## number about a fixture is the fixture's own answer (`current_throw()`, `current_reach()`,
## `bright_point()`, `emitter_point_toward()`).
##
## The temptation is obvious — the maths is right there, and re-deriving it would avoid touching
## `creature.gd` at all. It is also the one thing that would make this node worthless: a second
## implementation of the light rules is free to disagree with the first, and a debugger that
## disagrees with the code shows you a creature that does not exist. So the rule is absolute: this
## file READS, it never DECIDES.
##
## What that buys, incidentally, is that the invariants survive. Creatures still perceive nothing
## but light — the trace is written blind, with no knowledge that anything reads it. Lights still
## know nothing about creatures. And although this node uses the camera to pick what you are
## looking at, that fact never reaches a creature: every creature records its scan whether or not
## anyone is watching, and the camera only filters what gets DRAWN.
## ─────────────────────────────────────────────────────────────────────────────────────────────
##
## HOW TO READ THE PICTURE
##   Fixtures  orange rectangle = the emitting surface at its true size and facing. Cold blue = dead.
##             White wire sphere on the aimed fixture = `current_reach()`, the radius creatures gate
##             candidates on. Short spike out of the emitter = `current_throw()`, which shrinks as
##             the well drains.
##   Creature  Magenta spike = current heading. White line = the route to its target's nearest
##             emitter point. Wire sphere = `sense_radius`.
##   Rays      Bright green   a clear line to the fixture — the bulb itself is in view.
##             Dim cyan       a `spill_rays` fan bearing, cast only when the bulb was hidden.
##             Yellow         THE EMITTER-SIDE RAY. Fired from the lamp to a candidate point; this
##                            is the one that makes sight through walls impossible, and it is
##                            invisible in any other view. Red when it is blocked.
##   Points    Green cross    lit: inside the fixture's throw AND the emitter can see it.
##             Red cross      shadowed: inside the throw, but something is in the way.
##             Grey cross     outside: not in the fixture's throw at all — no ray was even cast.
##
## A creature with a lamp in plain sight casts three rays and you will see three lines. One that has
## lost the bulb casts the whole fan and the screen fills up. That difference is the memoisation in
## `_light_visible()` made visible, and it is the cheapest way to tell the two situations apart.

## The creature script, preloaded so its `static var debug_trace` can be switched. A static rather
## than a per-node flag deliberately: it survives `reload_current_scene()`, so dying or pressing F4
## does not silently turn the view off underneath you. See the note in `creature.gd`.
const Creature := preload("res://entities/creatures/creature.gd")

@export_group("Picking")
## Half-angle of the cone that decides what you are "looking at". Same idea, and the same 12°, as
## `player.gd`'s `_aimed_lamp()`. Deliberately a separate copy rather than a shared helper: that one
## picks a gameplay target and this one picks a thing to draw, and a dev tool quietly changing its
## behaviour because a gameplay pick was retuned would be a bad trade.
@export var aim_cone := 14.0

@export_group("Colours")
@export var col_lit := Color(0.25, 1.0, 0.35)        ## point IS lit
@export var col_shadowed := Color(1.0, 0.25, 0.2)    ## in throw, but occluded
@export var col_outside := Color(0.45, 0.45, 0.52)   ## not in the fixture's throw at all
@export var col_bulb := Color(0.55, 1.0, 0.6)        ## clear line to the fixture
@export var col_spill := Color(0.18, 0.5, 0.62)      ## sphere-fan bearing
@export var col_shadow_ray := Color(1.0, 0.85, 0.2)  ## the emitter-side ray
@export var col_target := Color(1.0, 1.0, 1.0)       ## route to the current target
@export var col_emitter := Color(1.0, 0.7, 0.3)      ## live emitting surface
@export var col_dead := Color(0.4, 0.55, 0.7)        ## dead fixture (ember doctrine colour)
@export var col_gate := Color(0.55, 0.55, 0.65)      ## sense/reach spheres
@export var col_heading := Color(1.0, 0.3, 0.9)      ## body facing

var _on := false

## Line geometry is accumulated into these two arrays each frame and flushed once. Building the
## `ImmediateMesh` directly from the draw helpers would work, but it forces every helper to know
## about surface begin/end ordering; collecting first keeps the helpers to two lines each.
var _v := PackedVector3Array()
var _c := PackedColorArray()

var _mesh: ImmediateMesh
var _mesh_instance: MeshInstance3D
var _material: StandardMaterial3D

## Floating 3D labels, pooled. Created on demand and reused: a label per lamp and per creature is a
## handful of nodes, but allocating and freeing them every frame would churn the scene tree sixty
## times a second for no reason.
var _labels: Array[Label3D] = []
var _label_used := 0

var _readout: Label   ## the 2D text block, top-left

func _ready() -> void:
	# THIS NODE MUST STAY VISIBLE, and overriding the scene here is deliberate rather than rude.
	# `visible` propagates DOWN a Node3D hierarchy, so hiding this node in the editor — the obvious
	# thing to do to a debug node you are not using — also hides the MeshInstance3D below it, and
	# key 0 would then toggle a view that can never appear. Nothing renders while the view is off
	# anyway (the mesh has no surfaces and its own `visible` is false), so there is no reason to
	# hide it and one very confusing reason not to.
	#
	# Note `top_level` on the child does NOT protect against this: it detaches the TRANSFORM from
	# the parent, not the visibility.
	visible = true

	_build_mesh()
	_build_readout()
	_set_enabled(false)

## FIRST ENCOUNTER — `ImmediateMesh` and why `top_level` matters here.
##
## An `ImmediateMesh` is a mesh you rewrite from scratch every frame: `surface_begin`, push vertices,
## `surface_end`. It is the engine's answer to "draw some lines right now" and it is what every
## debug-draw addon for Godot is built on. Costly for real geometry, ideal for a few hundred lines.
##
## Its vertices are in the MeshInstance's OWN local space. That is the trap: every position we
## record is a world position, so if this node were ever moved or rotated in the editor, every line
## would be drawn through that transform and land somewhere wrong. `top_level = true` breaks the
## child's transform off from its parent's entirely — the node then sits at the world origin
## whatever its parent does — so local space and world space coincide and world positions can be
## pushed in unchanged.
func _build_mesh() -> void:
	_material = StandardMaterial3D.new()
	# Unshaded: these lines are information, not surfaces. Lighting them would make them dim in
	# exactly the dark corners you most need to read them in.
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Colour comes per-vertex, which is what lets one surface carry every verdict colour at once
	# instead of needing a material (and a draw call) per colour.
	_material.vertex_color_use_as_albedo = true
	# Draw over the world rather than inside it. A blocked ray is defined by the wall it stopped
	# against, so hiding it behind that wall would hide the very thing being diagnosed.
	_material.set_flag(BaseMaterial3D.FLAG_DISABLE_DEPTH_TEST, true)
	# The room runs fog at 0.05; without this, lines fade out with distance exactly like the
	# geometry they are annotating, which is atmospheric and useless.
	_material.set_flag(BaseMaterial3D.FLAG_DISABLE_FOG, true)

	_mesh = ImmediateMesh.new()
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.mesh = _mesh
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_instance.top_level = true
	add_child(_mesh_instance)

## The numbers block. A plain `Label` on its own `CanvasLayer` rather than a `Control` with a custom
## `_draw()`: the text is already text, and a Label does wrapping, sizing and outlining for free.
##
## `layer = 3` puts it above the retro pass (`layer 0`) and the player's HUD (`layer 1`), so the
## readout stays crisp whatever `pixel_size` is set to. The 3D lines do NOT get that treatment —
## they are real geometry in the world and the retro pass will quantize them, which is why turning
## RetroPost off is the right move while reading this view.
func _build_readout() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 3
	add_child(layer)

	_readout = Label.new()
	_readout.position = Vector2(16, 16)
	_readout.add_theme_font_size_override("font_size", 14)
	_readout.add_theme_color_override("font_color", Color(0.85, 0.95, 0.85))
	# An outline, because this text is drawn over a room that is nearly black in places and nearly
	# white directly under a fixture. Without it the block is unreadable in one of the two.
	_readout.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_readout.add_theme_constant_override("outline_size", 4)
	layer.add_child(_readout)

func _unhandled_input(event: InputEvent) -> void:
	# Key 0. A raw keycode for the same reason as every other developer key in this project — input
	# actions live in `project.godot`, which is not ours to edit (`player.gd` ~line 218 explains the
	# mechanism in full). `echo` guards against a held key toggling dozens of times a second.
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_0:
		_set_enabled(not _on)

func _set_enabled(on: bool) -> void:
	_on = on
	# Switching the recorder itself, not just the drawing. With it off, `creature.gd` appends
	# nothing and the trace costs one boolean test per ray — the view is genuinely free when closed
	# rather than merely invisible.
	Creature.debug_trace = on
	_mesh_instance.visible = on
	_readout.visible = on
	if not on:
		_mesh.clear_surfaces()
		for l in _labels:
			l.visible = false

## Drawing is a DISPLAY, so it runs in `_process` (once per rendered frame) rather than
## `_physics_process` (a fixed 60 Hz tick, where the simulation lives). The distinction matters more
## than usual here: the trace is written during physics and read during rendering, and reading it in
## `_process` means the picture matches the frame you are actually looking at.
func _process(_delta: float) -> void:
	if not _on:
		return

	_v.clear()
	_c.clear()
	_label_used = 0

	var camera := get_viewport().get_camera_3d()
	var aimed := _aimed_node(camera)

	for lamp in get_tree().get_nodes_in_group("lamps"):
		_draw_lamp(lamp as Node3D, lamp == aimed)
	for creature in get_tree().get_nodes_in_group("creatures"):
		_draw_creature(creature as Node3D, creature == aimed)

	_flush()
	_hide_unused_labels()
	_readout.text = _compose_readout(aimed)

# ─────────────────────────────────────────────────────────────────────────────────────────────
# FIXTURES
# ─────────────────────────────────────────────────────────────────────────────────────────────

## Everything drawn here is the LAMP'S OWN ANSWER. No geometry is reconstructed: the emitter comes
## from `area_size` and the node transform, the extents from `current_throw()` / `current_reach()`,
## the aim point from `bright_point()`. If a creature and this view ever disagree about where a
## fixture's light is, the fixture is the tiebreak and both are reading it.
func _draw_lamp(lamp: Node3D, aimed: bool) -> void:
	if lamp == null or not lamp.has_method("current_reach"):
		return
	var lit: bool = lamp.call("is_lit")
	var col := col_emitter if lit else col_dead

	# THE EMITTING SURFACE, at its true size and orientation. `area_size` exists on `AreaLight3D`
	# and not on `OmniLight3D`, so `get()` returning null is the duck-typed test for "does this
	# fixture have a surface at all" — the same test `lamp.gd:227` uses internally.
	var size = lamp.get("area_size")
	if size != null:
		var hx: float = size.x * 0.5
		var hy: float = size.y * 0.5
		var t := lamp.global_transform
		var a := t * Vector3(-hx, -hy, 0.0)
		var b := t * Vector3(hx, -hy, 0.0)
		var c := t * Vector3(hx, hy, 0.0)
		var d := t * Vector3(-hx, hy, 0.0)
		_line(a, b, col); _line(b, c, col); _line(c, d, col); _line(d, a, col)
		# Local −Z is the direction an area light emits, and it emits ONE WAY (the shader discards
		# anything behind the emitter — `scene_forward_lights_inc.glsl:985`). The spike is that
		# direction, scaled by how far the fixture currently throws, so a draining well visibly
		# retracts it.
		var throw: float = lamp.call("current_throw")
		_line(t.origin, t.origin - t.basis.z.normalized() * throw, col)
	else:
		# A point light has no surface. `lamp.gd` gives it `point_emitter_area` by convention so the
		# well formula stays one formula; here it simply gets a marker.
		_cross(lamp.global_position, 0.35, col)

	if aimed:
		# `current_reach()` is NOT "how far the light goes" — it is the bounding radius creatures
		# gate candidates on, and it is allowed to over-include (`lamp.gd:277`). Drawn because a
		# creature ignoring a fixture is usually a fixture whose sphere does not touch it.
		_sphere(lamp.global_position, lamp.call("current_reach"), col_gate)
		# The point the lamp nominates as its brightest — one of the four rays every creature aims,
		# and the reason a small fixture is findable in seconds rather than by luck of the fan.
		_cross(lamp.call("bright_point"), 0.5, col_emitter)

	var energy: float = lamp.get("energy")
	var max_energy: float = lamp.get("max_energy")
	_label(lamp.global_position + Vector3.DOWN * 0.6,
		"%s  %.2f/%.2f%s" % [lamp.name, energy, max_energy, "" if lit else "  DEAD"], col)

# ─────────────────────────────────────────────────────────────────────────────────────────────
# CREATURES
# ─────────────────────────────────────────────────────────────────────────────────────────────

func _draw_creature(creature: Node3D, aimed: bool) -> void:
	if creature == null or not creature.has_method("debug_snapshot"):
		return
	var snap: Dictionary = creature.call("debug_snapshot")
	var pos: Vector3 = snap["position"]
	var target = snap["target"]

	_label(pos + Vector3.UP * 3.4, "%s  %s%s" % [
		creature.name, snap["state"],
		"  → %s" % target.name if is_instance_valid(target) else ""], col_target)

	# The route: to the nearest point on the emitting SURFACE, not to the fixture's centre. That is
	# what makes several bodies fit along a tube, and drawing it to the centre would hide the effect
	# being tested.
	if is_instance_valid(target) and target.has_method("emitter_point_toward"):
		_line(pos, target.call("emitter_point_toward", pos), col_target)

	if not aimed:
		return

	# Body facing, so a creature crawling at `turn_slowdown` because it is mid-turn is
	# distinguishable from one that is simply blocked.
	_line(pos, pos + (snap["heading"] as Vector3) * 2.5, col_heading)
	_sphere(pos, snap["sense_radius"], col_gate)

	# Every ray of the last completed scan.
	for e in snap["trace"] as Array:
		match e["kind"]:
			"aim":
				# Clear to the fixture = the bulb is in view and the fan was never paid for.
				# Blocked = the ray stopped on a surface, and the colour is that surface's verdict.
				var c := col_bulb if not e["blocked"] else (col_lit if e["verdict"] == "lit" else col_shadowed)
				_line(e["from"], e["to"], c)
			"spill":
				_line(e["from"], e["to"], col_spill)
			"shadow":
				# Fired FROM the lamp. Drawn last-ish and in yellow because it is the leg with no
				# other way of being seen, and the usual answer to "why can't it see that?".
				_line(e["from"], e["to"], col_shadow_ray if not e["blocked"] else col_shadowed)
			"point":
				var vc: Color = col_lit
				if e["verdict"] == "shadowed":
					vc = col_shadowed
				elif e["verdict"] == "outside":
					vc = col_outside
				_cross(e["at"], 0.25, vc)

	# The reachability ray — a separate slot because it is cast every frame, not once per scan
	# (`creature.gd`). Being blocked here forbids DRINKING even when the creature can plainly see
	# the light, which is the single most confusing behaviour to watch without this line.
	var rr: Dictionary = snap["reach_ray"]
	if not rr.is_empty() and is_instance_valid(rr["lamp"]):
		_line(rr["from"], rr["stopped_at"], col_lit if rr["reachable"] else col_shadowed)

## The text block. Everything here is a number the creature or the lamp already reported; nothing is
## recomputed, including the ray counts, which are tallies of what was actually cast.
func _compose_readout(aimed) -> String:
	var lines := ["[0] DEBUG VIEW"]
	if not is_instance_valid(aimed):
		lines.append("look at a fixture or a creature for detail")
		return "\n".join(lines)

	lines.append("aimed   %s" % aimed.name)

	if aimed.has_method("current_reach"):
		var size = aimed.get("area_size")
		lines.append("emitter %s" % ("%.2f × %.2f m  (%.2f m²)" % [size.x, size.y, aimed.call("emitter_area")] if size != null else "point (%.2f m² by convention)" % aimed.call("emitter_area")))
		lines.append("energy  %.3f / %.3f    %s" % [aimed.get("energy"), aimed.get("max_energy"), "LIT" if aimed.call("is_lit") else "DEAD"])
		lines.append("throw   %.2f m         reach %.2f m" % [aimed.call("current_throw"), aimed.call("current_reach")])
		lines.append("regen r %.3f/s" % aimed.get("regen_rate"))
		return "\n".join(lines)

	if not aimed.has_method("debug_snapshot"):
		return "\n".join(lines)

	var snap: Dictionary = aimed.call("debug_snapshot")
	var target = snap["target"]
	lines.append("state   %s" % snap["state"])
	lines.append("target  %s" % (target.name if is_instance_valid(target) else "—"))
	lines.append("sense   %.1f m   stop %.1f m" % [snap["sense_radius"], snap["stop_distance"]])

	# THE DISTANCE GATE, spelled out per fixture. A candidate rejected here cost no ray and left no
	# other mark, so this table is the only place the most common "why is it ignoring that lamp?"
	# is answerable.
	lines.append("")
	lines.append("gate    (distance ≤ sense + reach)")
	for g in snap["gate"] as Array:
		if not is_instance_valid(g["lamp"]):
			continue
		lines.append("  %-16s %5.1f %s %5.1f  %s" % [
			g["lamp"].name, g["distance"], "≤" if g["passed"] else ">",
			snap["sense_radius"] + g["reach"], "PASS" if g["passed"] else "fail"])

	# Ray tallies. `aim 4 / spill 0` is a creature that saw the bulb immediately; `spill 24` means
	# the bulb was hidden and it paid for the whole fan.
	var n := {"aim": 0, "spill": 0, "shadow": 0}
	var verdicts := {"lit": 0, "shadowed": 0, "outside": 0}
	for e in snap["trace"] as Array:
		if e["kind"] == "point":
			verdicts[e["verdict"]] += 1
		else:
			n[e["kind"]] += 1
	lines.append("")
	lines.append("last scan  aim %d   spill %d   emitter-ray %d" % [n["aim"], n["spill"], n["shadow"]])
	lines.append("points     lit %d   shadowed %d   outside %d" % [verdicts["lit"], verdicts["shadowed"], verdicts["outside"]])
	return "\n".join(lines)

# ─────────────────────────────────────────────────────────────────────────────────────────────
# PICKING AND PRIMITIVES
# ─────────────────────────────────────────────────────────────────────────────────────────────

## What the crosshair is on, across both groups. Angular, not a raycast, for the same reason
## `player._aimed_lamp()` is: neither lamps nor the point of interest on a creature carries a
## collider you could reliably hit, and "closest to where I am looking" is what the eye means anyway.
func _aimed_node(camera: Camera3D) -> Node:
	if camera == null:
		return null
	var origin := camera.global_position
	var forward := -camera.global_transform.basis.z
	var best: Node = null
	var best_dot := cos(deg_to_rad(aim_cone))
	for group in ["lamps", "creatures"]:
		for n in get_tree().get_nodes_in_group(group):
			var node := n as Node3D
			if node == null:
				continue
			var to := node.global_position - origin
			if to.length() < 0.01:
				continue
			var d := forward.dot(to.normalized())
			if d > best_dot:
				best_dot = d
				best = node
	return best

func _line(a: Vector3, b: Vector3, c: Color) -> void:
	_v.push_back(a); _c.push_back(c)
	_v.push_back(b); _c.push_back(c)

## A 3D X — three short segments on the three axes. Readable from any angle, unlike a flat marker
## that vanishes when you view it edge-on.
func _cross(p: Vector3, r: float, c: Color) -> void:
	_line(p - Vector3.RIGHT * r, p + Vector3.RIGHT * r, c)
	_line(p - Vector3.UP * r, p + Vector3.UP * r, c)
	_line(p - Vector3.BACK * r, p + Vector3.BACK * r, c)

## A wire sphere as three great circles. Enough to read a radius by eye and cheap — 3 × 24 segments.
func _sphere(centre: Vector3, radius: float, c: Color, segments := 24) -> void:
	if radius <= 0.01:
		return
	for axis in 3:
		var prev := Vector3.ZERO
		for i in segments + 1:
			var a := TAU * float(i) / float(segments)
			var p := Vector3.ZERO
			match axis:
				0: p = Vector3(cos(a), sin(a), 0.0)
				1: p = Vector3(cos(a), 0.0, sin(a))
				2: p = Vector3(0.0, cos(a), sin(a))
			p = centre + p * radius
			if i > 0:
				_line(prev, p, c)
			prev = p

## Push the frame's lines into the mesh as ONE surface. One surface is one draw call — the reason
## colour rides on the vertices rather than on a material per verdict.
func _flush() -> void:
	_mesh.clear_surfaces()
	if _v.is_empty():
		return   # `surface_end()` with no vertices is an error, and an empty frame is legitimate
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _material)
	for i in _v.size():
		_mesh.surface_set_color(_c[i])
		_mesh.surface_add_vertex(_v[i])
	_mesh.surface_end()

## Take the next label from the pool, growing it if needed. `fixed_size` keeps the text the same
## size on screen however far away it is, which is what you want for an annotation and the opposite
## of what you want for a sign in the world.
func _label(at: Vector3, text: String, c: Color) -> void:
	if _label_used >= _labels.size():
		var l := Label3D.new()
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.fixed_size = true
		l.no_depth_test = true
		l.pixel_size = 0.0006
		l.outline_size = 12
		l.outline_modulate = Color(0, 0, 0, 0.9)
		l.top_level = true
		add_child(l)
		_labels.append(l)
	var label := _labels[_label_used]
	label.global_position = at
	label.text = text
	label.modulate = c
	label.visible = true
	_label_used += 1

func _hide_unused_labels() -> void:
	for i in range(_label_used, _labels.size()):
		_labels[i].visible = false
