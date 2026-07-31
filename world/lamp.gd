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

## Physics layer 1 — level geometry. `bright_point()` casts against it so its ray stops on walls
## and floors and never on a creature or the player, who live on their own layers. Same value and
## same reason as `creature.gd`'s WORLD_MASK; it is duplicated rather than shared because a shared
## constant would need a home node, and neither script should depend on the other.
const WORLD_MASK := 1

## The well's ceiling — DERIVED, not authored. Set in _ready() from `energy_density * emitter_area()`.
##
## It stopped being an @export on purpose. A lamp's capacity is now a consequence of how big its
## emitting surface is, and leaving a hand-editable field beside the derived one would mean two ways
## to say the same thing, one of which silently loses. To make a single lamp deeper or shallower,
## change `energy_density` on that lamp.
var max_energy := 3.0

## Energy per m² of emitter. The one knob that converts fixture size into well depth.
##
## 3.0 is calibrated so that a 1×1 m emitter — and, via `point_emitter_area`, every existing point
## lamp — comes out at the max_energy of 3.0 this project has always used. So adopting the derived
## well changes no existing lamp's balance by design.
##
## NOTE THE ASYMMETRY, it is load-bearing: area scales the WELL and never `regen_rate`. If both
## scaled with area, time-to-kill would be `A·k / (d − A·ρ)` and a large enough panel would drive
## that denominator negative — an unkillable lamp, which is a direct breach of the mandatory
## `d > r`. Capacity may grow with size; the rate of refill may not.
@export var energy_density := 3.0
@export var regen_rate := 0.1          ## r: energy/sec regained when nothing drinks (keep below any drinker's d; 0 = a battery)
@export var relight_fraction := 0.5   ## fraction of max energy needed to come back on after dying
@export var starts_dark := false      ## begin at zero energy, already dead — a lamp that has to be LIT rather than one that has to be drained
@export var ember_fraction := 0.05    ## dead-lamp residual, as a fraction of full brightness — drives BOTH the orb's emission and the light it casts (0 = fully dark)
@export var ember_range := 4.0        ## dead-lamp lit radius in metres. Deliberately NOT `_full_range * ember_fraction`: see _apply_light
@export var ember_color := Color(0.55, 0.75, 0.9)  ## cold phosphor. Cold reads as inert — the tell that creatures ignore this light
@export var glow_mesh: MeshInstance3D  ## optional visible emitter; its emission scales with energy so the source dims with the light
@export var point_emitter_area := 1.0  ## m² a POINT light stands in for — see emitter_area()
## Optional additive mesh that draws this lamp's light IN THE AIR. See _setup_volume().
@export var volume_mesh: MeshInstance3D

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
	# Derive the well before anything reads it. `_apply_light()` divides by max_energy, so a zero
	# would be a division by zero rather than a dim lamp — the floor keeps a mis-authored
	# `area_size` of (0, 0) from taking the whole floor down.
	max_energy = maxf(0.001, energy_density * emitter_area())
	# Full charge is the starting state, and it has to be written here rather than at the
	# declaration — see the note on `energy` above. `starts_dark` below overrides it.
	energy = max_energy
	# "lamps": every lamp forever — the set debug aim / future tooling scans to revive a
	# dead one. "lights": only while lit — the set a creature seeks. Left on death below,
	# rejoined on relight, so a creature never flows toward a dead well.
	add_to_group("lamps")
	add_to_group("lights")
	_setup_glow()
	_setup_volume()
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
	# The visible bulb IS the emitting surface, so it has to be the same size as the emitter.
	# Scale rather than a per-size mesh: one QuadMesh authored at 1×1 becomes any fixture, which is
	# what keeps "three lamp types" three numbers in the Inspector instead of three assets.
	#
	# Note this scales the MESH, not the light. `Light3D` ignores node scale outright
	# (`light_3d.cpp:196-198` warns about exactly this), so `area_size` remains the only thing that
	# decides how big the emitter actually is.
	var light: Light3D = self
	if light is AreaLight3D:
		var s: Vector2 = get("area_size")
		glow_mesh.scale = Vector3(s.x, s.y, 1.0)

