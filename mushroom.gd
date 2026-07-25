extends StaticBody3D

## Greybox grabbable. Anything exposing grab(player) is treated as grabbable
## by the player's raycast — no shared base class required. The object owns and
## simulates its own pull_progress: drag feeds it, it drains every frame, and it
## dislodges when progress crosses `resistance`.

signal picked_up(mushroom)

@export var display_name := "Mushroom"
@export var resistance := 0.2          ## progress threshold to dislodge
@export var drain_held := 5.0           ## progress lost per second while held
@export var drain_released := 20.0      ## progress lost per second once released
@export var pull_sensitivity := 0.05    ## scales raw pixel drag deltas down
@export var offset_decay := 8.0         ## visual offset leaked toward zero per second
@export var max_offset := 0.3           ## clamp on the offset accumulator (world units)

var pull_progress := 0.0
var pull_offset := Vector3.ZERO
var is_held := false

var _anchor := Vector3.ZERO
var _camera = null

func _ready() -> void:
	_anchor = global_position

func get_display_mesh() -> Mesh:
	var mi := get_node_or_null("MeshInstance3D") as MeshInstance3D
	return mi.mesh if mi else null

func grab(camera) -> bool:
	_camera = camera
	is_held = true
	return true

func add_pull(motion: Vector2) -> void:
	# Magnitude drives pull progress exactly as before.
	pull_progress += motion.length() * pull_sensitivity
	# Direction drives a visual offset, mapped through the camera's axes.
	if is_instance_valid(_camera):
		var b: Basis = _camera.global_transform.basis
		pull_offset += (b.x * motion.x - b.y * motion.y) * pull_sensitivity
		pull_offset = pull_offset.limit_length(max_offset)

func release() -> void:
	is_held = false

func _process(delta: float) -> void:
	if is_queued_for_deletion():
		return

	var drain := drain_held if is_held else drain_released
	pull_progress = max(0.0, pull_progress - drain * delta)

	# Offset leaks toward zero on its own; visible amount scales with how far
	# progress has climbed toward resistance (barely responds at first).
	pull_offset = pull_offset.move_toward(Vector3.ZERO, offset_decay * delta)
	var ratio := clampf(pull_progress / resistance, 0.0, 1.0)
	global_position = _anchor + pull_offset * ratio

	if pull_progress >= resistance:
		_dislodge()

func _dislodge() -> void:
	picked_up.emit(self)
	print("Picked up: ", display_name)
	queue_free()
