extends CharacterBody3D

const LedgeDetector = preload("res://entities/player/ledge_detector.gd")
## The Svetovik as it exists in the hand: a mesh plus a lamp that starts dead and wakes on a fuse.
## Preloaded as a const rather than exposed as an @export like `svetovik_scene`, because it is not
## a designer's choice — it is the same mushroom seen from the hand side, and swapping one without
## the other would be a bug, not a variant.
const HELD_SVETOVIK := preload("res://entities/throwables/held_svetovik.tscn")

## Emitted the moment a creature touches us, just before the floor reloads. This is a SEAM,
## not a feature: nothing listens yet. A future death fade / caught-sound / stat counter
## hangs off this signal without having to restructure the death path. Signals are the
## observer pattern — the player announces "I died" and doesn't care who (if anyone) hears.
signal died

enum State { NORMAL, HANGING, MANTLING }

@export var speed := 5.0
@export var mouse_sensitivity := 0.002

@export_group("Jump & Mantle")
@export var jump_velocity := 4.5          ## ~1.03m apex at default gravity
@export var mantle_min_height := 1.0      ## waist — below this you just jump on top
@export var mantle_max_height := 2.5      ## top of the jump-and-grab reach
@export var max_step_height := 0.35       ## curbs/stairs up to this rise are stepped over invisibly
@export var hang_duration := 0.05         ## brief beat before the climb commits
@export var mantle_rise_time := 0.15      ## phase 1 base: clear the lip (scales with height)
@export var mantle_forward_time := 0.2    ## phase 2: step onto the surface

@export_group("Throw")
@export var svetovik_scene: PackedScene   ## Svetovik — right hand, left click
@export var svetoed_scene: PackedScene           ## Svetoed — left hand, right click
@export var throw_force := 16.0          ## single fixed impulse — aim and click, no charge (flies far)
@export var throw_arc_up := 0.05         ## slight upward lob — the flat baseball line
@export var svetoed_aim_cone := 12.0     ## half-angle (deg) of the Svetoed lock-on cone toward the crosshair

@export_group("Inventory")
## Per-floor stock carried in the pocket. This is the live remaining count — it is
## decremented in place as you take mushrooms out. It is a PRIMARY difficulty knob:
## DESIGN.md "Лимит Световиков — обязателен, не опционален". A floor scene sets these.
@export var svetovik_pocket := 3
@export var svetoed_pocket := 3

@export_group("Debug")
@export var debug_drink_rate := 1.5      ## K: energy/sec the debug drain pulls (must exceed a lamp's regen_rate so d > r)
@export var debug_regen_rate := 2.0      ## L: energy/sec the debug refill pushes

@onready var camera: Camera3D = $Camera3D
@onready var hand: Node3D = $Camera3D/Hand           ## right hand: Svetovik
@onready var hand_left: Node3D = $Camera3D/HandLeft  ## left hand: Svetoed
@onready var ledge_detector: LedgeDetector = $LedgeDetector
@onready var hud = $HUD/Crosshair                    ## bottom-left pocket counter (hud.gd); we own it, so we push counts down
## Contact-with-creature kill is detected PLAYER-SIDE (project invariant): this Area3D rides on
## us and reports creatures that overlap it. The creature never references us, has no collision
## callback pointing our way — a creature is a function of light only. The dependency lives here.
@onready var kill_zone: Area3D = $KillZone

const WORLD_MASK := 1   ## light-of-sight rays test only level geometry (layer 1)

## Latches true the instant we're killed, so a second overlap in the same frame (or the frames
## before the deferred reload actually runs) can't fire the death path twice.
var _dead := false

## The right hand holds a live HeldSvetovik node (mesh + waking lamp), not a bare mesh — taking
## one out starts a fuse we do not control. Typed as Node3D because that node is a Node3D, and
## because every check we make on it here is just "is something in the hand".
var held_visual: Node3D = null               ## Svetovik in the right hand — dim, then loud
var held_visual_left: MeshInstance3D = null  ## Svetoed mesh in the left hand (inert: it eats light, it has none to give)

var _auto_supply := false                 ## DEBUG toggle (M): when on, hands auto-reload forever and the pocket never drains
var _lamp_debug := false                  ## DEBUG toggle (F3): show the nearest lamp's live audio parameters

