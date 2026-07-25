extends CharacterBody3D

## A creature is a function of light. Exactly three states, and it never perceives the
## player — it only queries the "lights" group and the world geometry.
##
##   SEEKING   — a live light is visible within `sight_radius` by line of sight → walk
##               straight toward the nearest such light.
##   DRINKING  — parked at a light (within `stop_distance`) → drink `drink_rate`/sec until the
##               light dies. Draws stack across creatures. Silent.
##   WANDERING — nothing visible → go straight until geometry, then hug the wall with one
##               shoulder (right-hand rule) until a light comes into view.
##
## Perception is throttled to a jittered interval so a crowd of creatures stays cheap. Every
## ray hits the WORLD layer only — never creatures or the player — which is how sight stays
## honest without the creature ever referencing the player.

enum State { SEEKING, DRINKING, WANDERING }

const WORLD_MASK := 1   ## rays test only level geometry (layer 1); creatures/player live elsewhere

@export var move_speed := 2.0        ## horizontal speed (m/s)
@export var stop_distance := 1.0     ## how close counts as arrived / within drinking range
@export var sight_radius := 14.0     ## R: how far a light can be seen — the key level number
@export var drink_rate := 1.5        ## d: energy/sec pulled from a light (keep d > lamp regen r)
@export var rescan_min := 0.2        ## min gap between perception scans (never a constant)
@export var rescan_max := 0.5        ## max gap
@export var follow_right := true     ## wall-follow shoulder side — the designer's routing knob
@export var turn_speed := 3.0        ## wall-follow steering rate
@export var probe_ahead := 1.5       ## wall-follow feeler length, forward
@export var probe_side := 1.2        ## wall-follow feeler length, shoulder

var _state := State.WANDERING
var _target: Node3D = null
var _heading := Vector3.FORWARD      ## unit, horizontal; the direction WANDERING walks
var _engaged := false                ## true once wall-following has actually met a wall
var _rescan_timer := 0.0

func _ready() -> void:
	# Seed the wander heading from the creature's editor facing, so its initial groping
	# direction is a design choice. Fall back to FORWARD if it points straight up/down.
	_heading = _flat(-global_transform.basis.z)
	if _heading.length() < 0.01:
		_heading = Vector3.FORWARD
	_heading = _heading.normalized()

func _physics_process(delta: float) -> void:
	# Drop a target the instant it dies (dead lamps leave "lights") and re-scan now.
	if _target != null and not _is_live(_target):
		_target = null
		_rescan_timer = 0.0

	_rescan_timer -= delta
	if _rescan_timer <= 0.0:
		_target = _perceive()
		_rescan_timer = randf_range(rescan_min, rescan_max)

	if _target == null:
		_state = State.WANDERING
	elif _flat(_target.global_position - global_position).length() <= stop_distance:
		_state = State.DRINKING
	else:
		_state = State.SEEKING

	match _state:
		State.DRINKING:
			_engaged = false
			velocity = Vector3.ZERO
			move_and_slide()
			_target.call("drink", drink_rate)   # duck-typed: every "lights" member is a lamp
		State.SEEKING:
			_engaged = false
			var dir := _flat(_target.global_position - global_position).normalized()
			velocity = dir * move_speed
			move_and_slide()
		State.WANDERING:
			_wall_follow(delta)

## Nearest live light with clear line of sight within R, else null.
func _perceive() -> Node3D:
	var seen: Array = []
	for l in get_tree().get_nodes_in_group("lights"):
		if l is Node3D:
			var d: float = global_position.distance_to(l.global_position)
			if d <= sight_radius:
				seen.append([d, l])
	seen.sort_custom(func(a, b): return a[0] < b[0])
	for entry in seen:
		if _los_clear(entry[1].global_position):
			return entry[1]
	return null

func _is_live(l: Node) -> bool:
	return is_instance_valid(l) and l.is_in_group("lights")

## True if nothing on the world layer blocks the straight line before `to_pos`. A hit at the
## target's own position (a Svetovik's body) still counts as clear; static lamps have no
## collider, so an unobstructed ray simply misses.
func _los_clear(to_pos: Vector3) -> bool:
	var params := PhysicsRayQueryParameters3D.create(global_position, to_pos, WORLD_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return true
	return global_position.distance_to(hit.position) >= global_position.distance_to(to_pos) - 0.5

## Forward-until-geometry, then hug the wall with one shoulder (right-hand rule).
func _wall_follow(delta: float) -> void:
	var shoulder := _heading.cross(Vector3.UP)
	if not follow_right:
		shoulder = -shoulder

	var forward_blocked := _probe(_heading, probe_ahead)
	var wall_on_shoulder := _probe(shoulder, probe_side)

	if forward_blocked:
		# Concave corner — turn away from the shoulder to follow the wall around.
		_engaged = true
		_heading = _heading - shoulder * turn_speed * delta
	elif wall_on_shoulder:
		# Hugging cleanly — hold the line.
		_engaged = true
	elif _engaged:
		# Convex corner — the wall fell away; curve toward the shoulder to keep it.
		_heading = _heading + shoulder * turn_speed * delta
	# else: not engaged yet — keep going straight until a probe meets geometry.

	_heading = _flat(_heading).normalized()
	velocity = _heading * move_speed
	move_and_slide()

func _probe(dir: Vector3, length: float) -> bool:
	var to := global_position + dir.normalized() * length
	var params := PhysicsRayQueryParameters3D.create(global_position, to, WORLD_MASK, [get_rid()])
	return not get_world_3d().direct_space_state.intersect_ray(params).is_empty()

func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)
