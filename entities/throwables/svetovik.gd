extends ThrownBody
class_name Svetovik

## Thrown light. Lights the instant it exists — in flight, down a wall, and after it lands.
## Carries a lamp configured as a BATTERY: full charge, no regen, in the "lights" group so
## creatures re-flow toward it. It stays lit until something drinks it empty (enemies later; the
## debug K key for now); drained to nothing it goes dark and frees. One-way commit: once thrown it
## can't be picked back up.
##
## Full charge on spawn is the other half of разгорание (see held_svetovik.gd). While gripped, a
## Svetovik is held back and only smoulders; released, it is free, so it is loud immediately —
## which also means a throw made in a panic is worth exactly as much as a patient one. The brief
## moving light in flight is a consequence of that rule, not a decoration.
##
## HOW IT LANDS lives in the base script, `entities/throwables/thrown_body.gd`: it grabs a wall and
## creeps down it, hangs from a ceiling for a spell, and settles on a floor. Nothing here overrides
## any of that — this file is the lamp and nothing else.
##
## One consequence of the lamp being a CHILD of the body, worth naming so it doesn't get "fixed"
## later: the light rides the mushroom all the way down. A sliding Svetovik is a MOVING lure, and
## since a creature re-scans for lights every 0.2–0.5s, a hungry one tracks the descent rather than
## walking to the impact point and stopping. That falls out of the node tree for free; it isn't a
## feature anyone wrote, and it is the thing that makes a wall throw read as alive.

const LAMP_SCENE := preload("res://world/lamp.tscn")

@export var glow_color := Color(0.45, 0.95, 0.4)   ## eerie swamp-green the light casts (matches the mesh emission)

func _ready() -> void:
	_spawn_lamp()

func get_display_mesh() -> Mesh:
	var mi := get_node_or_null("MeshInstance3D") as MeshInstance3D
	return mi.mesh if mi else null

func throw(impulse: Vector3, spawn_transform: Transform3D) -> void:
	global_transform = spawn_transform
	# Arm the base's landing physics BEFORE the impulse: it is what takes the body off every
	# collision layer, so a throw released against the player's own capsule cannot touch it.
	_begin_flight()
	apply_central_impulse(impulse)

## Battery: a lamp with no regeneration. It sits at full charge and only dims when a drinker
## pulls on it. Its visible source is this mushroom's own mesh, which the lamp dims in lockstep.
## Tint only this Svetovik's light (static lamps keep their colour).
##
## Built in _ready rather than on landing, so the mushroom is already alight while it flies. The
## instance the player makes purely to borrow the display mesh never enters the tree, so its
## _ready never runs and it never builds a lamp — nothing to clean up there.
func _spawn_lamp() -> void:
	var lamp := LAMP_SCENE.instantiate()
	lamp.light_color = glow_color
	lamp.regen_rate = 0.0
	# No ember. A drained wall lamp leaves a cold marker because the BUILDING still has a
	# metabolism feeding it; a Svetovik was torn off that building and has no supply, so when it
	# is drunk empty there is nothing left to glow. That is also why it has to stay this way in
	# gameplay terms: if spent mushrooms left permanent nightlights, the player could manufacture
	# free orientation by throwing them — and would. Belt and braces with the queue_free below.
	lamp.ember_fraction = 0.0
	lamp.glow_mesh = $MeshInstance3D
	add_child(lamp)
	# Drained empty, the lamp emits light_died; freeing takes the light with it, which
	# auto-leaves the group and makes any creature re-flow away.
	lamp.light_died.connect(queue_free)
