extends Node3D

## THE EXIT. A doorway with nothing behind it: an opening in the wall, a giant dark room with no
## floor, and — far below, where you cannot see it — the thing that catches you and ends the floor.
##
## Attaches to: the root of `world/exit.tscn`, dropped **as a child of a floor's root node** in
## `levels/*.tscn`. Not under the floor slab, not under a wall — it is a place, not a modifier of
## someone else's geometry, and it has no parenting requirement of any kind.
## Joins group: "exits" — how `scenes/main.gd` finds every exit in a floor it just instanced.
## Signals out: `floor_finished(next_floor)`.
## Signals in:  `body_entered` from its own `VoidFloor` area.
##
## What it deliberately does not know about: how a floor is loaded. It announces that its floor was
## finished and names its successor; the tree surgery belongs to `scenes/main.gd`, the only node
## that knows what is currently loaded.
##
## It also does not know about the player. Nothing here calls a method on the body it caught, holds
## a reference to it, or names its class — unlike the люк this replaces, which had to tell the
## player it had started falling so the wind could start. One less thread between two nodes.
##
## THIS PLACE IS SILENT, and that is a gap rather than a decision. The doorway is meant to be
## findable in the dark by the wind coming out of it, and the recordings for it exist
## (`assets/sound/exit_wind.wav`, `fall_down_wind.wav`) — but no audio node was ever added to this
## scene, so there is nothing to hear. `docs/TASKS.md` "Звук для выхода с уровня" is that hole.
##
## ─────────────────────────────────────────────────────────────────────────────────────────────
## WHERE THE DOORWAY IS: NOWHERE IN THIS SCENE.
##
## There is no door-frame node, no trigger in the opening, no script on the threshold. A doorway is
## authored as a GAP BETWEEN WALL SEGMENTS — `levels/level_1.tscn` already builds its walls as
## separate `CSGBox3D` boxes with space between them, so an opening costs nothing but leaving one.
##
## This is the whole reason the exit got simpler. The old люк was a `CSGCylinder3D` with
## `operation = SUBTRACTION` parented to the floor slab, and it carried two authoring traps that
## produced a hatch which looked perfectly correct in the Inspector and cut no hole at all (wrong
## parent; hidden node — a hidden CSG shape is skipped when the brush is built, so hiding a
## subtraction SEALS the hole rather than removing it). Both traps, and the `_ready` checks that
## existed to catch them, are gone with the boolean.
##
## WHAT COMMITS YOU IS GRAVITY, NOT A TRIGGER. Walk through the gap, there is no floor, you fall.
## Nothing fires at the threshold — which means nothing can fire at the threshold BY MISTAKE, and
## the moment of no return is exactly the moment your feet leave the slab, with no authored volume
## that could disagree with the geometry about where that is.
##
## HOW LONG THE FALL LASTS IS THE GEOMETRY'S ANSWER, NOT A NUMBER. The люк had `fall_min`/`fall_max`
## and a Timer; the depth you saw and the depth you fell were two values that could drift apart.
## Here, `VoidFloor` sits where you put it and the fall takes as long as falling that far takes.
## `CLAUDE.md` bans time CONSTANTS, and rightly — but this is not a constant that wants a range, it
## is not a duration at all. It is a distance, and the clock is `get_gravity()`.
##
## At the shipped depth (`VoidFloor` 25 m below the root) that is `sqrt(2h/g)` ≈ **2.2 s**, which is
## the middle of the range the люк used to roll. Move `VoidFloor` and the drop changes; nothing else
## needs touching.
## ─────────────────────────────────────────────────────────────────────────────────────────────
##
## ─────────────────────────────────────────────────────────────────────────────────────────────
## HOW TO PLACE IT. Three things, and the second is the one that is easy to get wrong.
##
## 1. ORIGIN AT THE THRESHOLD. Put this node's origin on the floor, in the middle of the opening, at
##    the outer edge of the floor slab — the last place you can stand. The whole scene is authored
##    around that point.
##
## 2. **LOCAL −Z FACES OUT OF THE DOORWAY.** Every child hangs off the far side, so the exit must be
##    rotated to look the way you walk. −Z is Godot's forward, the same convention a `Camera3D`
##    uses. Get this backwards and the void is authored INSIDE the room — which does not fail
##    loudly: you get a black box over the level and a catcher under the floor.
##
## 3. THE ROOM MUST STILL BE SEALED APART FROM THE OPENING. `VoidShell` is a box with front-face
##    culling — it is invisible from outside and solid-looking from inside — and it is deliberately
##    big enough that the doorway sits well within it, because the player's fall line runs straight
##    down from the threshold and must stay inside the shell the whole way. Being that big means it
##    also encloses part of the room, and the ONLY reason you do not see it in there is that the
##    room's own floor, walls and ceiling are between you and it. It is sized to clear a ~6 m room
##    (top at +12 local), so a taller room needs a taller shell or its ceiling will be behind a
##    black plane.
##
## `VoidShell` has no collision, by the way, and neither does anything else here. Nothing in this
## scene is solid. The void is empty in the strongest sense the engine has.
## ─────────────────────────────────────────────────────────────────────────────────────────────

## Emitted once the void has caught the player. Carries the destination rather than acting on it —
## so the run's shape is authored per floor in the Inspector, while the loading stays in one place.
## Past tense: it reports something that happened, it does not command.
signal floor_finished(next_floor: PackedScene)

## The floor this exit leads to. Left null on the last floor of the run — `main.gd` then rebuilds
## the current floor, so an exit nobody has wired yet fails visibly instead of doing nothing.
##
## A `PackedScene` export rather than a path string: the editor gives you a scene picker, a typo
## becomes impossible, and a renamed or moved `.tscn` keeps working because Godot tracks it by UID.
@export var next_floor: PackedScene

@onready var _void_floor: Area3D = $VoidFloor

## Latches on the first catch. An `Area3D` reports every body that starts overlapping, and the load
## the listener performs is deferred to the end of the frame — so between the catch and the actual
## swap there is a window in which a second overlap can arrive. Without this, that would queue two
## loads and the second would throw away the floor the first had just built.
var _used := false

func _ready() -> void:
	add_to_group("exits")
	_void_floor.body_entered.connect(_on_body_entered)

## The void caught something. Since the mask admits only the player, that something is the player.
##
## `body_entered` is Godot's Area3D signal: it fires once for each PhysicsBody3D that STARTS
## overlapping. `VoidFloor`'s `collision_mask` is the player layer (4) and nothing else, which is
## why this callback needs no test to identify the body — the physics server has already done it.
##
## THAT MASK IS LOAD-BEARING, not tidiness. A Svetovik thrown out of the doorway falls too, and it
## falls faster than you do because you throw it downward. If it could reach this area it would
## latch `_used` before you ever got here and the exit would be dead for the rest of the run — a
## bug that only shows up when someone throws a mushroom into the dark, which is exactly the thing
## a player does at a doorway they do not trust. With the mask correct, a thrown mushroom simply
## falls forever and is freed with the floor at the swap. The old shaft charged the same price
## ("a Svetovik dropped down it is gone") and it is deliberately unchanged.
##
## `collision_layer` vs `collision_mask` is explained from the ground up in
## `entities/throwables/thrown_body.gd` (~line 94) and not repeated here.
func _on_body_entered(_body: Node) -> void:
	if _used:
		return
	_used = true

	# Emitted directly, not deferred. The listener (`main.gd`) does its own deferring, because it is
	# the one doing the unsafe thing — rebuilding the tree while the physics server is still
	# iterating bodies. Deferring here as well would only make the delay harder to follow.
	floor_finished.emit(next_floor)
