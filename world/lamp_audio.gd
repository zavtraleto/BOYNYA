extends Node3D

## THE VOICE OF A LAMP. Attaches to the `Audio` node — a plain `Node3D` child of a lamp — in
## `world/lamp.tscn` and in `entities/throwables/held_svetovik.tscn` (under its `Light`). Every
## static lamp gets one, and so does every thrown Svetovik for free, because `svetovik.gd` builds
## its light by instancing `lamp.tscn`.
##
## It OBSERVES the lamp above it and never writes to it. The lamp does not know it makes a sound;
## delete this node and the light economy is unchanged. That one-way direction is the whole point
## of putting audio in its own component instead of inside `lamp.gd`.
##
## TWO MECHANISMS, KEPT APART. This is the load-bearing idea in the file:
##
##   CONTINUOUS — the hum. Read `energy` every frame, map it through curves, write pitch and
##                volume. Derived from STATE, so it can never miss a change or fire twice.
##   DISCRETE   — ignition and death. Driven by the lamp's `light_relit` / `light_died` signals,
##                which fire exactly once on each edge.
##
## Doing it the other way round breaks in two specific ways, and both are worth naming because
## they are the classic audio bugs: build a continuous value out of events and you get STEPPING
## (the sound only changes when something fires); poll for an event by watching a value and you
## get MISSES AND DUPLICATES (a lamp that dips to zero between two polls never dies audibly; one
## that sits at zero for three frames dies three times).
##
## Signals in:  `light_relit`, `light_died` from the parent lamp.
## Signals out: none. Nothing needs to know a sound happened.
## Groups:      none. It never joins "lights" or "lamps" — it is not a light, it is a speaker.
##
## What it deliberately does not know about: THE PLAYER. There is no distance-to-player term
## anywhere in here. How loud a lamp is at the listener is decided entirely by the
## `AudioStreamPlayer3D` nodes below, by 3D attenuation, which the audio server computes against
## the active listener without either node holding a reference to the other. The same rule is an
## outright invariant for creatures (see `entities/creatures/creature_audio.gd`); for lamps it is
## merely correct, and keeping both sides identical is what stops the creature version from
## quietly drifting.

# --- concepts that first appear in this project here; later files assume them ---
#
# DECIBELS. `volume_db` is logarithmic, not a 0..1 slider. 0 dB means "unchanged", −6 dB is
# roughly half the amplitude, −12 dB a quarter, and about −80 dB is inaudible. Every −6 dB halves
# it again, which is why a range like −6..−18 dB is a big audible move even though it looks small.
# The conversion from a linear 0..1 factor is `linear_to_db()`, and `linear_to_db(0.0)` is −INF —
# a real infinity that would poison the mixer — so anywhere a linear gain can reach zero it gets
# clamped first. That is the only reason `maxf(..., 0.0001)` appears below.
#
# CURVE. A `Curve` is a Resource: a saved object with its own inspector, stored inside the scene
# as a sub-resource. Exporting one gives a draggable graph in the Inspector instead of a formula
# in this file, which is the entire point — the shape is tuned by ear, at runtime, by someone
# who is not editing code. `sample_baked(x)` reads it through a precomputed lookup table (cheap,
# right for something called 60+ times a second); plain `sample(x)` evaluates the bezier directly.
# Both take x in the curve's domain, here 0..1 = empty..full lamp.
#
# ATTENUATION. `AudioStreamPlayer3D` positions a sound in the world and lets the audio server fall
# it off with distance and pan it. `unit_size`, `max_distance` and `attenuation_model` live on
# those child nodes and are already Inspector-editable, so they are deliberately NOT mirrored as
# exports here — two places to set one number is how they end up disagreeing.

@export_group("Hum shape")
## Pure 0..1 SHAPES, sampled at charge (x = 0 empty, 1 full). Output 1 means "full-lamp end of the
## range", 0 means "dying end". Shape and range are separate exports on purpose: flattening the
## curve must not throw away a range you already dialled in, and widening the range must not
## re-draw your curve. The default shapes sit near 1 for most of the lamp's life and fall off a
## cliff below ~0.3, so what the player notices is the RATE of change late on, not the value.
@export var charge_to_pitch: Curve
@export var charge_to_volume: Curve
## Instability, sampled the same way but pointing the other direction: ~0 at full charge, 1 at
## empty. A dying lamp announces itself by becoming UNSTEADY, which reads long before a pitch
## shift does.
@export var charge_to_instability: Curve