var state := State.NORMAL
var _hang_position := Vector3.ZERO
var _stand_position := Vector3.ZERO
var _state_time := 0.0
var _climb_height := 0.0                  ## vertical span of the current climb, for pacing

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# Hands start EMPTY — you must take a mushroom out of the pocket (keys 1/2) before you can
	# throw it. Show the starting pocket stock in the HUD right away.
	_update_hud()
	# Wire the kill area. `body_entered` is Godot's Area3D signal: it fires once for each
	# PhysicsBody3D that starts overlapping. Because the area's collision_mask is the creatures
	# layer ONLY, this can only ever fire for a creature — so the callback needs no test to
	# identify the body, and we never have to name the player from a creature's side.
	kill_zone.body_entered.connect(_on_kill_zone_body_entered)

## A creature touched us → die and restart the floor. We reload the WHOLE current scene
## (main.tscn = Player + floor) rather than hand-resetting state: reload rebuilds every node
## from its authored values, so the player returns to the start, the pocket refills to its
## scene-set stock, every creature snaps back to its spawn, and lamp energy resets — all for
## free, no per-node reset code. Matches the short-floor design ("этаж заново").
##
## The reload is DEFERRED. `body_entered` is emitted mid-physics-flush, while the physics
## server is still iterating bodies; freeing and rebuilding the whole tree at that instant is
## unsafe. `call_deferred` queues the call to run at idle time, after the frame settles.
func _on_kill_zone_body_entered(_body: Node) -> void:
	if _dead:
		return
	_dead = true
	died.emit()
	get_tree().call_deferred("reload_current_scene")

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		rotate_y(-event.relative.x * mouse_sensitivity)
		camera.rotate_x(-event.relative.y * mouse_sensitivity)
		camera.rotation.x = clamp(camera.rotation.x, -1.5, 1.5)
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if event.is_action_pressed("take_svetovik"):
		_take_out_svetovik()   # key 1: pull a Svetovik from the pocket into the right hand
	if event.is_action_pressed("take_svetoed"):
		_take_out_svetoed()    # key 2: pull a Svetoed from the pocket into the left hand
	if event.is_action_pressed("grab"):
		_throw()               # left click throws whatever is in the right hand (nothing if empty)
	if event.is_action_pressed("throw_svetoed"):
		_throw_svetoed()       # right click throws the left hand
	if event.is_action_pressed("debug_spawn"):
		_toggle_auto_supply()  # M: DEBUG — flip infinite auto-supply on/off

	# F3: DEBUG — audio readout for the nearest lamp.
	#
	# Read as a RAW KEY rather than through an input action, unlike every other binding in this
	# file. Actions live in project.godot, which this project does not edit; a raw keycode check
	# is the honest way to add a developer key without one. `echo` is the auto-repeat a held key
	# generates — without that guard, holding F3 would toggle it dozens of times a second.
	# `keycode` is the label printed on the key (layout-dependent); `physical_keycode` would be the
	# physical position. For a function key the two agree, and the label is what the user is told.
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F3:
		_lamp_debug = not _lamp_debug
		if not _lamp_debug and hud and hud.has_method("set_lamp_debug"):
			hud.set_lamp_debug({})   # one final empty push clears the block

## Show `mesh` in `hand_node`, replacing whatever prior visual it held. Returns the new visual
## (or the old one untouched if mesh is null). Shared by both hands so they stay in lockstep.
func _spawn_hand_visual(mesh: Mesh, hand_node: Node3D, current: MeshInstance3D) -> MeshInstance3D:
	if mesh == null:
		return current
	if is_instance_valid(current):
		current.queue_free()
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	hand_node.add_child(visual)
	return visual

## Take a Svetovik out of the pocket and into the right hand. No-op if the hand is already
## holding one (you must throw before staging the next) or the pocket is empty. Decrements the
## pocket here — the count you see is the count you'll be able to take out.
func _take_out_svetovik() -> void:
	if held_visual != null or svetovik_pocket <= 0 or svetovik_scene == null:
		return
	svetovik_pocket -= 1
	_load_svetovik_hand()
	_update_hud()

func _take_out_svetoed() -> void:
	if held_visual_left != null or svetoed_pocket <= 0 or svetoed_scene == null:
		return
	svetoed_pocket -= 1
	_load_svetoed_hand()
	_update_hud()

