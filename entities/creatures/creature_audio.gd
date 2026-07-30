extends Node3D

## THE VOICE OF A CREATURE. Attaches to the `Audio` node — a plain `Node3D` child of the creature —
## in `entities/creatures/creature.tscn`.
##
## One continuous voice, always sounding, whose pitch and volume are a function of HUNGER:
## hungry is higher and louder, feeding is lower and quieter. It is «сытое молчит, голодное шумит»
## (DESIGN.md) made audible, and it is an INTERFACE, not atmosphere — the player's only way to
## place a creature in the dark.
##
## Signals in:  `light_sighted` from the parent creature.
## Signals out: none.
##
## ─────────────────────────────────────────────────────────────────────────────────────────────
## THE INVARIANT THIS FILE EXISTS UNDER, stated first because it is the easiest one in the project
## to break by accident, and because breaking it produces a bug that SOUNDS FINE:
##
##   A creature does not perceive the player. That holds for audio exactly as it holds for
##   behaviour. Nothing here may read the player's position, distance, facing or existence — not
##   for volume, not for pitch, not for timing, not for a "only play when nearby" optimisation.
##
## There is no `get_node("../../Player")`, no `"player"` group query, no `distance_to`. The check,
## and it is worth running after any edit here:
##
##     grep -in "player" entities/creatures/creature_audio.gd
##
## Every hit must be a comment or the class name `AudioStreamPlayer3D`. A hit in executable code
## that is not that class name means the invariant has been broken.
##
## Distance is handled ENTIRELY by 3D spatial attenuation. `AudioStreamPlayer3D` reports its world
## position to the audio server, and the server mixes it against the active listener (the player's
## `Camera3D`, since no explicit `AudioListener3D` exists). Neither node holds a reference to the
## other; the coupling lives in the mixer, where it belongs. So the creature genuinely does not
## know anyone is listening — the fiction and the code agree, rather than the code faking it.
## ─────────────────────────────────────────────────────────────────────────────────────────────
##
## HUNGER LIVES HERE, NOT ON THE CREATURE. `creature.gd` has three states and no hunger value, and
## it stays that way: a hunger float on the creature would be a new simulation quantity that the
## three-state law would eventually have to absorb (see docs/DECISIONS.md). What this component does
## instead is read the creature's discrete DRINKING flag and smooth it into a continuous 0..1
## envelope of its own. The result is the required continuous transition — one clip, pitch and
## volume sliding between two ends — with no switch between separate clips anywhere, and no new
## state upstream. The creature is unaware this number exists.

@export_group("Voice shape")
## 0..1 shape sampled at hunger (0 = feeding, 1 = starving). Output 1 = the hungry end of the
## ranges below. Separate from the ranges for the same reason as in `world/lamp_audio.gd`: the
## curve is the feel, the range is the loudness, and tuning one must not undo the other.
@export var hunger_to_voice: Curve

@export_group("Voice range")
@export var pitch_fed := 0.75         ## feeding: low
@export var pitch_hungry := 1.20      ## starving: higher
@export var db_fed := -24.0           ## feeding: nearly furniture (DESIGN.md: "молчит, почти мебель")
@export var db_hungry := -8.0         ## starving: the thing you hear across a floor

@export_group("Transition")
## Seconds to cross the whole 0..1 range. Asymmetric on purpose, and this asymmetry is the design:
## going quiet on finding food should be quick and noticeable — it tells the player a lamp is being
## drunk right now — while coming back up is slow, so a creature that lost its light does not snap
## back to full volume the instant the lamp dies. RANGES are not used here because these are not
## events the player waits out; they are the slew rate of a continuous signal, the audio equivalent
## of thrown_body.gd's REST_SPEED rather than of its slide timer.
@export var feed_time := 1.2          ## hungry -> fed
@export var hunger_time := 4.0        ## fed -> hungry

@export_group("Turn one-shot")
@export var turn_pitch_min := 0.92
@export var turn_pitch_max := 1.10
## Minimum gap between turn sounds, as a RANGE (CLAUDE.md: time is never a constant). A creature
## re-scans every 0.2–0.5s and can legitimately flip between two equidistant lamps on consecutive
## scans; without a floor on the retrigger that reads as a stutter rather than as a decision.
@export var turn_cooldown_min := 0.35
@export var turn_cooldown_max := 0.7

@onready var voice: AudioStreamPlayer3D = $Voice
@onready var turn: AudioStreamPlayer3D = $Turn

## The creature we speak for. Untyped for the same duck-typing reason as in `lamp_audio.gd`:
## `is_drinking()` belongs to the script on that `CharacterBody3D`, not to the class.
var _creature

## 0 = fed, 1 = starving. Starts starving: a creature that has just spawned has not eaten.
var _hunger := 1.0
var _turn_cooldown := 0.0

func _ready() -> void:
	_creature = get_parent()
	if _creature == null or not _creature.has_method("is_drinking"):
		push_warning("creature_audio: parent is not a creature (no is_drinking) — staying silent")
		set_process(false)
		return
	_creature.light_sighted.connect(_on_light_sighted)
	# The voice never stops, so there is no gate and no fade machinery here — unlike a lamp, a
	# creature is not sometimes absent. Started in _ready rather than on the first frame because
	# nothing about it depends on the parent having finished its own _ready (contrast the careful
	# `_primed` dance in lamp_audio.gd, which needs the lamp's final lit state).
	voice.play()

func _process(delta: float) -> void:
	# CONTINUOUS. `move_toward` walks a value toward a target by at most a given step and stops
	# exactly on it — no overshoot, no easing tail that never quite arrives. Dividing by the
	# crossing time turns "cross the whole 0..1 range in N seconds" into a per-frame step.
	var target := 0.0 if _creature.is_drinking() else 1.0
	var crossing: float = feed_time if target < _hunger else hunger_time
	_hunger = move_toward(_hunger, target, delta / maxf(crossing, 0.001))

	var s := _hunger if hunger_to_voice == null else hunger_to_voice.sample_baked(_hunger)
	voice.pitch_scale = lerpf(pitch_fed, pitch_hungry, s)
	voice.volume_db = lerpf(db_fed, db_hungry, s)

	if _turn_cooldown > 0.0:
		_turn_cooldown -= delta

## DISCRETE. One sound per turn toward a light, never derived from the hunger number above — a turn
## is not a change in appetite and must not be inferred from one.
func _on_light_sighted() -> void:
	if _turn_cooldown > 0.0:
		return
	_turn_cooldown = randf_range(turn_cooldown_min, turn_cooldown_max)
	turn.pitch_scale = randf_range(turn_pitch_min, turn_pitch_max)
	turn.play()

## For the same reason lamp_audio has one: audio is not diagnosable by ear. No HUD reads this yet —
## the debug block is deliberately lamp-only this pass, so the two parametric sources get tuned
## separately — but the numbers are here the moment a second block is worth adding.
func debug_readout() -> Dictionary:
	return {
		"hunger": _hunger,
		"drinking": _creature.is_drinking(),
		"pitch": voice.pitch_scale,
		"db": voice.volume_db,
		"bus": voice.bus,
		"playing": voice.playing,
	}