@export_group("Hum range")
@export var pitch_full := 0.85        ## full lamp: low and dense
@export var pitch_dying := 1.30       ## empty lamp: thin
@export var volume_full_db := -6.0    ## full lamp: present
@export var volume_dying_db := -18.0  ## empty lamp: quiet

@export_group("Instability")
## Two wobble rates, summed. One sine is a metronome and the ear locks onto it within a second;
## two at unrelated rates never line up, so it reads as wavering. Rolled per lamp from a RANGE at
## birth — CLAUDE.md: "time is never a constant" — which also means no two lamps in a room waver
## together, so a corridor of dying lamps sounds like several failing things, not one.
@export var wobble_hz_min := 0.7
@export var wobble_hz_max := 2.3
@export var wobble_hz2_min := 3.1
@export var wobble_hz2_max := 5.7
@export var wobble_pitch := 0.06      ## max pitch swing (± this) at full instability
@export var wobble_db := 6.0          ## max DIP depth in dB at full instability

@export_group("Envelope")
## The hum fades rather than starting or stopping abruptly. A hard cut on a looping sample is an
## audible click — the waveform is snapped mid-cycle — and the click is louder than the hum.
@export var fade_in := 0.25
@export var fade_out := 0.6

@export_group("One-shots")
## Per-play pitch jitter, so the twentieth lamp death does not sound like a UI beep. Ranges again,
## same invariant, same reason.
@export var ignite_pitch_min := 0.94
@export var ignite_pitch_max := 1.06
@export var die_pitch_min := 0.90
@export var die_pitch_max := 1.04

@onready var hum: AudioStreamPlayer3D = $Hum
@onready var ignite: AudioStreamPlayer3D = $Ignite
@onready var die: AudioStreamPlayer3D = $Die

## The lamp we speak for. UNTYPED on purpose: it is statically an `OmniLight3D` (or a `SpotLight3D`),
## and `energy` / `max_energy` / `is_lit` belong to the SCRIPT attached to it, not to the class. A
## typed `Light3D` reference would refuse to compile on every line below. This is duck-typing — the
## same trick `creature.gd` uses on the "lights" group and `held_svetovik.gd` uses on its `$Light`:
## what matters is that the object answers, not what class it claims to be.
var _lamp

var _t := 0.0            ## seconds of wobble time; only ever grows
var _w1 := 0.0           ## the two wobble rates, in radians/sec, rolled at birth
var _w2 := 0.0
var _phase := 0.0        ## random start offset, so lamps born on the same frame are not in sync
var _gate := 0.0         ## fade envelope, 0..1 linear. Multiplies the hum's volume.
var _primed := false     ## has the first frame snapped the gate to reality yet? See _process.

# Last values written, kept only so debug_readout() can show the same numbers the mixer got
# rather than recomputing them and possibly disagreeing with what you are hearing.
var _charge := 0.0
var _shape := 0.0
var _pitch_base := 0.0
var _db_base := 0.0
var _wobble := 0.0

func _ready() -> void:
	_lamp = get_parent()
	# get_parent() rather than an @export NodePath: this node is meaningless anywhere except
	# directly under a lamp, and an export would invite someone to point it somewhere else.
	if _lamp == null or not _lamp.has_method("is_lit"):
		push_warning("lamp_audio: parent is not a lamp (no is_lit) — this node will stay silent")
		set_process(false)
		return

	_w1 = randf_range(wobble_hz_min, wobble_hz_max) * TAU
	_w2 = randf_range(wobble_hz2_min, wobble_hz2_max) * TAU
	_phase = randf() * TAU

	# SIGNALS ARE THE OBSERVER PATTERN: the lamp announces an edge and does not know or care who
	# listens. Connecting here rather than in the editor keeps the wiring visible in the file that
	# depends on it — if you delete this node, nothing dangles.
	_lamp.light_relit.connect(_on_light_relit)
	_lamp.light_died.connect(_on_light_died)

