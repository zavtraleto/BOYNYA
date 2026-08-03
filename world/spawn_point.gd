extends Marker3D

## Where the player enters this floor, facing which way, and with what in the pocket.
##
## Attaches to: a `Marker3D` named `SpawnPoint` in every floor scene (`levels/*.tscn`).
## Joins group: "spawn_point" — how `scenes/main.gd` finds it in a floor it just instanced.
## Talks to: nothing. It has no logic and no `_process`; it is a data marker the shell reads.
##
## Why a Marker3D and not a plain Node3D: `Marker3D` is exactly a Node3D that draws a visible
## cross gizmo in the editor and nothing in the running game. It exists so a position can be
## authored by eye. That is its whole purpose, and it is what this node is for.
##
## ITS ROTATION IS NOW BINDING, and it was not always. While the exit was a люк you could arrive
## here mid-fall, and the player would refuse the yaw — re-aiming the view during a drop would have
## announced the cut that the whole fall was built to hide, so this marker's facing applied only to
## arrivals that were NOT falls (a first entry, a restart after death). Nobody arrives mid-fall any
## more: the void catches you at the bottom of the drop and the floor swaps while you are standing
## still, so there is no view to protect and no case left in which this is ignored. Point the gizmo
## where you want the player looking; they will be.
##
## What it deliberately does not know about: the player. It does not move anyone, does not look
## anyone up, and holds no reference to the player scene. The shell reads these values and
## applies them. A floor scene therefore stays pure floor content and can be opened, edited and
## reasoned about without the player existing at all.
##
## The pocket counts live here rather than on the player because the stock is a PER-FLOOR
## difficulty knob (`CLAUDE.md`, `DESIGN.md` §Открытые вопросы: "Лимит Световиков — обязателен,
## не опционален"), and the player now survives the floor swap — so something on the floor has
## to declare what crossing it starts you with. This node is that something: one place answering
## "how you arrive here".

## Per-floor stock granted on entry. The player's own `@export`s of the same name are just the
## Inspector defaults on `player.tscn`; these overwrite them every time a floor loads, including
## a restart after death. That is why the death path needs no separate "refund" bookkeeping —
## re-entering a floor and entering it the first time are the same code path.
@export var svetovik_pocket := 3
@export var svetoed_pocket := 3

func _ready() -> void:
	# Groups are Godot's answer to "find the nodes that play this role" without a hardcoded path.
	# A node registers itself by name with the SceneTree on entering the tree and deregisters on
	# leaving it; anyone can then ask `get_tree().get_first_node_in_group("spawn_point")`.
	# The same mechanism already carries "lights"/"lamps" (`world/lamp.gd`) and is used here for
	# the same reason: the shell instantiates a floor scene it knows nothing about and must locate
	# this node inside it. A path like `$Floors/Level1/SpawnPoint` would hardcode the floor's name
	# into the shell and break the moment a floor is renamed.
	add_to_group("spawn_point")
