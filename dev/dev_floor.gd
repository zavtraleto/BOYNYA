extends Node3D

## THE SANDBOX. One room with every fixture type in it, a few creatures, and an instant restart —
## the place where lamp shapes, creature timings and the throw verbs get tuned.
##
## Attaches to: the root `Node3D` of `dev/dev_floor.tscn`. Run it with **F6** (Godot's "run the
## scene I am currently editing"), not F5 — F5 always runs the project's entry scene, which is
## `scenes/main.tscn`.
##
## Signals in:  `Player.died` (connected once in `_ready`).
## Signals out: none. Nothing is above us.
## Groups queried: none.
##
## ─────────────────────────────────────────────────────────────────────────────────────────────
## THIS IS SCAFFOLDING, NOT A FLOOR. The distinction is load-bearing and it is what killed the two
## dev scenes this replaces.
##
## A *floor* in the shipped game (`levels/*.tscn`) is a room and nothing else. It carries no player:
## `scenes/main.gd` owns one Player for the whole run and swaps floors underneath it. A floor
## declares where the player arrives with a `SpawnPoint` and where they leave with an `Exit`, and
## the shell reads both.
##
## This scene is the opposite arrangement on purpose: it OWNS its Player, its `WorldEnvironment` and
## its `RetroPost`, and it has no `SpawnPoint` and no `Exit`. It is a complete little game, run
## directly, so a restart is `reload_current_scene()` and costs nothing.
##
## The old `dev/dev_world.tscn` and `dev/dev_floor.tscn` were shaped like this too — but they were
## written BEFORE the shell existed, and they never caught up. They had a Player and no way to
## initialise it, so the first throw crashed (see `_ready` below). That is the failure this file
## exists to not repeat: it does not re-implement what the shell does to a player, it CALLS the same
## method the shell calls.
## ─────────────────────────────────────────────────────────────────────────────────────────────

## Pocket stock the sandbox hands the player. Deliberately generous — the per-floor limit is a
## difficulty knob for a floor being PLAYED (`CLAUDE.md`), and this room is not being played. Note
## that the ban this does not touch is the real one: nothing here grants an *unlimited* supply, the
## number is just large. Debug key M is still the infinite toggle, and it is still opt-in.
@export var svetovik_pocket := 99
@export var svetoed_pocket := 99

@onready var player := $Player
@onready var retro_post := $RetroPost

func _ready() -> void:
	# Observer pattern, same wiring as `scenes/main.gd`: the player announces that it died and does
	# nothing about it. Who restarts what is the listener's business — here, us.
	player.died.connect(_restart)

	# The player's eyes drive the screen pass's darkness. Copied from `scenes/main.gd` for the same
	# reason `enter_floor()` below is called rather than reimplemented: this scene owns a Player and
	# a RetroPost, so it inherits every wiring job the shell does, and a job the shell does that
	# this scene forgets is exactly how the two previous dev scenes rotted. Anything the shell
	# connects between Player and RetroPost has to be connected here too, or the sandbox tunes a
	# picture the game does not have.
	player.vision.adaptation_changed.connect(retro_post.set_eye_adaptation)

	# ─────────────────────────────────────────────────────────────────────────────────────────
	# THE ONE LINE THIS WHOLE SCRIPT IS FOR.
	#
	# `enter_floor()` is the shell's contract — it is how `main.gd` says "you are on this floor now"
	# — and calling it here is not a formality. It sets the player's `_floor_root`, and
	# `player.gd:_throw()` parents every thrown mushroom into that node. Leave it null and the first
	# left-click crashes on `_floor_root.add_child(prop)`.
	#
	# Both old dev scenes were in exactly that state: a Player in the scene, nobody to hand it a
	# floor. Reusing the production entry point instead of writing our own reset is also what keeps
	# the sandbox honest — the player here is initialised through the same code path as the player
	# in the real game, so a thing that works in here works out there.
	#
	# We pass the player its own current yaw rather than a facing of our own: in a floor scene that
	# argument comes from the `SpawnPoint` gizmo, and here the equivalent authoring gesture is
	# rotating the Player node in the editor. Nothing should override what you pointed it at.
	# ─────────────────────────────────────────────────────────────────────────────────────────
	player.enter_floor(self, player.rotation.y, svetovik_pocket, svetoed_pocket)

func _unhandled_input(event: InputEvent) -> void:
	# F4: restart the room on demand — after draining every lamp, after scattering mushrooms, or
	# just to watch the creatures approach from their start positions again.
	#
	# A RAW KEYCODE rather than an input action, for the same reason as the K/L/M/F3 keys in
	# `player.gd` (where the mechanism is explained in full, ~line 218): input actions live in
	# `project.godot`, which this project does not edit. `echo` is the auto-repeat a held key
	# generates, and without that guard holding F4 would queue dozens of reloads a second.
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F4:
		_restart()

## Rebuild the room from scratch. Everything resets in one go — lamp energy, creature positions,
## thrown mushrooms, both hands, the pocket — because none of it is reset, all of it is rebuilt.
##
## `reload_current_scene()` is the cheap old mechanism, and it is CORRECT HERE for a reason worth
## being precise about. It reloads whatever the SceneTree considers the current scene. In the
## shipped game that is `scenes/main.tscn`, the whole run — reloading it would drop you back on the
## first floor rather than the one you died on, which is exactly why `main.gd` had to stop using it
## and rebuild a `PackedScene` by hand instead (see the note there). In this scene the current scene
## IS the room, so the two meanings coincide again and the one-liner is the honest answer.
##
## There is no screen over the cut and nothing to wait for: the room is simply there again on the
## next frame. That is the entire point of tuning in here.
func _restart() -> void:
	# Deferred because `died` arrives from inside an `Area3D.body_entered` callback — i.e. while the
	# physics server is still iterating bodies — and tearing the scene down at that instant is
	# unsafe. `call_deferred` queues the call for the end of the frame, once things have settled.
	# The F4 path does not need this, but going through one door keeps the two identical.
	get_tree().reload_current_scene.call_deferred()
