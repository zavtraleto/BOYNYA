extends CharacterBody3D

## A creature is a function of light. Exactly three states, and it never perceives the
## player — it only queries the "lights" group and the world geometry.
##
##   SEEKING   — a live light's glow reaches within `sense_radius + the lamp's own reach` by
##               line of sight → walk toward it. Straight while the body is clear; when a wall
##               crosses the path, hug it toward the target until the way opens, then resume.
##   DRINKING  — parked at a light (within `stop_distance`) → drink `drink_rate`/sec until the
##               light dies. Draws stack across creatures. Silent.
##   WANDERING — nothing visible → fan rays to the NEAREST wall, walk to it, then hug it with
##               one shoulder (right-hand rule) until a light comes into view.
##
## VISIBILITY is two overlapping circles, not a line to a bulb. The creature reaches out
## `sense_radius`; each lamp glows out to its energy-scaled `current_reach()`. When those
## circles overlap AND a ray reaches into the lit region (not necessarily the lamp body), it
## has seen light. So a brightening well pulls near creatures first, distant ones later, and
## glow spilling past a column still counts.
##
## Perception is throttled to a jittered interval so a crowd of creatures stays cheap. Every
## ray hits the WORLD layer only — never creatures or the player — which is how sight stays
## honest without the creature ever referencing the player.

## Turned toward a light source. A DISCRETE MOMENT, not a change in hunger — which is exactly why
## it is a signal and not a value someone polls. Fires when this creature acquires a target it did
## not have last frame: from nothing, or from a different light. Holding the same target is not a
## turn and stays silent.
##
## Note what this does NOT report: seeing the player, being alerted, losing interest. There is no
## such state to report. This announces a change of light target and nothing else.
signal light_sighted

enum State { SEEKING, DRINKING, WANDERING }

const WORLD_MASK := 1   ## rays test only level geometry (layer 1); creatures/player live elsewhere

@export var move_speed := 5.0        ## horizontal speed (m/s)
@export var move_speed_in_darkness := 2.0 ## horizontal speed in the dark
@export var stop_distance := 1.0     ## how close counts as arrived / within drinking range
@export var sense_radius := 8.0      ## S: how far the creature reaches for glow — added to a lamp's own reach
@export var drink_rate := 0.5        ## d: energy/sec pulled from a light (keep d > lamp regen r)
@export var peek_offset := 1.5       ## lateral offset of the two extra sight rays, so glow past a column still counts
@export var rescan_min := 0.2        ## min gap between perception scans (never a constant)
@export var rescan_max := 0.5        ## max gap
@export var follow_right := true     ## wall-follow shoulder side — the designer's routing knob
@export var turn_speed := 3.0        ## wall-follow steering rate
@export var probe_ahead := 1.5       ## forward feeler length (wall-follow + seek block test)
@export var probe_side := 1.2        ## wall-follow feeler length, shoulder
@export var avoid_angle := deg_to_rad(35.0) ## seek corner-clearance feeler spread from the desired direction
@export var avoid_probe := 2.0       ## seek corner-clearance feeler length
@export var wander_rays := 16        ## rays cast to find the nearest wall on entering WANDERING
@export var wander_scan := 20.0      ## how far those rays reach

var _state := State.WANDERING
var _prev_state := State.WANDERING
var _target: Node3D = null
var _prev_target: Node3D = null      ## last frame's target, so a CHANGE can be detected and announced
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

	# Announce a turn toward light, before the state machine runs. `is_instance_valid` is checked
	# FIRST and the `or` short-circuits, which matters: a Svetovik frees its lamp when drained, so
	# `_prev_target` can be a reference to an object that no longer exists, and comparing against a
	# freed object is an error in a debug build. Asking "is it still alive?" first sidesteps it.
	if not is_instance_valid(_prev_target) or _target != _prev_target:
		if _target != null:
			light_sighted.emit()
	_prev_target = _target

	if _target == null:
		_state = State.WANDERING
	elif _arrived(_flat(_target.global_position - global_position)):
		_state = State.DRINKING
	else:
		_state = State.SEEKING

	# On the transition INTO wandering, aim at the nearest wall and drop any prior hug.
	if _state == State.WANDERING and _prev_state != State.WANDERING:
		_engaged = false
		_heading = _nearest_wall_dir()

	match _state:
		State.DRINKING:
			_engaged = false
			velocity = Vector3.ZERO
			move_and_slide()
			_target.call("drink", drink_rate)   # duck-typed: every "lights" member is a lamp
		State.SEEKING:
			_seek(delta)
		State.WANDERING:
			_wall_follow(delta)

	_prev_state = _state

## Nearest live light whose glow reaches this creature (sense circle overlaps the lamp's lit
## circle) with a clear line into the lit region, else null.
func _perceive() -> Node3D:
	var seen: Array = []
	for l in get_tree().get_nodes_in_group("lights"):
		if l is Node3D:
			var reach: float = l.call("current_reach") if l.has_method("current_reach") else 0.0
			var d: float = _flat(l.global_position - global_position).length()
			if d <= sense_radius + reach:
				seen.append([d, l, reach])
	seen.sort_custom(func(a, b): return a[0] < b[0])
	for entry in seen:
		if _light_visible(entry[1].global_position, entry[2]):
			return entry[1]
	return null

