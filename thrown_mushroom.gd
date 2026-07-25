extends RigidBody3D
class_name Svetovik

## Thrown light. Flies, sticks to the first surface it hits, then instances a
## lamp (glows + joins the "lights" group so creatures re-flow toward it), and
## dies after an unpredictable lifetime — light and mushroom vanish together.
## One-way commit: once thrown it can't be picked back up.

const LAMP_SCENE := preload("res://scenes/lamp.tscn")

@export var display_name := "Svetovik"
@export var life_min := 12.0     ## min glow time before it dies (never a constant)
@export var life_max := 18.0     ## max glow time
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
	# Glow: the lamp child joins the "lights" group via lamp.gd and sits at the mushroom.
	# Tint only this Svetovik's light (static lamps keep their own color).
	var lamp := LAMP_SCENE.instantiate()
	lamp.light_color = glow_color
	add_child(lamp)
	# Die after an unpredictable lifetime; freeing takes the light with it, which
	# auto-leaves the group and makes the creature re-flow away.
	await get_tree().create_timer(randf_range(life_min, life_max)).timeout
	queue_free()