## Put a Svetovik in the right hand. It does not touch the pocket count, so both the take-out path
## (which already decremented) and the debug auto-supply (which must not drain the pocket) can
## share it. Instances the thrown prop only to borrow its display mesh, then frees that throwaway
## instance — one source of truth for what a Svetovik looks like.
##
## Unlike the left hand this is NOT just a visual: the node we add owns a fuse and a lamp that
## starts dead and cold, and after a few seconds lights up on you. From here on, arming is a
## commitment — there is no key that puts it back.
##
## Note the order: configure the node, THEN add it to the tree. `_ready()` fires on entering the
## tree, and the held Svetovik's lamp builds its glow material out of the mesh during its own
## `_ready` — hand the mesh over afterwards and it would find nothing there.
func _load_svetovik_hand() -> void:
	if svetovik_scene == null:
		return
	if is_instance_valid(held_visual):
		held_visual.queue_free()
	var temp = svetovik_scene.instantiate()
	# Untyped, like `temp` above: `instantiate()` hands back a plain Node, so a typed local would
	# reject `show_mesh()` at compile time — the method lives on the script, not on the class.
	var held = HELD_SVETOVIK.instantiate()
	held.show_mesh(temp.get_display_mesh())
	temp.free()
	hand.add_child(held)
	held_visual = held

func _load_svetoed_hand() -> void:
	if svetoed_scene == null:
		return
	var temp = svetoed_scene.instantiate()
	held_visual_left = _spawn_hand_visual(temp.get_display_mesh(), hand_left, held_visual_left)
	temp.free()

## DEBUG (M): flip infinite auto-supply. On, every throw instantly reloads that hand and the
## pocket never drains — the old frictionless prototyping behaviour, now opt-in. Flipping it on
## tops up any empty hand so you're armed immediately. Off restores real inventory rules.
func _toggle_auto_supply() -> void:
	_auto_supply = not _auto_supply
	if _auto_supply:
		if held_visual == null:
			_load_svetovik_hand()
		if held_visual_left == null:
			_load_svetoed_hand()
	_update_hud()

## Push the current pocket counts (and the debug flag) down to the HUD we own. Parent-to-child
## state flows as a direct call; signals are reserved for the other direction (child notifying up).
func _update_hud() -> void:
	if hud and hud.has_method("set_counts"):
		hud.set_counts(svetovik_pocket, svetoed_pocket, _auto_supply)

func _throw() -> void:
	if held_visual == null or svetovik_scene == null:
		return

	# One fixed strength every time — aim and click. Slight upward lob, flies far.
	var dir := (-camera.global_transform.basis.z + Vector3.UP * throw_arc_up).normalized()

	# Drop the held visual and spawn a physics prop where the hand is.
	held_visual.queue_free()
	held_visual = null

	# Spawn a bit forward of the hand with a clean (unscaled) basis so the
	# RigidBody physics stays sane and it clears the player capsule.
	var spawn_pos := hand.global_position + dir * 0.3
	var prop = svetovik_scene.instantiate()
	get_tree().current_scene.add_child(prop)
	prop.throw(dir * throw_force, Transform3D(Basis.IDENTITY, spawn_pos))

	# Real inventory: the hand stays empty until you take out the next one. The debug auto-supply
	# reloads instantly (no pocket cost) so throwing is frictionless while prototyping.
	if _auto_supply:
		_load_svetovik_hand()
	_update_hud()

func _throw_svetoed() -> void:
	if held_visual_left == null or svetoed_scene == null:
		return

	var dir := (-camera.global_transform.basis.z + Vector3.UP * throw_arc_up).normalized()

	# Drop the held visual and spawn the eater a bit forward of the left hand.
	held_visual_left.queue_free()
	held_visual_left = null

	var spawn_pos := hand_left.global_position + dir * 0.3
	var xform := Transform3D(Basis.IDENTITY, spawn_pos)
	var prop = svetoed_scene.instantiate()
	get_tree().current_scene.add_child(prop)

	# Lock the lit source under the crosshair (if any) and home to it; a whiff falls inert.
	var target := _aimed_lit_light()
	if target != null:
		prop.home_to(target, xform)
	else:
		prop.throw_inert(dir * throw_force, xform)

	# Same as the right hand: empty until re-armed, unless debug auto-supply is on.
	if _auto_supply:
		_load_svetoed_hand()
	_update_hud()

