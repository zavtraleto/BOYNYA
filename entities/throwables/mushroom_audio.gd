extends Node3D

## THE SOUND OF A MUSHROOM HITTING SOMETHING. Attaches to the `Audio` node — a plain `Node3D`
## child of a thrown body — in `entities/throwables/svetovik.tscn` and `svetoed.tscn`.
##
## The whole file is one discrete event. There is no continuous parameter here at all, and that is
## the point of putting it beside `world/lamp_audio.gd`: the two components look different because
## the things they voice ARE different. A lamp has a state you can hear the shape of; an impact is
## a moment. Trying to give this one a per-frame update would produce a mushroom that hums.
##
## Signals in:  `struck_surface` from the parent `ThrownBody`.
## Signals out: none.
##
## What it deliberately does not know about: the player, creatures, light, and which surface it
## hit. `struck_surface` carries the surface kind and this ignores it — one splat for wall, floor
## and ceiling. When three different impact sounds are worth having, the argument is already there
## to switch on; inventing that split now would be an abstraction ahead of its need.

@export var pitch_min := 0.9   ## per-throw jitter. A RANGE, not a constant: an identical splat on
@export var pitch_max := 1.1   ## every throw turns a physical event into a UI click.

@onready var impact: AudioStreamPlayer3D = $Impact

func _ready() -> void:
	var body := get_parent()
	# Duck-typed rather than typed against `ThrownBody`: this asks only "does the thing above me
	# announce impacts?". Both svetovik.gd and svetoed.gd inherit the signal, and a future
	# throwable that emits the same signal works here with no change.
	if body != null and body.has_signal("struck_surface"):
		body.struck_surface.connect(_on_struck)
	else:
		push_warning("mushroom_audio: parent emits no struck_surface — this node will stay silent")

## `_surface` is the `ThrownBody.Surface` enum value. Deliberately unused (the leading underscore
## is GDScript's convention for "I know, and I mean it"), kept in the signature because dropping
## the parameter would mean re-plumbing the signal the day a wall splat should differ from a floor one.
func _on_struck(_surface: int) -> void:
	impact.pitch_scale = randf_range(pitch_min, pitch_max)
	impact.play()
