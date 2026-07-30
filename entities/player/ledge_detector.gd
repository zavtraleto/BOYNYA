extends Node3D

## Stateless ledge probe. Answers "is there a grabbable ledge ahead, and where
## would the player stand once up?" — nothing else. The owner keeps the state.

## Heights are measured from the player's feet, not from this node.
## The reachable band (min/max) is passed in per query so the same probe serves
## the full waist-to-overhead mantle reach.
@export var hang_depth := 1.1            ## how far below the lip the feet hang
@export var forward_reach := 0.7         ## how far ahead to look for a surface (capsule radius + margin)
@export var edge_probe_drop := 0.15      ## how far under the lip to confirm the grabbable face
@export var stand_clearance := 0.05      ## lift off the surface so the fit test isn't a touch

@onready var body: CharacterBody3D = get_parent()
@onready var _capsule: CapsuleShape3D = _find_capsule()


func _find_capsule() -> CapsuleShape3D:
	for child in body.get_children():
		if child is CollisionShape3D and child.shape is CapsuleShape3D:
			return child.shape
	return null


## Returns {} when there is no grabbable ledge in the reachable band [min_h, max_h]
## (both measured from the feet), otherwise:
##   hang_position  - where the body sits while hanging
##   stand_position - where the body ends up after mantling
##   normal         - the wall's outward normal
func find_ledge(min_h: float, max_h: float) -> Dictionary:
	if _capsule == null:
		return {}

	var half_height := _capsule.height * 0.5
	var radius := _capsule.radius
	var feet_y := body.global_position.y - half_height
	var space := body.get_world_3d().direct_space_state
	var forward := -body.global_basis.z

	# 1. Look DOWN just ahead of the player for a top surface (the lip). Probing
	#    downward — rather than hunting for a wall face first — catches thin,
	#    floating ledges (a roof, a shelf) as readily as the top of a solid wall.
	var ahead := body.global_position + forward * forward_reach
	var down_from := Vector3(ahead.x, feet_y + max_h + 0.1, ahead.z)
	var down_to := Vector3(ahead.x, feet_y + min_h, ahead.z)
	var lip := _raycast(space, down_from, down_to)
	if lip.is_empty():
		return {}

	# 2. The lip has to sit in the reachable band.
	var lip_height: float = lip.position.y - feet_y
	if lip_height < min_h or lip_height > max_h:
		return {}

	# 3. Confirm a grabbable face just under the lip and read its outward normal.
	#    Real slabs have thickness so this bites; if it whiffs (a razor-thin edge),
	#    fall back to the player's facing so a clean edge still climbs.
	var face_from := Vector3(body.global_position.x, lip.position.y - edge_probe_drop, body.global_position.z)
	var face := _raycast(space, face_from, face_from + forward * (forward_reach + 0.1))
	var normal: Vector3 = face.normal if not face.is_empty() else -forward

	# 4. Make sure the capsule actually fits up there before promising a climb.
	var stand := Vector3(
		lip.position.x - normal.x * radius,
		lip.position.y + half_height + stand_clearance,
		lip.position.z - normal.z * radius
	)
	if _is_blocked(stand):
		return {}

	# Hang so the feet sit hang_depth below the lip — but never below the current
	# feet (a low vault should never drop the player).
	var hang_y: float = minf(lip.position.y - hang_depth, body.global_position.y - half_height) + half_height
	var hang := Vector3(body.global_position.x, hang_y, body.global_position.z)
	return {"hang_position": hang, "stand_position": stand, "normal": normal}


func _raycast(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [body.get_rid()]
	query.collision_mask = body.collision_mask
	return space.intersect_ray(query)


func _is_blocked(at: Vector3) -> bool:
	var space := body.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _capsule
	query.transform = Transform3D(Basis.IDENTITY, at)
	query.exclude = [body.get_rid()]
	query.collision_mask = body.collision_mask
	return not space.intersect_shape(query, 1).is_empty()
