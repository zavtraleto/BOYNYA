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
## Lights never know about creatures. A drinker REPORTS its draw via drink(); the lamp
## never looks back at who called. Works on both OmniLight3D and SpotLight3D — the only
## per-type code is which range property gets scaled (see _get_full_range / _set_range).

signal light_died     ## lit -> dead (energy hit 0). Seam for future creature-starving / sound.
signal light_relit    ## dead -> lit (energy climbed back past the threshold).

@export var max_energy := 3.0          ## the well's ceiling
@export var regen_rate := 0.3          ## r: energy/sec regained when nothing drinks (keep below any drinker's d; 0 = a battery)
@export var relight_fraction := 0.5   ## fraction of max energy needed to come back on after dying
@export var glow_mesh: MeshInstance3D  ## optional visible emitter; its emission scales with energy so the source dims with the light

var energy := max_energy
var _lit := true
var _drink_rate := 0.0                 ## draw reported by drinkers this frame; stacks, reset each tick
var _glow_material: StandardMaterial3D  ## per-instance copy of glow_mesh's material, so lamps dim independently
var _full_emission := 0.0               ## glow_mesh's full-charge emission multiplier

@onready var _full_intensity: float = light_energy    ## the scene's brightness = full-charge brightness
@onready var _full_range: float = _get_full_range()   ## the scene's range = full-charge reach

func _ready() -> void:
	# "lamps": every lamp forever — the set debug aim / future tooling scans to revive a
	# dead one. "lights": only while lit — the set a creature seeks. Left on death below,
	# rejoined on relight, so a creature never flows toward a dead well.
	add_to_group("lamps")
	add_to_group("lights")
	_setup_glow()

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
		light_died.emit()
	elif not _lit and energy >= relight_fraction * max_energy:
		_lit = true
		add_to_group("lights")
		light_relit.emit()

func _apply_light() -> void:
	if not _lit:
		light_energy = 0.0
		if glow_mesh != null:
			glow_mesh.visible = false   # the visible source goes dark with the light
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

## --- omni / spot range abstraction: the only per-type code ---
## `light_energy` lives on Light3D and works for both, but the reach property differs.
## `self` is statically the script's own type, which makes `self is OmniLight3D` a
## compile error ("can't be of type ..."), so widen to a Light3D local first; property
## access goes through get()/set() by name for the same reason.
func _get_full_range() -> float:
	var light: Light3D = self
	if light is OmniLight3D:
		return float(get("omni_range"))
	if light is SpotLight3D:
		return float(get("spot_range"))
	return 0.0

func _set_range(value: float) -> void:
	var light: Light3D = self
	if light is OmniLight3D:
		set("omni_range", value)
	elif light is SpotLight3D:
		set("spot_range", value)