## The lit light source nearest the crosshair bearing, within the aim cone AND in clear line of
## sight, else null. Scans "lights" (lit only — you can't eat a dead lamp) not "lamps", and unlike
## the debug _aimed_lamp() it requires an unobstructed line: lamps carry no collider, so any world
## hit between here and the lamp is a wall in the way.
func _aimed_lit_light() -> Node3D:
	var cam_origin := camera.global_position
	var cam_forward := -camera.global_transform.basis.z
	var best: Node3D = null
	var best_dot := cos(deg_to_rad(svetoed_aim_cone))
	var space := get_world_3d().direct_space_state
	for node in get_tree().get_nodes_in_group("lights"):
		var lamp := node as Node3D
		if lamp == null:
			continue
		if _is_in_our_hand(lamp):
			continue
		var to_lamp := lamp.global_position - cam_origin
		if to_lamp.length() < 0.01:
			continue
		var d := cam_forward.dot(to_lamp.normalized())
		if d <= best_dot:
			continue
		# Within the cone — require clear line of sight. Lamps have no collider, so a clear
		# line returns no hit; any hit is level geometry blocking the throw.
		var params := PhysicsRayQueryParameters3D.create(cam_origin, lamp.global_position, WORLD_MASK, [get_rid()])
		if not space.intersect_ray(params).is_empty():
			continue
		best_dot = d
		best = lamp
	return best

## True for a light that rides on us — i.e. the Svetovik waking in our own hand.
##
## Both aim scans pick their target by ANGLE from the camera, and a mushroom held in front of the
## camera sits dead centre of that cone. Without this, a lit hand Svetovik would beat every lamp
## in the room: right-clicking a Svetoed would send it into our own fist, and the debug drain keys
## would work on our hand instead of the wall. `is_ancestor_of` walks up the parent chain, and the
## hand light is a grandchild of Camera3D which is a child of us — so the test is exact and needs
## no group, flag, or name comparison.
func _is_in_our_hand(lamp: Node) -> bool:
	return is_ancestor_of(lamp)

func _debug_lamp_controls(delta: float) -> void:
	# DEV ONLY: stand in for a creature until they exist. K drains the aimed lamp, L
	# refills it. Retire this (and the two input actions) once creatures drink for real.
	var draining := Input.is_action_pressed("debug_drain")
	var regening := Input.is_action_pressed("debug_regen")
	if not draining and not regening:
		return
	var lamp := _aimed_lamp()
	if lamp == null:
		return
	if draining and lamp.has_method("drink"):
		lamp.drink(debug_drink_rate)
	if regening and lamp.has_method("debug_add_energy"):
		lamp.debug_add_energy(debug_regen_rate * delta)

func _aimed_lamp() -> Node3D:
	# Lights carry no collider, so aim by angle instead of a raycast: pick the lamp
	# whose direction sits closest to where the camera looks, within a small cone. Scans
	# "lamps" (all lamps) not "lights" (lit only), so a dead lamp stays targetable for L.
	var cam_origin := camera.global_position
	var cam_forward := -camera.global_transform.basis.z
	var best: Node3D = null
	var best_dot := cos(deg_to_rad(12.0))
	for node in get_tree().get_nodes_in_group("lamps"):
		var lamp := node as Node3D
		if lamp == null:
			continue
		if _is_in_our_hand(lamp):
			continue
		var to_lamp := lamp.global_position - cam_origin
		if to_lamp.length() < 0.01:
			continue
		var d := cam_forward.dot(to_lamp.normalized())
		if d > best_dot:
			best_dot = d
			best = lamp
	return best

## DEBUG (F3). Find the nearest lamp, ask its audio component what it is currently feeding the
## mixer, and push it to the HUD. Runs in `_process` rather than `_physics_process` because it is
## a display: it moves no body and casts no ray, and a readout that updates with the rendered frame
## matches what the eye expects. Gated on the toggle, so it costs literally nothing when off.
##
## WHICH WAY THIS DEPENDENCY POINTS is the thing to notice. The PLAYER asks which lamp is nearest
## to it. The lamp's audio component never asks where the player is — it cannot, it has no
## reference to us, and in `creature_audio.gd` the same absence is a project invariant rather than
## a preference. Distance only ever reaches audio through 3D attenuation in the audio server.
func _process(_delta: float) -> void:
	if not _lamp_debug or hud == null or not hud.has_method("set_lamp_debug"):
		return
	var nearest: Node3D = null
	var best := INF
	for node in get_tree().get_nodes_in_group("lamps"):
		var lamp := node as Node3D
		if lamp == null:
			continue
		var d := global_position.distance_to(lamp.global_position)
		if d < best:
			best = d
			nearest = lamp
	if nearest == null:
		hud.set_lamp_debug({})
		return
	# Duck-typed, like every other cross-node call in this project: we ask whether the thing can
	# answer, not what class it is. A lamp with its Audio child deleted simply reports nothing.
	var audio := nearest.get_node_or_null("Audio")
	if audio == null or not audio.has_method("debug_readout"):
		hud.set_lamp_debug({"name": nearest.name, "distance": best, "bus": "no Audio child"})
		return
	var data: Dictionary = audio.debug_readout()
	# The component reports its own numbers; identity and distance are OUR facts, so we add them
	# here rather than making the component ask who is looking at it.
	data["name"] = nearest.name
	data["distance"] = best
	hud.set_lamp_debug(data)

