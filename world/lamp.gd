extends Light3D

## A lamp is a WELL. It owns an `energy` reserve that passively regenerates at rate `r`
## when nothing drinks from it, and drains when a drinker draws on it (d > r, so a held
## drinker always wins). `energy` drives BOTH the light's intensity and its reach.
##
## Hysteresis relight: at energy 0 the lamp dies — it goes dark and leaves the "lights"
## group, so a seeking creature never targets a dead well. Regen keeps climbing while it
## is dark; it relights only once energy passes `relight_fraction` of max. "Off for a
## while, then it glows" is emergent from r vs the threshold — there is no lifetime timer.
##
## A dead lamp is not black: it leaves an EMBER (`уголёк`) — a faint, COLD, shadowless pool.
## The rule the tuning must obey: an ember MARKS A NODE, it never reveals a path. You can find
## the lamp in the dark; you cannot read the room, the corridor, or what is walking down it.
## That distinction is load-bearing — «темнота не зовёт — и слепит» is one of the design's bearing
## walls, and an ember bright enough to navigate by deletes it.
##
## Cold = inert, warm = live, and the swap happens in code, not by convention. It is the player's
## only tell for which lights pull creatures. If a nearly-drained live lamp looked like an ember,
## creature flow would stop being predictable — the one thing that must stay predictable.
## Creatures need no code for this: they only ever scan the "lights" group, and a dead lamp is
## not in it. An inert decorative light is simply a Light3D with no script — it never joins the
## group, so creature logic cannot see it at all.
##
## Lights never know about creatures. A drinker REPORTS its draw via drink(); the lamp
## never looks back at who called. Works on both OmniLight3D and SpotLight3D — the only
## per-type code is which range property gets scaled (see _get_full_range / _set_range).

signal light_died     ## lit -> dead (energy hit 0). Seam for future creature-starving / sound.
signal light_relit    ## dead -> lit (energy climbed back past the threshold).

@export var max_energy := 3.0          ## the well's ceiling
@export var regen_rate := 0.1          ## r: energy/sec regained when nothing drinks (keep below any drinker's d; 0 = a battery)
@export var relight_fraction := 0.5   ## fraction of max energy needed to come back on after dying
@export var starts_dark := false      ## begin at zero energy, already dead — a lamp that has to be LIT rather than one that has to be drained
@export var ember_fraction := 0.05    ## dead-lamp residual, as a fraction of full brightness — drives BOTH the orb's emission and the light it casts (0 = fully dark)
@export var ember_range := 4.0        ## dead-lamp lit radius in metres. Deliberately NOT `_full_range * ember_fraction`: see _apply_light
@export var ember_color := Color(0.55, 0.75, 0.9)  ## cold phosphor. Cold reads as inert — the tell that creatures ignore this light
@export var glow_mesh: MeshInstance3D  ## optional visible emitter; its emission scales with energy so the source dims with the light

## Assigned properly in _ready(). It CANNOT be initialised from `max_energy` here: a member
## initialiser runs at construction, before the scene's stored property values are applied, so it
## would capture the declared default rather than what the scene actually says.
var energy := 0.0
var _lit := true
var _drink_rate := 0.0                 ## draw reported by drinkers this frame; stacks, reset each tick
var _glow_material: StandardMaterial3D  ## per-instance copy of glow_mesh's material, so lamps dim independently
var _full_emission := 0.0               ## glow_mesh's full-charge emission multiplier

# Whatever the scene author set IS the full-charge look — the script never invents these, it
# only scales them down. @onready vars are assigned right BEFORE _ready() runs, so these are all
# safely captured before _setup_glow() (called from _ready) or any death can mutate them.
@onready var _full_intensity: float = light_energy    ## the scene's brightness = full-charge brightness
@onready var _full_range: float = _get_full_range()   ## the scene's range = full-charge reach
@onready var _full_color: Color = light_color         ## the live (warm) tint, restored on relight
@onready var _full_shadow: bool = shadow_enabled      ## embers drop shadows; a relit lamp gets them back

func _ready() -> void:
	# Full charge is the starting state, and it has to be written here rather than at the
	# declaration — see the note on `energy` above. `starts_dark` below overrides it.
	energy = max_energy
	# "lamps": every lamp forever — the set debug aim / future tooling scans to revive a
	# dead one. "lights": only while lit — the set a creature seeks. Left on death below,
	# rejoined on relight, so a creature never flows toward a dead well.
	add_to_group("lamps")
	add_to_group("lights")
	_setup_glow()
	# Born dark. Runs AFTER _setup_glow() because _switch_look() tints the orb material that
	# call creates — flipped the other way round the orb would keep its warm emission.
	#
	# Why this needs a flag instead of a scene author simply writing `energy = 0` from outside:
	# `energy` is a plain var and `_lit` starts true, so a lamp zeroed from elsewhere would still
	# spend its first physics frame lit AND inside the "lights" group. That is one frame of
	# visible flash and one frame in which a creature's scan could honestly see it. The state has
	# to be consistent before anything else gets a turn.
	#
	# No light_died here on purpose: the signal means "this well ran out", and a lamp that was
	# never lit has nothing to report. Firing it at birth would be a lie to every future listener.
	if starts_dark:
		energy = 0.0
		_lit = false
		remove_from_group("lights")
		_switch_look(true)
		_apply_light()   # wear the ember immediately instead of one physics frame from now

## Give glow_mesh its own material copy (so dimming one lamp doesn't dim every instance
## sharing the scene material) and match its emission tint to the light.
func _setup_glow() -> void:
	if glow_mesh == null:
		return
	var base_mat := glow_mesh.get_active_material(0)
	if base_mat is StandardMaterial3D:
		_glow_material = base_mat.duplicate() as StandardMaterial3D
		_glow_material.emission = light_color
		glow_mesh.material_override = _glow_material
		_full_emission = _glow_material.emission_energy_multiplier

