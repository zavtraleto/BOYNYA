extends CharacterBody3D

const LedgeDetector = preload("res://ledge_detector.gd")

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
@export var thrown_mushroom_scene: PackedScene
@export var charge_seconds := 1.0        ## time to reach max strength
@export var min_throw_force := 3.0       ## impulse at zero charge (a light toss)
@export var max_throw_force := 14.0      ## impulse cap (the force "threshold")
@export var toss_arc_up := 0.55          ## upward lob at zero charge — the close parabola
@export var throw_arc_up := 0.05         ## upward lob at full charge — the flat baseball line

@export_group("Debug")
@export var debug_drink_rate := 1.5      ## K: energy/sec the debug drain pulls (must exceed a lamp's regen_rate so d > r)
@export var debug_regen_rate := 2.0      ## L: energy/sec the debug refill pushes

@onready var camera: Camera3D = $Camera3D
@onready var interact_ray: RayCast3D = $Camera3D/RayCast3D
@onready var hand: Node3D = $Camera3D/Hand
@onready var hud = $HUD/Crosshair
@onready var ledge_detector: LedgeDetector = $LedgeDetector

var held_object = null
var held_visual: MeshInstance3D = null
var charging := false
var charge := 0.0

var state := State.NORMAL
var _hang_position := Vector3.ZERO
var _stand_position := Vector3.ZERO
var _state_time := 0.0
var _climb_height := 0.0                  ## vertical span of the current climb, for pacing

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		# Drop a stale reference if the held object dislodged itself.
		if held_object != null and not is_instance_valid(held_object):
			held_object = null
		if held_object != null:
			held_object.add_pull(event.relative)
		else:
			rotate_y(-event.relative.x * mouse_sensitivity)
			camera.rotate_x(-event.relative.y * mouse_sensitivity)
			camera.rotation.x = clamp(camera.rotation.x, -1.5, 1.5)
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if event.is_action_pressed("grab"):
		# Mushroom in hand -> charge a throw. Otherwise try to grab the world.
		if held_visual != null:
			charging = true
			charge = 0.0
		else:
			_try_grab()
	if event.is_action_released("grab"):
		if charging:
			_throw()
		else:
			_release()
	if event.is_action_pressed("debug_spawn"):
		_debug_spawn_mushroom()

func _try_grab() -> void:
	if not interact_ray.is_colliding():
		return
	var target := interact_ray.get_collider()
	if target and target.has_method("grab") and target.grab(camera):
		held_object = target
		if target.has_signal("picked_up") and not target.picked_up.is_connected(_on_mushroom_picked_up):
			target.picked_up.connect(_on_mushroom_picked_up)

func _on_mushroom_picked_up(mushroom) -> void:
	_put_in_hand(mushroom.get_display_mesh())

func _put_in_hand(mesh: Mesh) -> void:
	if mesh == null:
		return
	# Replace whatever is currently in hand.
	if is_instance_valid(held_visual):
		held_visual.queue_free()
	held_visual = MeshInstance3D.new()
	held_visual.mesh = mesh
	hand.add_child(held_visual)

func _debug_spawn_mushroom() -> void:
	# Dev-only: seed the hand with the generic thrown-prop mesh so throwing is
	# testable without picking one off a wall. Replaces whatever's in hand.
	if thrown_mushroom_scene == null:
		return
	var temp = thrown_mushroom_scene.instantiate()
	_put_in_hand(temp.get_display_mesh())
	temp.free()

func _release() -> void:
	if held_object != null and is_instance_valid(held_object):
		held_object.release()
	held_object = null

func _throw() -> void:
	charging = false
	hud.hide_charge()
	if held_visual == null or thrown_mushroom_scene == null:
		return

	var strength := clampf(charge / charge_seconds, 0.0, 1.0)
	var force := lerpf(min_throw_force, max_throw_force, strength)
	# More charge -> flatter arc: a quick click lobs high and close, a full hold
	# throws nearly straight and far.
	var arc := lerpf(toss_arc_up, throw_arc_up, strength)
	var dir := (-camera.global_transform.basis.z + Vector3.UP * arc).normalized()

	# Drop the held visual and spawn a physics prop where the hand is.
	held_visual.queue_free()
	held_visual = null

	# Spawn a bit forward of the hand with a clean (unscaled) basis so the
	# RigidBody physics stays sane and it clears the player capsule.
	var spawn_pos := hand.global_position + dir * 0.3
	var prop = thrown_mushroom_scene.instantiate()
	get_tree().current_scene.add_child(prop)
	prop.throw(dir * force, Transform3D(Basis.IDENTITY, spawn_pos))

func _update_charge(delta: float) -> void:
	if not charging:
		return
	charge = min(charge_seconds, charge + delta)
	hud.set_charge(charge / charge_seconds)

func _update_crosshair() -> void:
	# Highlight only when empty-handed and aiming at something grabbable.
	var target = interact_ray.get_collider() if interact_ray.is_colliding() else null
	var can_grab := held_visual == null and target != null and target.has_method("grab")
	hud.set_target_highlight(can_grab)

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
		var to_lamp := lamp.global_position - cam_origin
		if to_lamp.length() < 0.01:
			continue
		var d := cam_forward.dot(to_lamp.normalized())
		if d > best_dot:
			best_dot = d
			best = lamp
	return best

func _physics_process(delta: float) -> void:
	_update_charge(delta)
	_update_crosshair()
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