func _physics_process(delta: float) -> void:
	_debug_lamp_controls(delta)

	match state:
		State.NORMAL:
			_process_normal(delta)
		State.HANGING:
			_process_hanging(delta)
		State.MANTLING:
			_process_mantling(delta)

func _process_normal(delta: float) -> void:
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")

	if is_on_floor():
		if Input.is_action_just_pressed("jump"):
			velocity.y = jump_velocity
	else:
		velocity += get_gravity() * delta
		# Airborne with jump held: reach for a ledge.
		if Input.is_action_pressed("jump") and _try_grab_ledge():
			return

	var direction := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	if direction:
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
	else:
		velocity.x = move_toward(velocity.x, 0, speed)
		velocity.z = move_toward(velocity.z, 0, speed)

	# Remember the horizontal move we wanted before slides clamp it — the step
	# assist replays it one step higher.
	var horizontal := Vector3(velocity.x, 0.0, velocity.z) * delta
	move_and_slide()
	_resolve_step_up(horizontal)

func _try_grab_ledge() -> bool:
	var ledge := ledge_detector.find_ledge(mantle_min_height, mantle_max_height)
	if ledge.is_empty():
		return false
	_begin_climb(ledge)
	state = State.HANGING
	return true

func _resolve_step_up(horizontal: Vector3) -> void:
	# Invisible step assist: CharacterBody3D has no step offset, so a low curb or
	# stair would hard-stop us. When a wall blocks us on the ground, replay the
	# intended move one step higher and settle back down — no jump, no launch.
	if not is_on_floor() or not is_on_wall():
		return
	if horizontal.length() < 0.001:
		return

	var start := global_transform
	var xform := start
	var col := KinematicCollision3D.new()

	# 1. Rise a step's worth — abort if a ceiling is in the way.
	if test_move(xform, Vector3.UP * max_step_height):
		return
	xform.origin += Vector3.UP * max_step_height

	# 2. Cross over where the wall was. If it blocks us short, it's taller than a step.
	if test_move(xform, horizontal, col):
		if col.get_travel().length() < horizontal.length() * 0.5:
			return
		xform.origin += col.get_travel()
	else:
		xform.origin += horizontal

	# 3. Settle back down onto the ledge top.
	if not test_move(xform, Vector3.DOWN * (max_step_height + 0.05), col):
		return
	if col.get_normal().angle_to(Vector3.UP) > floor_max_angle:
		return  # a slope or wall, not a floor
	xform.origin += col.get_travel()

	# Only commit if we actually gained height (ignore flat ground and side walls).
	if xform.origin.y <= start.origin.y + 0.02:
		return
	global_position = xform.origin
	velocity.y = 0.0

func _begin_climb(ledge: Dictionary) -> void:
	_hang_position = ledge.hang_position
	_stand_position = ledge.stand_position
	_climb_height = maxf(_stand_position.y - _hang_position.y, 0.0)
	global_position = _hang_position
	velocity = Vector3.ZERO
	_state_time = 0.0

func _process_hanging(delta: float) -> void:
	# Let go and you fall — this is the only way out before the climb commits.
	if not Input.is_action_pressed("jump"):
		state = State.NORMAL
		return

	global_position = _hang_position
	_state_time += delta
	if _state_time >= hang_duration:
		_state_time = 0.0
		state = State.MANTLING

func _process_mantling(delta: float) -> void:
	_state_time += delta
	# Rise clear of the lip first, then step in. A straight lerp would drag the
	# capsule through the ledge corner. Phase 1 scales with the climb height so a
	# knee-high vault snaps up while a 2.5m climb reads as a longer haul.
	var rise := mantle_rise_time * clampf(_climb_height / 1.5, 0.4, 1.6)
	var apex := Vector3(_hang_position.x, _stand_position.y, _hang_position.z)
	if _state_time < rise:
		# Ease-out so the lift is quick off the mark and never feels stuck.
		var t := ease(_state_time / rise, 0.4)
		global_position = _hang_position.lerp(apex, t)
	elif _state_time < rise + mantle_forward_time:
		var t := (_state_time - rise) / mantle_forward_time
		global_position = apex.lerp(_stand_position, t)
	else:
		global_position = _stand_position
		state = State.NORMAL
