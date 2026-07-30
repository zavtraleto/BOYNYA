extends Node3D

## Dev sandbox root. Two jobs, both dev-only scaffolding (not shipping code):
##   1. Toggle between "bright/flat" lighting (see your layout while building) and the
##      real game atmosphere (dark + fog) with a keypress.
##   2. Auto-paint a floor patch when the GridMap opens empty, so F6 drops you onto
##      something walkable instead of the void.
## Nothing here perceives creatures or lights — it's a stage, not gameplay.

## The two lighting looks, both authored as Environment resources in dev_world.tscn
## and handed to the script here. Swapping which one the WorldEnvironment uses is the
## whole toggle — Godot renders whatever Environment the active WorldEnvironment holds.
@export var bright_env: Environment
@export var game_env: Environment

## When the GridMap starts empty, lay down a (2·radius+1) square of floor tiles on
## layer 0 so there's ground to stand on. Paint even one cell yourself in the editor
## and this stays out of your way (the map is no longer empty).
@export var generate_starter_floor := true
@export var starter_floor_radius := 6

@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var dev_fill: DirectionalLight3D = $DevFill
@onready var grid: GridMap = $GridMap

var _bright := true   ## start bright so you can see to build

func _ready() -> void:
	_apply_lighting()
	if generate_starter_floor and grid.get_used_cells().is_empty():
		_paint_starter_floor()

func _unhandled_input(event: InputEvent) -> void:
	# Raw keycode, not an input action, so this needs no project.godot entry (that
	# file is off-limits). echo guards against key-repeat firing the toggle rapidly.
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F:
		_bright = not _bright
		_apply_lighting()

func _apply_lighting() -> void:
	world_env.environment = bright_env if _bright else game_env
	dev_fill.visible = _bright   # the flat fill only belongs in bright mode

func _paint_starter_floor() -> void:
	# Look the tile up by name, never by a hardcoded index — the MeshLibrary is free to
	# number its items however it likes, and find_item_by_name survives re-baking.
	var floor_id := grid.mesh_library.find_item_by_name("FloorTile")
	if floor_id == -1:
		push_warning("dev_world: no 'FloorTile' in the mesh library — did blocks.meshlib bake?")
		return
	# set_cell_item(coords, id) is the code equivalent of clicking a cell in the editor:
	# Vector3i is the grid coordinate (whole cells), not world metres.
	for x in range(-starter_floor_radius, starter_floor_radius + 1):
		for z in range(-starter_floor_radius, starter_floor_radius + 1):
			grid.set_cell_item(Vector3i(x, 0, z), floor_id)
