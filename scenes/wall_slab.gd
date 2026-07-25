@tool
extends StaticBody3D

@onready var mesh: MeshInstance3D = $Mesh
@onready var shape: CollisionShape3D = $Shape

@export var size: Vector3 = Vector3(10.0, 2.0, 10.0):
	set(value):
		size = value
		_apply_size()

func _ready() -> void:
	_apply_size()

func _apply_size() -> void:
	if not is_node_ready():
		return
	(mesh.mesh as BoxMesh).size = size
	(shape.shape as BoxShape3D).size = size
