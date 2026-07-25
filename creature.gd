extends CharacterBody3D

## A creature is a function of light: each frame it flows toward the NEAREST
## active light (any node in the "lights" group) and stops when close. No
## pathfinding, no player awareness — it never reads the player, only lights.

@export var move_speed := 2.0       ## fixed horizontal speed (m/s)
@export var stop_distance := 1.0    ## how close counts as "arrived"

func _physics_process(_delta: float) -> void:
	var target := _nearest_light()
	if target == null:
		velocity = Vector3.ZERO
		move_and_slide()
		return

	# Horizontal-only: ignore the light's height entirely, stay on the floor plane.
	var to_target := target.global_position - global_position
	to_target.y = 0.0
	if to_target.length() <= stop_distance:
		velocity = Vector3.ZERO
	else:
		velocity = to_target.normalized() * move_speed
		velocity.y = 0.0            # no gravity, never leave the floor plane
	move_and_slide()

func _nearest_light() -> Node3D:
	var best: Node3D = null
	var best_d := INF
	for l in get_tree().get_nodes_in_group("lights"):
		if l is Node3D:
			# Horizontal distance, to match the floor-plane flow.
			var dx: float = l.global_position.x - global_position.x
			var dz: float = l.global_position.z - global_position.z
			var d := dx * dx + dz * dz
			if d < best_d:
				best_d = d
				best = l
	return best
