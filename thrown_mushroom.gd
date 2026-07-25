extends RigidBody3D
class_name Svetovik

## Thrown light. Flies, sticks to the first surface it hits, then instances a lamp
## configured as a BATTERY — full charge, no regen — that glows and joins the "lights"
## group so creatures re-flow toward it. It stays lit until something drinks it empty
## (enemies later; the debug K key for now); drained to nothing it goes dark and frees.
## One-way commit: once thrown it can't be picked back up.

const LAMP_SCENE := preload("res://scenes/lamp.tscn")

@export var display_name := "Svetovik"
@export var glow_color := Color(0.45, 0.95, 0.4)   ## eerie swamp-green the stuck light casts (matches the mesh emission)

var _stuck := false
var _armed := false              ## brief guard so it can't stick to the thrower on launch

func _ready() -> void:
	contact_monitor = true
	max_contacts_reported = 1
	body_entered.connect(_on_body_entered)
	# Technical launch guard (not a gameplay timer): ignore contacts for a beat
	# so a soft toss can't glue to the player capsule at the hand.
	get_tree().create_timer(0.1).timeout.connect(func(): _armed = true)

func get_display_mesh() -> Mesh:
	var mi := get_node_or_null("MeshInstance3D") as MeshInstance3D
	return mi.mesh if mi else null

func throw(impulse: Vector3, spawn_transform: Transform3D) -> void:
	global_transform = spawn_transform
	apply_central_impulse(impulse)

func _on_body_entered(_body: Node) -> void:
	if _stuck or not _armed:
		return
	_stick()

func _stick() -> void:
	_stuck = true
	# Freeze in place — it stays where it landed (no normal-alignment; reads as stuck).
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	# Battery: a lamp with no regeneration. It sits at full charge and only dims when a
	# drinker pulls on it. Its visible source is this mushroom's own mesh, which the lamp
	# dims in lockstep. Tint only this Svetovik's light (static lamps keep their color).
	var lamp := LAMP_SCENE.instantiate()
	lamp.light_color = glow_color
	lamp.regen_rate = 0.0
	lamp.glow_mesh = $MeshInstance3D
	add_child(lamp)
	# Drained empty, the lamp emits light_died; freeing takes the light with it, which
	# auto-leaves the group and makes any creature re-flow away.
	lamp.light_died.connect(queue_free)
