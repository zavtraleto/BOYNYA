extends Node3D

## The Svetovik WHILE IT IS STILL IN YOUR HAND — the armed half of the throw verb, made
## expensive. Attaches to the root of `entities/throwables/held_svetovik.tscn`; the player
## instances that scene under `Camera3D/Hand` when you press 1, and frees it when you throw.
##
## Fiction, and it explains every rule below: YOUR GRIP IS WHAT HOLDS IT BACK. Smothered in the
## pocket, only delayed in your fist, free the instant you let go. So it cannot be put back, and
## a throw ignites it at once (the thrown prop always spawns at full charge — see svetovik.gd).
##
## Three phases, on a fuse this node owns:
##
##   DIM      — the child lamp is DEAD: cold, shadowless, outside the "lights" group. About two
##              metres of floor. You find your feet and the near wall; you do not read the room.
##   STUTTER  — in the last (randomised) beat the cold glow pulses. Still dead, still inert.
##              This is the player's only warning, and the reason holding is a decision at all.
##   LIT      — full charge, warm green, back in "lights", reach equal to a thrown Svetovik's.
##              Every hungry thing within R turns toward whoever is holding it. That is you.
##
## Talks to: its own `Light3D` child (which carries `world/lamp.gd`) and nothing else. Emits
## `ignited` upward — nothing listens yet; it is the seam a wake-up sound hangs off later.
##
## What it deliberately does not know about: CREATURES. It never looks for one, never asks how
## close one is, and has no code path that mentions the player either. The dim phase is invisible
## to creatures BY CONSTRUCTION — a dead lamp is not in "lights", and "lights" is the only thing
## `creature.gd` ever scans. There is no "creatures ignore dim light" rule anywhere; there is
## nothing to ignore.

## Fired the moment it stops being inert and becomes a beacon. Past-tense name because it reports
## something that already happened. Signals are the observer pattern: this node announces the
## event and does not care whether anyone is listening — which is exactly why it can be added now,
## before the sound that will eventually listen, without costing anything.
signal ignited

@export_group("Fuse")
## How long the grip holds it back. A RANGE, never a constant: a round number turns dread into
## arithmetic (DESIGN.md «круглых таймеров нет»). Long enough to cross a few metres and choose a
## spot, too short to carry one across a floor.
@export var wake_min := 2.5
@export var wake_max := 4.5
## How far ahead of ignition the stutter starts. Randomised for its own sake: a fixed lead would
## be a clock, and the player would learn to read the exact moment off it. Randomised, it stays
## what the design asks for — direction predictable, moment not.
@export var stutter_lead_min := 0.5
@export var stutter_lead_max := 0.9

@export_group("Stutter look")
@export var stutter_hz := 9.0      ## pulses per second
@export var stutter_depth := 0.7   ## how far each pulse dips, as a fraction of the base ember (1.0 = to black)

## Untyped on purpose. The child is statically a `Light3D`, and `ember_fraction` / `energy` /
## `max_energy` are not properties of `Light3D` — they belong to the script attached to it. A
## typed reference would refuse to compile on those lines. This is duck-typing, the same trick
## `creature.gd` uses on the "lights" group: what matters is that the object responds, not what
## class it claims to be. Assigned in _ready() rather than with @onready for the same reason —
## `@onready var x := $Light` would infer the static type and put us back where we started.
var _lamp

var _fuse := 0.0            ## seconds of grip left
var _stutter_lead := 0.0    ## when _fuse drops below this, start pulsing
var _base_ember := 0.0      ## the scene author's ember brightness; the stutter dips below it and returns here
var _lit := false

func _ready() -> void:
	_lamp = $Light
	_fuse = randf_range(wake_min, wake_max)
	_stutter_lead = randf_range(stutter_lead_min, stutter_lead_max)
	_base_ember = _lamp.ember_fraction

## FIRST TIME THIS DISTINCTION APPEARS IN THE PROJECT, so the full version:
##
## Godot gives a node two update callbacks. `_physics_process` runs on a FIXED clock (60 Hz by
## default) in lockstep with the physics server — every body move, ray, and collision must happen
## there, because that is the only place the simulation is in a coherent state, and because a
## fixed step is what makes movement reproducible instead of frame-rate dependent. `_process` runs
## ONCE PER RENDERED FRAME, at whatever rate the machine manages, and is for things you look at.
##
## This node only counts down and drives a brightness, so it belongs in `_process`: it touches no
## body, casts no ray, and running it faster than physics on a fast machine costs nothing and
## makes the stutter smoother. Both callbacks receive `delta` — seconds since the previous call of
## THAT callback — which is why time is always accumulated as `delta`, never as a frame count.
## (Compare `lamp.gd` and `creature.gd`: both are in `_physics_process`, and both have to be.)
func _process(delta: float) -> void:
	if _lit:
		return   # nothing left to count; the lamp runs itself from here

	_fuse -= delta
	if _fuse <= 0.0:
		_ignite()
		return

	if _fuse <= _stutter_lead:
		# abs(sin) gives a pulse that returns to full brightness at every peak, so the glow reads
		# as struggling rather than as a smooth fade — a fade would look like a battery dying,
		# which is the opposite of what is about to happen.
		var pulse := absf(sin(_fuse * TAU * stutter_hz))
		_lamp.ember_fraction = _base_ember * (1.0 - stutter_depth * (1.0 - pulse))

## Hand the borrowed display mesh in. Called by the player BEFORE this node is added to the tree,
## so the lamp's own `_ready` finds a mesh to build its glow material from.
##
## That ordering is why this uses `$Mesh` and not an `@onready` reference: @onready vars are
## assigned right before `_ready()` runs (see the note in lamp.gd), and `_ready()` does not run
## until the node ENTERS THE TREE. Configure-then-add is the normal Godot order for exactly this
## reason. `$Mesh` is plain `get_node("Mesh")`, and the children exist the moment the scene is
## instantiated, tree or no tree.
func show_mesh(m: Mesh) -> void:
	($Mesh as MeshInstance3D).mesh = m

## True once it has gone loud. Nothing needs this on the throw path — the thrown prop always
## spawns at full charge regardless — but it is the honest question to ask this node, and the HUD
## or a future sound will want it.
func is_lit() -> bool:
	return _lit

## Stop being inert. Note what is NOT here: no colour swap, no group juggling, no shadow toggle.
## Setting `energy` is enough — `lamp.gd`'s existing hysteresis relights on its next physics
## frame, swaps cold for warm in `_switch_look()`, rejoins "lights", and emits `light_relit`.
## Разгорание is not a new light system; it is the lamp the project already had, started at zero.
func _ignite() -> void:
	_lit = true
	_lamp.ember_fraction = _base_ember          # undo the stutter's last dip before it stops mattering
	_lamp.energy = _lamp.max_energy
	ignited.emit()