## Give volume_mesh its own material copy and force the flags that make a mesh read as LIGHT rather
## than as a surface.
##
## WHY A MESH AND NOT VOLUMETRIC FOG. Fog would occlude correctly and look better, and it was
## rejected anyway: its quality/cost knob is `rendering/environment/volumetric_fog/volume_size` in
## ProjectSettings, and `project.godot` is off-limits in this project — so it would be an expensive
## system with no way to tune it. A mesh also buys two things fog cannot: the falloff is authored as
## a texture, so the retro pass's colour banding lands where the artist chose instead of wherever it
## fell; and an unshaded additive mesh ADDS GLOW WITHOUT ILLUMINATING ANYTHING, so light gets more
## readable while the room stays exactly as dark. That last property is what keeps «темнота не зовёт
## — и слепит» intact by construction rather than by tuning.
##
## This is NOT the rejected «Послесвечение» (DECISIONS.md §Механики). That was a shader system in
## which surfaces reacted to light they had been under. This is a light source drawing its own
## present extent, with no shader and no surface involvement at all.
func _setup_volume() -> void:
	if volume_mesh == null:
		return
	var base_mat := volume_mesh.get_active_material(0)
	if base_mat is StandardMaterial3D:
		var mat := base_mat.duplicate() as StandardMaterial3D
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD          # light adds; it can never darken
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED # it IS light; nothing may shade it
		mat.cull_mode = BaseMaterial3D.CULL_FRONT               # so walking inside does not blank it
		mat.disable_receive_shadows = true                      # it is not a surface
		mat.proximity_fade_enabled = true                       # kills the seam where it meets the floor
		mat.proximity_fade_distance = 0.5
		mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
		mat.distance_fade_min_distance = 30.0
		mat.distance_fade_max_distance = 40.0
		# Tint from the light, but KEEP THE SCENE'S ALPHA. `light_color` is fully opaque, so assigning
		# it wholesale would set alpha to 1.0 and turn a faint haze into a solid additive block that
		# blows the whole frame to white. The scene material's alpha is the artist's density setting
		# and this function has no business overwriting it.
		var density: float = (base_mat as StandardMaterial3D).albedo_color.a
		mat.albedo_color = Color(light_color.r, light_color.g, light_color.b, density)
		volume_mesh.material_override = mat

## Shape the volume to the light's CURRENT extent. The player reads remaining charge off the size of
## the glow, which is only honest if this tracks `current_throw()` exactly.
##
## The emitter itself does not shrink — only the throw does — so an area light's volume keeps its
## fixture's width and height and collapses along its aim axis. A point light has no aim, so its
## volume is simply a sphere of the current throw.
##
## The +throw widening on X and Y is not fudge: light from a finite surface spreads as it travels,
## so the lit slab under a tube is wider than the tube.
func _fit_volume() -> void:
	var throw := current_throw()
	var light: Light3D = self
	if light is AreaLight3D:
		var s: Vector2 = get("area_size")
		volume_mesh.scale = Vector3(s.x + throw, s.y + throw, maxf(0.01, throw))
		# Centred half a throw down its own aim axis, since the mesh is authored as a unit box
		# centred on its origin and the light only travels one way.
		volume_mesh.position = Vector3(0.0, 0.0, -throw * 0.5)
	else:
		volume_mesh.scale = Vector3.ONE * maxf(0.01, throw)
		volume_mesh.position = Vector3.ZERO

## A drinker calls this each physics frame with its draw rate (energy/sec). Multiple
## drinkers stack. One-way report — the lamp never reads back who is drinking.
func drink(rate: float) -> void:
	_drink_rate += rate

## --- THE EMITTER: this lamp's light-producing SURFACE ---
##
## An OmniLight3D emits from a point. An AreaLight3D emits from a RECTANGLE with real size — a
## 3 m fluorescent tube produces light along its whole length, not from its midpoint. Every
## question below is about that surface, and every one of them is a question the lamp answers
## ABOUT ITSELF. It never learns who asked, which is how the "lights do not know about creatures"
## invariant survives a creature leaning on these constantly.
##
## Duck-typing, one rung below `has_method`: the type test widens `self` into a Light3D local
## first. `self` is statically this script's own type, so `self is AreaLight3D` will not compile —
## the same wrinkle the old range switch had. Properties then go through get() by name for the
## same reason.

## Area of the emitting surface in m². A point light has no surface, so it stands in for one square
## metre by convention (`point_emitter_area`). That convention is what keeps
## `max_energy = energy_density * emitter_area()` a SINGLE formula for every light type instead of
## a fork on node class — and a fork on node class is exactly what Task 1 just deleted.
func emitter_area() -> float:
	var light: Light3D = self
	if light is AreaLight3D:
		var s: Vector2 = get("area_size")
		return s.x * s.y
	return point_emitter_area

## Half the diagonal of the emitting surface — how far the emitter itself reaches from its origin.
## Zero for a point light.
##
## It is added to the throw in `current_reach()` but NOT scaled by charge, and that asymmetry is
## the physical truth of the thing: a draining tube does not get shorter. The fixture is a constant;
## only how far it throws light falls with `energy`.
func emitter_half_extent() -> float:
	var light: Light3D = self
	if light is AreaLight3D:
		var s: Vector2 = get("area_size")
		return sqrt(s.x * s.x + s.y * s.y) * 0.5
	return 0.0