## NODE LIFECYCLE, first time it matters in this project. Godot runs `_ready()` DEPTH-FIRST:
## every child is ready before its parent. So when this `_ready()` runs, the lamp's own `_ready()`
## has NOT run yet — its `starts_dark` branch has not executed, and `_lit` is still sitting at its
## declared default of `true`.
##
## Reading `is_lit()` here would therefore be a lie for exactly the lamps that matter: a held
## Svetovik is born dark, we would open the gate anyway, and because `lamp.gd` deliberately does
## NOT emit `light_died` for a lamp that was never lit, no signal would ever arrive to close it.
## A dead mushroom would hum in your hand, forever.
##
## The fix is to ask on the first `_process` frame instead. `_process` does not run until the whole
## tree is ready, so by then the lamp's state is final. `_primed` snaps the gate to reality once,
## with no fade, because a lamp that is already burning when the level loads has not just ignited.
func _process(delta: float) -> void:
	var lit: bool = _lamp.is_lit()
	if not _primed:
		_primed = true
		_gate = 1.0 if lit else 0.0
		if lit:
			hum.play()

	# --- CONTINUOUS: charge -> pitch, volume, instability ---------------------------------
	# max_energy could legitimately be 0 on a misconfigured lamp; guard rather than produce NAN,
	# which would silently propagate into the mixer and is miserable to track down.
	var maxe: float = _lamp.max_energy
	_charge = clampf(_lamp.energy / maxe, 0.0, 1.0) if maxe > 0.0 else 0.0

	_shape = _sample(charge_to_pitch, _charge)
	_pitch_base = lerpf(pitch_dying, pitch_full, _shape)
	_db_base = lerpf(volume_dying_db, volume_full_db, _sample(charge_to_volume, _charge))

	# Two unrelated sines, normalised back into −1..1. The 0.6 weight keeps the faster one as a
	# tremble on top of the slower drift rather than an equal partner.
	_t += delta
	_wobble = (sin(_t * _w1 + _phase) + 0.6 * sin(_t * _w2)) / 1.6
	var unsteady := _sample(charge_to_instability, _charge)

	# Pitch takes the swing in both directions — that is wavering.
	var pitch := _pitch_base + wobble_pitch * unsteady * _wobble
	# Volume takes it in ONE direction only: down. A symmetric volume LFO reads as tremolo, a
	# musical effect; a lamp that only ever dips below its own level reads as failing. Mapping the
	# −1..1 wobble to a 0..1 amount and subtracting is what makes it dips rather than pulses.
	var dip := (1.0 - (_wobble + 1.0) * 0.5) * wobble_db * unsteady
	var db := _db_base - dip

	# --- ENVELOPE -------------------------------------------------------------------------
	var target := 1.0 if lit else 0.0
	var fade: float = fade_in if target > _gate else fade_out
	_gate = move_toward(_gate, target, delta / maxf(fade, 0.001))

	if _gate <= 0.0:
		# Fully faded out. Stop rather than play silence: a stopped player costs no voice, and
		# voices are a finite pool shared by every sound in the game.
		if hum.playing:
			hum.stop()
	else:
		if not hum.playing:
			hum.play()
		hum.pitch_scale = pitch
		# The gate is a LINEAR gain, volume_db is logarithmic, so it is converted before it can be
		# added. Multiplying a dB value by 0.5 would not halve the volume, it would halve the
		# exponent — a completely different and wrong curve.
		hum.volume_db = db + linear_to_db(maxf(_gate, 0.0001))

## --- DISCRETE: the two edges ---------------------------------------------------------------
## Neither of these touches the hum's pitch or volume. They only open or close the gate and fire
## their own player. Keeping the one-shots on separate `AudioStreamPlayer3D` nodes matters:
## calling play() on a player that is already playing RESTARTS it, so sharing one node would mean
## a relight could cut a death off mid-collapse.

func _on_light_relit() -> void:
	ignite.pitch_scale = randf_range(ignite_pitch_min, ignite_pitch_max)
	ignite.play()

func _on_light_died() -> void:
	die.pitch_scale = randf_range(die_pitch_min, die_pitch_max)
	die.play()

## Sample a shape curve, tolerating an empty slot. An unset Curve export is null, and calling a
## method on null is a hard crash — but a lamp with no curve assigned should be quietly linear,
## not fatal, because that is the state every lamp is in for the first minute of authoring one.
func _sample(curve: Curve, x: float) -> float:
	if curve == null:
		return x
	return curve.sample_baked(x)

## Everything the HUD readout shows, in one call. It returns what was actually WRITTEN to the
## mixer this frame, not a fresh recomputation — the point of the readout is to tell a curve
## problem from an instability problem from a routing problem, and it can only do that if it is
## reporting the same numbers you are hearing.
func debug_readout() -> Dictionary:
	return {
		"charge": _charge,
		"shape": _shape,
		"pitch_base": _pitch_base,
		"pitch": hum.pitch_scale,
		"db_base": _db_base,
		"db": hum.volume_db,
		"wobble": _wobble,
		"gate": _gate,
		"bus": hum.bus,
		"playing": hum.playing,
	}