## Parked at a light and feeding. Asked by the audio component, which turns it into a continuous
## hungry↔fed value of its own; the creature keeps no hunger number, so nothing here can drift into
## being a fourth state. Read-only: hunger is not a thing this node has, it is a thing the sound has.
func is_drinking() -> bool:
	return _state == State.DRINKING

func _is_live(l: Node) -> bool:
	return is_instance_valid(l) and l.is_in_group("lights")

## Close enough to drink. Normally within `stop_distance`; but a light stuck on a wall or in a
## corner can't be reached that closely — the body meets the wall first. So once we're near AND
## the way toward it is physically blocked (can't advance), park here instead of grinding.
func _arrived(to_target: Vector3) -> bool:
	var dist := to_target.length()
	if dist <= stop_distance:
		return true
	return dist <= stop_distance + probe_ahead and _probe(to_target.normalized(), probe_ahead)

## True if an unobstructed ray reaches into the lamp's lit region. The ray only has to be clear
## until it ENTERS the sphere — the last `reach` metres are already inside the glow. We test the
## direct line plus two lateral offsets, so a blocked centre with an open edge (glow spilling
## past a column) still registers.
func _light_visible(lamp_pos: Vector3, reach: float) -> bool:
	var to_lamp := _flat(lamp_pos - global_position)
	var right := to_lamp.cross(Vector3.UP).normalized() * peek_offset
	for target in [lamp_pos, lamp_pos + right, lamp_pos - right]:
		if _ray_reaches_glow(target, reach):
			return true
	return false

## Clear line from here to `target` for at least `distance - reach` metres — i.e. up to where
## the ray crosses into the lit sphere. A closer wall hit blocks it; anything past that point is
## already lit. Lamps have no collider, so an unobstructed ray simply misses.
func _ray_reaches_glow(target: Vector3, reach: float) -> bool:
	var params := PhysicsRayQueryParameters3D.create(global_position, target, WORLD_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return true
	var entry_dist := global_position.distance_to(target) - reach
	return global_position.distance_to(hit.position) >= entry_dist - 0.5

## Walk toward a visible target, routing the body (not a point) past corners. Straight while the
## way is clear; nudge away from a corner the thin sight ray cleared; hug the wall toward the
## target when a wall crosses the path outright. Stays SEEKING throughout — it still has a target.
func _seek(delta: float) -> void:
	_engaged = false
	var desired := _flat(_target.global_position - global_position).normalized()

	if _probe(desired, probe_ahead):
		# A wall crosses the path — take the smallest deviation from the target bearing that is
		# clear, so the body slides along the wall while still angling toward the target. Prefer
		# the designer's shoulder side on ties. Falls through to `desired` if fully boxed in.
		var hand := -1.0 if follow_right else 1.0
		for step in range(1, 5):
			var a := avoid_angle * float(step)
			var near := desired.rotated(Vector3.UP, a * hand)
			var far := desired.rotated(Vector3.UP, -a * hand)
			if not _probe(near, probe_ahead):
				desired = near
				break
			if not _probe(far, probe_ahead):
				desired = far
				break
	else:
		# Clear ahead — steer away from a corner the fat body would clip, else go straight.
		var left_blocked := _probe(desired.rotated(Vector3.UP, avoid_angle), avoid_probe)
		var right_blocked := _probe(desired.rotated(Vector3.UP, -avoid_angle), avoid_probe)
		if left_blocked and not right_blocked:
			desired = desired.rotated(Vector3.UP, -avoid_angle * 0.5)
		elif right_blocked and not left_blocked:
			desired = desired.rotated(Vector3.UP, avoid_angle * 0.5)

	_heading = desired
	velocity = _heading * move_speed
	move_and_slide()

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
	velocity = _heading * move_speed_in_darkness   # groping in the dark — slower than a lit approach
	move_and_slide()

## Direction to the nearest wall: fan rays around the horizontal circle, return the bearing of
## the closest hit. Falls back to the current heading in an open room (nothing within scan).
func _nearest_wall_dir() -> Vector3:
	var best_dir := _heading
	var best_dist := INF
	for i in wander_rays:
		var ang := TAU * float(i) / float(wander_rays)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var params := PhysicsRayQueryParameters3D.create(
			global_position, global_position + dir * wander_scan, WORLD_MASK, [get_rid()])
		var hit := get_world_3d().direct_space_state.intersect_ray(params)
		if not hit.is_empty():
			var d: float = global_position.distance_to(hit.position)
			if d < best_dist:
				best_dist = d
				best_dir = dir
	return best_dir

func _probe(dir: Vector3, length: float) -> bool:
	var to := global_position + dir.normalized() * length
	var params := PhysicsRayQueryParameters3D.create(global_position, to, WORLD_MASK, [get_rid()])
	return not get_world_3d().direct_space_state.intersect_ray(params).is_empty()

func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)