## The point ON THIS EMITTER nearest to `p`.
##
## For a point light this is just the lamp's origin. For a 3 m tube it is the point on the tube
## beside whoever is asking — which is the whole reason this exists: a creature standing at one end
## of a tube should drink from that end, and several creatures should be able to line up along it,
## instead of all of them being told to walk to the midpoint.
##
## FIRST ENCOUNTER — transforms and local space. `global_transform` maps this node's own coordinate
## frame into the world's. Its inverse maps the other way, so `affine_inverse() * p` re-expresses a
## world point in the lamp's frame, where the emitter is simply a rectangle centred on the origin
## lying in the XY plane. Clamping is then trivial — two `clampf` calls and `z = 0` — and
## multiplying by `global_transform` sends the answer back out to world space. Doing this by hand in
## world coordinates would mean projecting onto two arbitrary axes; the transform does it for free,
## and it stays correct for a lamp mounted at any angle, which is what the dimension-agnostic
## invariant asks for.
func emitter_point_toward(p: Vector3) -> Vector3:
	var light: Light3D = self
	if not (light is AreaLight3D):
		return global_position
	var s: Vector2 = get("area_size")
	var local := global_transform.affine_inverse() * p
	local.x = clampf(local.x, -s.x * 0.5, s.x * 0.5)
	local.y = clampf(local.y, -s.y * 0.5, s.y * 0.5)
	local.z = 0.0
	return global_transform * local

## How far this lamp throws light FROM ITS EMITTING SURFACE, in metres. Scales with charge; 0 when
## dead. This is the number that shrinks as a well drains.
func current_throw() -> float:
	if not _lit:
		return 0.0
	return _full_range * (energy / max_energy)

## BOUNDING RADIUS from this node's origin — the sphere this lamp's light fits entirely inside.
##
## Read the name carefully: this is NOT "how far the light reaches" in any exact sense, and callers
## must not treat it as one. It exists for the creature's cheap distance gate, which is allowed —
## required, even — to over-include: a candidate that passes the gate still has to survive
## `lights_point()`. Over-including costs a few rays; under-including would lose real light.
## For a cone or a rectangle the exact question has no single radius, which is why it is a separate
## method and this one is only a bound.
func current_reach() -> float:
	if not _lit:
		return 0.0
	return current_throw() + emitter_half_extent()

## THE EXACT QUESTION: do I actually illuminate `p`?
##
## Pure geometry, and deliberately no raycast. The occlusion ray needs the caller's own exclusion
## list (a creature excludes its own body), and that is the caller's business, not the lamp's.
## Handing the lamp a list of RIDs would be the first crack in "lights do not know about creatures".
## So the caller pairs this with its own ray, fired from `emitter_point_toward(p)`.
func lights_point(p: Vector3) -> bool:
	if not _lit:
		return false
	var q := emitter_point_toward(p)
	if q.distance_to(p) > current_throw():
		return false
	var light: Light3D = self
	if light is AreaLight3D:
		# SINGLE-SIDED. Godot's area lights emit along local −Z only: their bounds are built as
		# `AABB(-Vector3(w, h, 0), Vector3(2w, 2h, -len))` (`light_3d.cpp:187`) — note the negative
		# depth. So a tube mounted on a ceiling does not light the ceiling above it, and «свет не
		# пересекает этажи» gains a physical basis instead of resting on a ray test alone.
		return (p - q).dot(-global_transform.basis.z) > 0.0
	return true

## The centre of the pool this lamp casts — one ray along its aim axis to the first surface it meets.
##
## WHY THIS EXISTS, because it looks like a convenience and is not. A creature finds light by fanning
## `spill_rays` bearings over a sphere and testing where they land. The chance that fan finds a given
## pool is the pool's solid angle as a fraction of the whole sphere — for a 0.5 m pool at 12 m that is
## about 1% per scan, so a small lamp takes something like 34 seconds to be noticed. On a floor built
## for two or three minutes that is indistinguishable from never. Handing the creature one
## known-good point costs a single ray and removes the failure mode; raising `spill_rays` instead
## would charge every creature on every scan for a problem only small pools have.
##
## A point light has no aim axis, so it falls back to straight down — which is where a hanging lamp
## or a mushroom lying on the floor puts its pool anyway.
func bright_point() -> Vector3:
	var light: Light3D = self
	var aim := -global_transform.basis.z if light is AreaLight3D else Vector3.DOWN
	var to := global_position + aim * current_throw()
	var params := PhysicsRayQueryParameters3D.create(global_position, to, WORLD_MASK)
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return to
	return hit.position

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
		# A dead lamp draws no volume at all. A glowing volume is visible from anywhere with line of
		# sight, which is REVEALING A PATH — precisely what the ember doctrine forbids («уголёк
		# отмечает узел, но никогда не показывает путь»). The ember stays a pool on the floor.
		if volume_mesh != null:
			volume_mesh.visible = false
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
	if volume_mesh != null:
		volume_mesh.visible = true
		_fit_volume()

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