## A drinker calls this each physics frame with its draw rate (energy/sec). Multiple
## drinkers stack. One-way report — the lamp never reads back who is drinking.
func drink(rate: float) -> void:
	_drink_rate += rate

## Current lit reach in metres (energy-scaled); 0 when dead. A creature adds this to its own
## sense radius to decide whether this well's glow touches it — a brightening well pulls farther.
## Mirrors the reach applied in _apply_light (`_full_range * frac`); the one-way report stands —
## the lamp never learns who read it.
func current_reach() -> float:
	if not _lit:
		return 0.0
	return _full_range * (energy / max_energy)

## Lit or dead, as a question anyone may ask. The audio component needs it to know whether the hum
## should be on, and re-deriving it from `is_in_group("lights")` would work but would tie a caller
## to a group whose meaning is "what creatures seek" — a different fact that happens to coincide.
## `_lit` is the fact itself; this only makes it public. Read-only on purpose: the well decides
## when it dies, nobody sets this from outside.
func is_lit() -> bool:
	return _lit

## DEBUG ONLY (the L key): shove energy in directly to test relight without waiting on
## passive regen. Not part of the real economy — real regen is passive. Retire with the debug keys.
func debug_add_energy(amount: float) -> void:
	energy = min(max_energy, energy + amount)

func _physics_process(delta: float) -> void:
	# A drinker present this frame suppresses regen and pulls energy down; otherwise the
	# well refills. d > r guarantees a held drinker always net-drains.
	if _drink_rate > 0.0:
		energy = max(0.0, energy - _drink_rate * delta)
	else:
		energy = min(max_energy, energy + regen_rate * delta)
	_drink_rate = 0.0
	_update_lit_state()
	_apply_light()

func _update_lit_state() -> void:
	if _lit and energy <= 0.0:
		_lit = false
		remove_from_group("lights")   # dead wells are not seek targets
		_switch_look(true)
		light_died.emit()
	elif not _lit and energy >= relight_fraction * max_energy:
		_lit = true
		add_to_group("lights")
		_switch_look(false)
		light_relit.emit()

## Swap the properties that change only at the lit/dead EDGE — colour and shadows. Everything
## that varies continuously with energy lives in _apply_light instead.
##
## The split is worth naming: _apply_light runs every physics frame, so anything assigned there
## is re-assigned ~60x/sec. For values that only change on a state transition that is wasted work
## and, worse, it hides *when* the change happens. _update_lit_state already detects both edges
## (it is where the signals fire), so the one-shot belongs here.
func _switch_look(dead: bool) -> void:
	# Shadows off while dead. Two reasons: in a blackout EVERY lamp is dead at once, so shadow
	# maps on all of them is the expensive case; and depth fog fights with shadows (see CLAUDE.md).
	# The price is the constraint on ember_range — a shadowless light in Godot has nothing telling
	# it where to stop, so it lights geometry THROUGH walls, out to its full radius. That bleed,
	# not taste, is the hard ceiling on ember_range: too wide and your dead lamp glows into the
	# next room. If it ever needs to be large, it needs shadows back, and then it isn't cheap.
	shadow_enabled = _full_shadow and not dead
	light_color = ember_color if dead else _full_color
	if _glow_material != null:
		# The orb is what the player actually picks out at distance, so it carries the tell too —
		# a warm bulb over a dead lamp would be a lie about where creatures will go.
		_glow_material.emission = ember_color if dead else _full_color

func _apply_light() -> void:
	if not _lit:
		# Dead: the ember. A landmark, not illumination — you find the lamp, you don't read the
		# room. Held FIXED rather than tracking the hidden regen underneath, so a dark lamp never
		# telegraphs how close it is to coming back: the blackout stays a blackout right up to the
		# moment it ends.
		#
		# Reach is its own knob here, not `_full_range * ember_fraction` like the live branch below.
		# For a LIVE lamp that coupling is load-bearing — reach and brightness are the same number
		# because `R` (what a creature can perceive) is built out of it. An ember is invisible to
		# creatures by construction, so it owes that arithmetic nothing and is free to be wide and
		# barely-there, or narrow and clear, whichever reads.
		light_energy = _full_intensity * ember_fraction
		_set_range(ember_range)
		if glow_mesh != null:
			glow_mesh.visible = ember_fraction > 0.0
			if _glow_material != null:
				_glow_material.emission_energy_multiplier = _full_emission * ember_fraction
		return
	# Energy drives intensity AND reach together, so a refilling well touches near
	# creatures first and distant ones only as it brightens.
	var frac := energy / max_energy
	light_energy = _full_intensity * frac
	_set_range(_full_range * frac)
	if glow_mesh != null:
		glow_mesh.visible = true
		if _glow_material != null:
			_glow_material.emission_energy_multiplier = _full_emission * frac

## --- range, for any light type ---
## `omni_range`, `spot_range` and `area_range` are three inspector names for ONE underlying
## parameter, `PARAM_RANGE` (`.godot-source/scene/3d/light_3d.cpp:653, :686, :764`). Reaching it
## directly means this script never asks what kind of light it is wearing — which is what lets the
## same well logic sit on an OmniLight3D mushroom and an AreaLight3D ceiling panel unchanged.
##
## This replaces a switch on node class. That switch also had to route through get()/set() by
## string, because `self` is statically this script's own type and `self is OmniLight3D` will not
## compile. Neither workaround is needed once the parameter is addressed by its real identity.
func _get_full_range() -> float:
	return get_param(Light3D.PARAM_RANGE)

func _set_range(value: float) -> void:
	set_param(Light3D.PARAM_RANGE, value)
