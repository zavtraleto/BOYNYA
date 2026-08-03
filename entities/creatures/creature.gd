extends CharacterBody3D

## A creature is a function of light. Exactly three states, and it never perceives the
## player — it only queries the "lights" group and the world geometry.
##
##   SEEKING   — it can see light from a live lamp → walk toward that lamp. Straight while the
##               body is clear; when a wall crosses the path, hug it toward the target until the
##               way opens, then resume.
##   DRINKING  — parked at a light it can actually REACH → drink `drink_rate`/sec until the
##               light dies. Draws stack across creatures. Silent.
##   WANDERING — nothing visible → fan rays to the NEAREST wall, walk to it, then hug it with
##               one shoulder (right-hand rule) until a light comes into view.
##
## STATES DECIDE A BEARING; `_steer()` DRIVES THE BODY. Every moving state answers one question —
## "which way do I want to go?" — and returns a direction. `_steer` is the only function that writes
## `_heading` or calls `move_and_slide()`, and it imposes two facts about a body of this size that
## no state gets a say in: it cannot pivot faster than `max_turn_rate`, and it loses most of its
## speed while pointing away from where it wants to be.
##
## THIS IS WHERE "ALIVE" COMES FROM, and it is worth saying that it is not a behaviour. A creature
## that changes target now slows to a crawl, swings around over about a second, and accelerates
## away — which reads as an animal reconsidering. There is no hesitating state, no decision timer and
## no new number about indecision: it is a rate limit and a cosine. The same trick as the hunger
## envelope in `creature_audio.gd`, where a continuous feel is produced downstream of an unchanged
## discrete signal rather than by adding simulation state upstream. Under the three-state law
## (CLAUDE.md) that distinction is the whole game — a fourth state is forbidden, an inertial body
## is free.
##
## IT HOLDS ITS CHOICE. `_perceive()` favours the light the creature is already walking to
## (`target_stickiness`) so a rival must be clearly better, not merely nearer by a centimetre. This
## is NOT the target memory rejected in DECISIONS.md: there is no per-lamp record, no timer and
## nothing retained about a lamp out of view — the favoured target must still pass the same
## visibility test as everything else, every scan, or it is dropped like any other.
##
## PERCEPTION IS THREE SEPARATE QUESTIONS, and collapsing them into one is exactly what let a
## creature drink a lamp through a solid ceiling:
##
##   1. Is this lamp a candidate?  Distance only, in 3D: `sense_radius + current_reach()`. Two
##      SPHERES — the creature reaches out, the lamp glows out, and they must overlap. Cheap, and
##      for most lamps on a floor it is the only test that ever runs.
##   2. Can I see light from it?   Either the bulb is in view, OR I can see a SURFACE this lamp
##      genuinely illuminates. Glow on a wall counts; the bulb is not required. That is what makes
##      «гнездо видно раньше, чем достижимо» work, and it is what drives SEEKING.
##   3. Can I drink it?            Strictly the lamp BODY on a clear line (`_lamp_reachable`).
##      Seeing spill is not permission to drink through whatever made it spill.
##
## Question 2 rests on ONE primitive, `_is_lit()`: a point is lit when it lies inside the lamp's
## reach AND the ray FROM THE LAMP to it is clear. Everything else below is sampling strategy
## feeding that single question. The consequence deserves saying out loud, because it is what makes
## `spill_rays` safe to turn up or down without re-deriving anything: every candidate point must
## pass `_is_lit()`, so sampling density moves FALSE NEGATIVES only. More rays let a creature find
## more real light; no number of rays can ever let it see light through a ceiling.
##
## Perception is throttled to a jittered interval so a crowd of creatures stays cheap. Every
## ray hits the WORLD layer only — never creatures or the player — which is how sight stays
## honest without the creature ever referencing the player.
##
## FEELERS ARE MEASURED FROM THE SKIN, NOT THE CENTRE. Every `_probe` length below is a
## CLEARANCE — how far past its own hide the creature reaches — and `_probe` adds the body
## radius itself, read from the collision shape at `_ready`. This is not a detail: a ray is cast
## from `global_position`, which is the middle of the capsule, while the body stops against a
## wall a full radius earlier. Write the lengths as absolutes and the moment anyone resizes the
## capsule every feeler ends up buried inside the creature's own flesh, reporting clear ground
## in all directions while the body grinds into a corner. Tie them to the shape and resizing the
## creature stays a modelling decision instead of silently deleting its ability to see walls.

## Turned toward a light source. A DISCRETE MOMENT, not a change in hunger — which is exactly why
## it is a signal and not a value someone polls. Fires when this creature acquires a target it did
## not have last frame: from nothing, or from a different light. Holding the same target is not a
## turn and stays silent.
##
## Note what this does NOT report: seeing the player, being alerted, losing interest. There is no
## such state to report. This announces a change of light target and nothing else.
signal light_sighted

enum State { SEEKING, DRINKING, WANDERING }

const WORLD_MASK := 1   ## rays test only level geometry (layer 1); creatures/player live elsewhere

## Grazing tolerance on the lamp-side ray in `_is_lit()`. NOT a design knob and deliberately not an
## @export — it exists because a ray aimed at a point ON a surface is a degenerate query. The engine
## reports a hit at essentially the full ray length, and floating-point error decides whether that
## reads as "arrived" or "blocked". Renderers call the same fudge SHADOW BIAS and every one of them
## has it, for the same reason: a shadow ray fired at a surface would otherwise shadow that surface
## with itself, producing the speckle known as shadow acne. Ten centimetres is far below any wall
## thickness in this project, so it cannot let light leak through geometry.
const SHADOW_BIAS := 0.1

## π(3 − √5) ≈ 137.5° — the golden angle, used by `_look_around()`. Written out as a literal
## because a GDScript `const` may not call a function, so `PI * (3.0 - sqrt(5.0))` will not compile.
const GOLDEN_ANGLE := 2.399963229728653

@export var move_speed := 5.0        ## horizontal speed (m/s)
@export var move_speed_in_darkness := 2.0 ## horizontal speed in the dark
@export var stop_distance := 1.0     ## how close counts as arrived / within drinking range
@export var sense_radius := 15.0      ## S: how far the creature reaches for glow — added to a lamp's own reach
@export var drink_rate := 0.5        ## d: energy/sec pulled from a light (keep d > lamp regen r)
@export var peek_offset := 1.5       ## lateral offset of the two extra bulb rays, so glow past a column NEAR THE LAMP still counts
@export var spill_rays := 24         ## bearings sampled for LIT SURFACES when the bulb itself is hidden (see _look_around)
@export var mount_slack := 0.4       ## how deep a lamp may sit inside its mounting before the drink ray calls it blocked
@export var rescan_min := 0.2        ## min gap between perception scans (never a constant)
@export var rescan_max := 0.5        ## max gap
@export var follow_right := true     ## wall-follow shoulder side — the designer's routing knob
@export var turn_speed := 3.0        ## wall-follow steering rate — NOT an angular limit, see max_turn_rate

## HOW FAST THE BODY MAY SWING ITS HEADING, rad/s. A hard cap applied in `_steer()` to every moving
## state, which is what makes it a fact about the BODY rather than a special case inside seeking.
##
## Do not confuse it with `turn_speed` above. That one is the wall-follower's blend factor: it says
## how hard to lean the heading off the wall each frame, and it has no idea what an angle is. This
## one is a ceiling on the resulting rotation, in real radians per second. Both survive because they
## answer different questions — "which way should I want to go?" and "how fast am I allowed to
## actually get there?" — and collapsing them would put wall-following geometry inside a physical
## limit of the creature.
##
## 3.0 is chosen, not guessed, so that WANDERING comes out of this change unchanged. The wall-follow
## blend produces a new heading `_heading - shoulder * turn_speed * delta`; since `shoulder` is a
## unit vector perpendicular to `_heading`, that triangle's angle is `atan(turn_speed * delta)`,
## which for a frame-sized `delta` is `turn_speed * delta` to three decimals. So the follower's
## effective rate ALREADY IS `turn_speed` rad/s, and setting the cap to the same number means it
## never binds there. This pass then changes exactly one behaviour instead of two. Lower it
## afterwards to make the creature feel heavier — that is the tuning knob.
@export var max_turn_rate := 3.0

## Speed multiplier when the body is pointing 90° or more away from where it wants to go.
##
## THIS IS THE WHOLE "HESITATION", and it is worth being clear that it is not a decision the creature
## makes. Speed is scaled by how well the heading already agrees with the desired bearing, so a
## reversal costs the creature its momentum: it slows to a crawl, pivots, and accelerates away as it
## comes back around. That reads as an animal changing its mind, and it is two lines of arithmetic
## with no fourth state anywhere near it (CLAUDE.md: exactly three states).
##
## Not zero, deliberately. A creature that stops dead reads as a hung script, and a full stop also
## means `move_and_slide()` stops resolving it out of any geometry it is overlapping.
@export var turn_slowdown := 0.25

## How much the light it is ALREADY walking to is favoured over a rival, as a multiplier on its
## distance when re-choosing. 1.0 = no preference (the old always-nearest behaviour); 0.6 = a rival
## must be nearer than 60% of the current target's distance to win it over.
##
## Why a ratio and not a fixed margin in metres: the question "is this new light meaningfully better
## than the one I am walking to?" scales with how far away the current one is. A rival two metres
## nearer is decisive when the target is three metres off and noise when it is twenty.
@export var target_stickiness := 0.6
@export var probe_ahead := 1.5       ## forward feeler CLEARANCE past the hide (wall-follow + seek block test)
@export var probe_side := 1.2        ## wall-follow shoulder feeler CLEARANCE past the hide
@export var avoid_angle := deg_to_rad(35.0) ## seek corner-clearance feeler spread from the desired direction
@export var avoid_probe := 2.0       ## seek corner-clearance feeler CLEARANCE past the hide
@export var wander_rays := 16        ## rays cast to find the nearest wall on entering WANDERING
@export var wander_scan := 20.0      ## how far those rays reach

var _state := State.WANDERING
var _prev_state := State.WANDERING
var _target: Node3D = null
var _prev_target: Node3D = null      ## last frame's target, so a CHANGE can be detected and announced
var _heading := Vector3.FORWARD      ## unit, horizontal; the direction the BODY currently points
var _wander_bearing := Vector3.FORWARD ## unit, horizontal; the wall WANDERING is crossing the floor toward
var _engaged := false                ## true once wall-following has actually met a wall
var _rescan_timer := 0.0
var _body_radius := 0.0              ## horizontal half-width of the collision shape; every feeler starts past it
var _spill_points := PackedVector3Array()  ## surfaces this creature can see right now; refilled by _look_around()
var _looked := false                 ## has the fan been cast this scan? (memoisation — see _light_visible)

# ─────────────────────────────────────────────────────────────────────────────────────────────
# DEBUG TRACE — the creature's black-box recorder. Scaffolding, and it changes no behaviour.
#
# Perception here is a tree of cheap tests with early exits: between 3 and ~120 rays per scan,
# each answering a different question, most of them never cast because an earlier one succeeded.
# None of that is visible from outside, and NONE OF IT CAN BE RECONSTRUCTED BY AN OBSERVER — a
# debug node that re-derived the rays would be a second implementation of the light rules, free
# to disagree with this one. A disagreeing debugger is worse than none: you would be reading a
# picture of a creature that does not exist.
#
# So the creature records what it ACTUALLY did, and something else draws the recording. The
# recorder writes only; nothing in the brain ever reads `_trace`, and removing every line of it
# would leave behaviour bit-identical.
#
# WHY `static`, and this is not a singleton by the back door. It is one boolean shared by the
# script rather than by any instance, so `dev/debug_view.gd` flips it once and every creature that
# exists — or is ever built from this scene — obeys. The alternative, walking the "creatures"
# group and setting a flag per node, would miss anything spawned later and, more usefully, would
# be reset by `reload_current_scene()`. A static survives the restart, so `F4` and dying keep the
# view you had switched on. Note the direction of knowledge is still one-way: the debug node knows
# this script exists; this script knows nothing about the debug node, the player, or the viewer.
static var debug_trace := false

## Rays cast during the LAST COMPLETED SCAN, cleared at the top of `_perceive()`. That lifetime is
## deliberate and it is what makes the display readable: a scan fires every `rescan_min..rescan_max`
## seconds, so the picture holds for a fifth of a second instead of strobing per frame.
var _trace: Array[Dictionary] = []

## Every member of "lights" this creature considered last scan and whether it cleared the distance
## gate. Separate from `_trace` because these are not rays — a candidate rejected on distance costs
## nothing and is exactly the case you need to see when a creature ignores a lamp you expected it
## to notice.
var _gate: Array[Dictionary] = []

## The `_lamp_reachable()` ray. A SINGLE SLOT, not an entry in `_trace`, and the reason is a bug
## waiting to happen: that ray is cast from `_arrived()` EVERY FRAME while a target is held, not
## once per scan. Appending it to an array cleared only on rescan would grow it without bound
## between scans.
var _reach_ray: Dictionary = {}

func _ready() -> void:
	_body_radius = _measure_body_radius()

	# Findable by role, not by path — the same mechanism `world/lamp.gd` uses for "lights"/"lamps"
	# and `world/exit.gd` for "exits". Nothing in the brain reads this group; it exists so an
	# observer can enumerate creatures without a hardcoded node path into a floor's layout.
	add_to_group("creatures")

	# Seed the wander heading from the creature's editor facing, so its initial groping
	# direction is a design choice. Fall back to FORWARD if it points straight up/down.
	_heading = _flat(-global_transform.basis.z)
	if _heading.length() < 0.01:
		_heading = Vector3.FORWARD
	_heading = _heading.normalized()
	# Both, and this is not belt-and-braces. A creature starts in WANDERING with `_prev_state`
	# already WANDERING, so the transition block in `_physics_process` never runs on the first
	# frame and never gets the chance to fill `_wander_bearing`. Left at its declared default the
	# creature would ignore the rotation it was placed with and grope off toward −Z instead.
	_wander_bearing = _heading

func _physics_process(delta: float) -> void:
	# Drop a target the instant it dies (dead lamps leave "lights") and re-scan now.
	if _target != null and not _is_live(_target):
		_target = null
		_rescan_timer = 0.0

	_rescan_timer -= delta
	if _rescan_timer <= 0.0:
		_target = _perceive()
		_rescan_timer = randf_range(rescan_min, rescan_max)

	# Announce a turn toward light, before the state machine runs. `is_instance_valid` is checked
	# FIRST and the `or` short-circuits, which matters: a Svetovik frees its lamp when drained, so
	# `_prev_target` can be a reference to an object that no longer exists, and comparing against a
	# freed object is an error in a debug build. Asking "is it still alive?" first sidesteps it.
	if not is_instance_valid(_prev_target) or _target != _prev_target:
		if _target != null:
			light_sighted.emit()
	_prev_target = _target

	if _target == null:
		_state = State.WANDERING
	elif _arrived(_target):
		_state = State.DRINKING
	else:
		_state = State.SEEKING

	# On the transition INTO wandering, aim at the nearest wall and drop any prior hug. Note it is
	# `_wander_bearing` that gets the new direction and not `_heading`: this is the moment a lamp
	# dies under a creature that was walking to it, and writing `_heading` here was the second place
	# the creature visibly teleported its facing — it would be crossing the room and flip to face a
	# wall in one frame. Now the wall is a bearing it turns toward like any other.
	if _state == State.WANDERING and _prev_state != State.WANDERING:
		_engaged = false
		_wander_bearing = _nearest_wall_dir()

	# EACH STATE DECIDES A BEARING; `_steer` DRIVES THE BODY. The split is the point: a state answers
	# "which way do I want to go?" and nothing else, so no state can teleport the creature's facing
	# by writing `_heading` itself. Drinking is not in the split because it does not move at all.
	match _state:
		State.DRINKING:
			_engaged = false
			velocity = Vector3.ZERO
			move_and_slide()
			_target.call("drink", drink_rate)   # duck-typed: every "lights" member is a lamp
		State.SEEKING:
			_steer(_seek_dir(), move_speed, delta)
		State.WANDERING:
			# Groping in the dark — slower than a lit approach, before the turn penalty applies.
			_steer(_wall_follow_dir(delta), move_speed_in_darkness, delta)

	_prev_state = _state

## Point the body at `desired` — as fast as a body of this size is allowed to turn, and no faster —
## and move it. THE ONLY WRITER OF `_heading` while the creature is moving, and the only caller of
## `move_and_slide()` outside drinking. Both of those are the load-bearing part: the instant snap
## this replaced existed because `_seek` assigned `_heading` outright, and any future state that
## does the same will bring the snap straight back.
##
## `signed_angle_to(to, axis)` gives the rotation about `axis` that takes this vector to `to`, WITH A
## SIGN — negative one way, positive the other. Plain `angle_to` returns an unsigned magnitude, which
## would tell us how far to turn but not which way; clamping a signed value is what turns "rotate all
## the way there" into "rotate at most this much of the way there, in the correct direction".
##
## The rotation axis is UP because headings here are flat by construction (`_flat`), so this is yaw
## and only yaw. That is not the dimension-agnostic invariant being quietly broken: wall-following
## still resolves against real collision geometry in any orientation, and this clamp is about how
## quickly the creature may pivot, not about which surfaces exist.
func _steer(desired: Vector3, base_speed: float, delta: float) -> void:
	desired = _flat(desired)
	if desired.length() < 0.001:
		# Degenerate bearing. It happens for real: a creature standing directly under a ceiling lamp
		# it cannot reach stays SEEKING (`_arrived` refuses on the blocked line) while the FLAT vector
		# to that lamp is ~zero.
		#
		# Godot is not the hazard here — `Vector3::normalized()` returns (0,0,0) for a zero-length
		# vector rather than NaN (`core/math/vector3.h:558`), so nothing corrupts. The hazard is that
		# every number below would then be derived from a direction that does not exist: the angle to
		# it is meaningless and the alignment dot is 0, so the creature would crawl at `turn_slowdown`
		# forever, facing nowhere in particular. Holding the heading we already have is the answer
		# that keeps it moving and readable.
		desired = _heading
	desired = desired.normalized()

	var offset := _heading.signed_angle_to(desired, Vector3.UP)
	var step := clampf(offset, -max_turn_rate * delta, max_turn_rate * delta)
	_heading = _heading.rotated(Vector3.UP, step).normalized()

	# Off-bearing costs speed. The dot product of two unit vectors is the cosine of the angle between
	# them: 1 facing the target, 0 at a right angle, −1 pointing away. Flooring it at 0 means
	# everything past 90° crawls at the same `turn_slowdown` rather than the reversal being scaled
	# further into a stop — a creature swinging 180° and one swinging 100° are both "turning around",
	# and the player has no way to read a difference between them anyway.
	var alignment := maxf(_heading.dot(desired), 0.0)
	velocity = _heading * base_speed * lerpf(turn_slowdown, 1.0, alignment)
	move_and_slide()

## QUESTION 1 + dispatch: the nearest live light this creature can see light from, else null.
##
## Distance is measured in FULL 3D, not flattened. The flat version was a quiet lie — a lamp nine
## metres straight overhead measured as zero metres away and sailed through the gate, which is how a
## lamp above the ceiling became a candidate at all. `sense_radius + current_reach()` is a pair of
## spheres now, and the arithmetic finally means what `DESIGN.md` says it means.
##
## THE LIGHT IT IS ALREADY WALKING TO GETS A DISCOUNT (`target_stickiness`), and that one multiplier
## is the entire difference between a creature that holds a decision and one that recomputes its life
## from scratch four times a second. Without it a lamp relighting behind a creature wins on a
## centimetre and the creature reverses; with it, a rival has to be genuinely better.
##
## Two properties make this safe to say is not the target memory rejected in DECISIONS.md, and both
## are worth checking against any future edit here:
##
##   1. COMMITMENT NEVER SURVIVES LOSS OF SIGHT. The discount only reorders the list. The favoured
##      lamp still has to pass `_light_visible()` in the loop below, every scan, exactly like every
##      other candidate — and if it fails, execution falls straight through to the next one. There
##      is no branch anywhere that returns a target because it used to be the target.
##   2. NOTHING IS REMEMBERED ABOUT A LAMP THE CREATURE CANNOT SEE. No per-lamp record, no blacklist,
##      no timer. A lamp outside `sense_radius + reach` never even enters this list. What was
##      rejected was a record that OUTLIVES perception, because that is the seed of «заметил / ищет /
##      забыл»; a preference among things currently in view is not one.
func _perceive() -> Node3D:
	# A scan is the unit of the recording: everything below belongs to THIS scan and replaces the
	# last one wholesale. Guarded rather than cleared unconditionally so that with the trace off the
	# arrays stay empty and cost nothing at all.
	if debug_trace:
		_trace.clear()
		_gate.clear()

	var seen: Array = []
	for l in get_tree().get_nodes_in_group("lights"):
		if l is Node3D:
			var reach: float = l.call("current_reach") if l.has_method("current_reach") else 0.0
			var d: float = l.global_position.distance_to(global_position)
			# Recorded BEFORE the gate, so rejects are recorded too — a lamp that never became a
			# candidate is the single most common reason a creature "ignores" a light, and it leaves
			# no other trace anywhere because it costs not one ray.
			if debug_trace:
				_gate.append({"lamp": l, "distance": d, "reach": reach, "passed": d <= sense_radius + reach})
			if d <= sense_radius + reach:
				# `cost` is a SORT KEY ONLY and deliberately not stored anywhere a later reader could
				# mistake it for a distance — `_light_visible` below takes entries 1 and 2, and
				# `_arrived` measures the real thing itself.
				#
				# Comparing against `_target` is safe here only because `_physics_process` drops a
				# non-`_is_live` target BEFORE it calls this function. That ordering is load-bearing:
				# a Svetovik frees its lamp when drained, and `==` against a freed object is an error
				# in a debug build. Move this call above that guard and it breaks at the worst moment.
				var cost := d
				if l == _target:
					cost *= target_stickiness
				seen.append([cost, l, reach])
	if seen.is_empty():
		return null   # nothing near enough to be worth a single ray, let alone the fan

	# Cheapest first, so the loop below early-exits on the best lamp that is actually visible. Note
	# what the discount costs in rays: nothing. The favoured target simply sits earlier in the same
	# ordering, and the same early exit fires.
	seen.sort_custom(func(a, b): return a[0] < b[0])

	# The fan is per-POSITION, not per-lamp, so it is invalidated once here and rebuilt at most once
	# per scan no matter how many lamps end up asking for it.
	_looked = false
	for entry in seen:
		if _light_visible(entry[1]):
			return entry[1]
	return null

## QUESTION 2, the primitive everything else is built from: does this lamp ACTUALLY illuminate
## `point`? Two conditions, and the code this replaces only ever checked the first.
##
## The old test asked "did my ray get inside the lamp's glow sphere before it hit something?" and
## treated anything past that crossing as already lit. That discards every occluder standing INSIDE
## the sphere — which a ceiling slab under a ceiling-mounted lamp always is. Worked example from
## level_1: creature at y=2.25, lamp at y=11.35 with reach 7.64, ceiling underside at y=5.678. The
## ray hit the ceiling 3.84 m out; the sphere crossing was at 2.55 m; 3.84 > 2.55, so the slab was
## thrown away and the creature "saw" a lamp on the other side of a floor.
##
## The missing question is the one a renderer asks for every shadow: can the LIGHT get here? So the
## second leg is fired from the lamp, not from the creature. Note it is not symmetric with the first
## — this ray is what makes the whole model sound, because every path into "I see light" runs
## through it. That is the guarantee: no sampling change can produce sight through solid geometry.
func _is_lit(point: Vector3, lamp: Node3D) -> bool:
	# THE SHAPE QUESTION BELONGS TO THE LAMP. A creature that computed this itself would have to
	# know what a rectangle is, and then what a cone is, and then it would need a branch per light
	# type — the fork this project has been deleting rather than growing.
	if not lamp.call("lights_point", point):
		# Failed the SHAPE question: this point is outside the lamp's throw or behind its emitter.
		# No ray was cast, and telling that apart from "shadowed" is the whole value of recording it.
		if debug_trace:
			_trace.append({"kind": "point", "at": point, "verdict": "outside", "lamp": lamp})
		return false
	# THE OCCLUSION QUESTION BELONGS HERE, because the exclusion list is ours. Fired from the point
	# on the emitting SURFACE nearest the target, not from the lamp's origin: for a 3 m tube those
	# are different places, and a column that hides the midpoint need not hide the near end.
	var from: Vector3 = lamp.call("emitter_point_toward", point)
	var to_spot := from.distance_to(point)
	var params := PhysicsRayQueryParameters3D.create(from, point, WORLD_MASK, [get_rid()])
	var shadow := get_world_3d().direct_space_state.intersect_ray(params)
	# Collapsed from two early returns into one value SO THAT IT CAN BE RECORDED. The logic is
	# unchanged — clear ray, or a hit no nearer than the point itself minus the bias.
	var lit := shadow.is_empty() or from.distance_to(shadow.position) >= to_spot - SHADOW_BIAS

	# The emitter-side leg. This is the ray with no other way of being seen: it does not start at
	# the creature, it starts at the lamp, and it is the one that makes sight through solid
	# geometry impossible. A creature that "should" see a lamp and does not is nearly always losing
	# it here.
	if debug_trace:
		_trace.append({"kind": "shadow", "from": from, "to": point, "blocked": not lit, "lamp": lamp})
		_trace.append({"kind": "point", "at": point, "verdict": "lit" if lit else "shadowed", "lamp": lamp})
	return lit

## Look around and remember every surface within reach of the eye. Lamp-independent on purpose:
## what a creature can SEE depends only on where it stands, so this is cast once and every candidate
## lamp is then asked "do you light any of these?".
##
## WHY A FAN AT ALL, when there are already three rays aimed at the bulb. Those three spread
## laterally AT THE LAMP, so at an occluder `c` metres away their spread is only
## `peek_offset * c / distance` — with `peek_offset = 1.5` and a lamp ten metres off, a column two
## metres away gets a 0.3 m spread. An occluder near the OBSERVER therefore blocks all three
## regardless of how thin it is, and that case has a name in the design docs: «заводь», the shadow
## pocket behind a column. Aiming at the lamp can never answer "is anything around me lit?" — only
## looking around can.
##
## WHY A SPHERE AND NOT A RING. `_nearest_wall_dir()` below fans a flat circle, because walls are
## what it wants and walls are vertical. Light is not: in a room with hanging lamps the CEILING is
## usually the brightest surface a creature can see, and a flat fan at body height never touches it.
## A sphere is also the honest reading of "creature navigation stays dimension-agnostic" — no axis
## gets privileged.
##
## HOW THE SPHERE IS SAMPLED. Marching latitude and longitude in a nested loop is the obvious way
## and it bunches samples at the poles, wasting most of them. Instead: spread `y` evenly from +1 to
## −1 (which distributes points evenly by AREA on a sphere — Archimedes' theorem, the reason a globe
## and its enclosing cylinder have the same surface area band for band), and step the angle around
## the axis by the golden angle each time. Because π(3−√5) is irrational, successive turns never
## line up into spokes; the points spiral outward and stay evenly spaced at any count. Sunflower
## seeds pack their heads the same way, and the trick is usually filed under that name.
func _look_around() -> void:
	_spill_points.clear()
	var space := get_world_3d().direct_space_state
	for i in spill_rays:
		var y := 1.0 - 2.0 * (float(i) + 0.5) / float(spill_rays)
		var ring := sqrt(maxf(0.0, 1.0 - y * y))   # radius of the circle of latitude at height y
		var theta := GOLDEN_ANGLE * float(i)
		var dir := Vector3(cos(theta) * ring, y, sin(theta) * ring)
		# The fan reaches exactly `sense_radius` — no new knob, and the principled length: that
		# number already means "how far this creature reaches for glow", and now it means it
		# literally. A lit surface beyond it is out of range by definition.
		var reach_to := global_position + dir * sense_radius
		var params := PhysicsRayQueryParameters3D.create(
			global_position, reach_to, WORLD_MASK, [get_rid()])
		var hit := space.intersect_ray(params)
		if not hit.is_empty():
			_spill_points.append(hit.position)
			if debug_trace:
				_trace.append({"kind": "spill", "from": global_position, "to": hit.position, "blocked": true})
		# A fan ray that hits NOTHING contributes no candidate point — it is a bearing into open
		# space. Recorded anyway, because a fan that mostly misses is the readable symptom of a
		# creature standing in a room too large for its `sense_radius`.
		elif debug_trace:
			_trace.append({"kind": "spill", "from": global_position, "to": reach_to, "blocked": false})

## Parked at a light and feeding. Asked by the audio component, which turns it into a continuous
## hungry↔fed value of its own; the creature keeps no hunger number, so nothing here can drift into
## being a fourth state. Read-only: hunger is not a thing this node has, it is a thing the sound has.
func is_drinking() -> bool:
	return _state == State.DRINKING

## Everything an observer needs to draw what this creature just did. READ-ONLY and side-effect free:
## it starts nothing, clears nothing, and casts no ray. Calling it a hundred times a second changes
## the creature's behaviour not at all — which is the property that makes it safe for a debug view
## and would be lost the moment it triggered a scan "so the display is fresh".
##
## Note the shape of the dependency, because it is the same one as `is_drinking()` and it matters:
## the creature ANSWERS questions, it does not ask any. Nothing here takes an argument, nothing here
## looks up who is calling, and there is no reference to the player, the camera or the debug node on
## either side of the call. The observer decides what to do with the answer.
##
## The arrays are handed over by reference rather than duplicated. That is deliberate: the reader is
## a debug view drawing this frame, and a copy of ~120 dictionaries per creature per frame would be
## real cost for no benefit. The contract is simply that the reader does not write to them.
func debug_snapshot() -> Dictionary:
	return {
		"state": State.keys()[_state],
		"target": _target,
		"position": global_position,
		"heading": _heading,
		"sense_radius": sense_radius,
		"stop_distance": stop_distance,
		"trace": _trace,
		"gate": _gate,
		"reach_ray": _reach_ray,
	}

func _is_live(l: Node) -> bool:
	return is_instance_valid(l) and l.is_in_group("lights")

## QUESTION 3: close enough to drink, AND allowed to. Normally within `stop_distance`; but a light
## stuck on a wall or in a corner can't be reached that closely — the body meets the wall first. So
## once we're near AND the way toward it is physically blocked (can't advance), park here instead of
## grinding. `stop_distance` stays an honest centre-to-lamp distance — it is about the lamp, not
## about clearance, and a lamp has no collider to stop the body. The fallback gate, though, has to
## match how far `_probe` now actually reaches (hide + clearance); left at the bare `probe_ahead` it
## would refuse to park at exactly the wall-mounted lamps it exists for.
##
## TWO DIFFERENT BLOCKING QUESTIONS LIVE IN THIS FUNCTION and neither replaces the other:
##   `_probe`            — BODY CLEARANCE. Short, horizontal, "can I still advance?". Being blocked
##                         here is what PERMITS parking at a wall-mounted lamp.
##   `_lamp_reachable`   — LINE OF SIGHT. Full length, 3D, "is the lamp on my side of the geometry?".
##                         Being blocked here FORBIDS drinking.
## They point in opposite directions, which is why they read as contradictory and are not. Wall
## lamp: body blocked (park) but line clear (drink) → both satisfied. Ceiling lamp above a slab:
## line blocked → refused no matter how close the body gets.
##
## Distance stays flat. Lamps hang from ceilings and creatures walk the floor, so a creature drinks
## a lamp four metres above its head by standing under it; measuring that in 3D would make
## ceiling-mounted lamps undrinkable. Height is the sight test's job, not the arrival test's.
func _arrived(lamp: Node3D) -> bool:
	if not _lamp_reachable(lamp):
		return false
	# THIS IS WHY SEVERAL BODIES FIT ALONG A TUBE. Arrival is measured to the nearest point on the
	# emitting surface, so a creature parks where it meets the fixture rather than converging on its
	# midpoint. A 3 m tube therefore has room for several drinkers, and «скучивание летально по
	# арифметике» reaches its sharpest form: the fixture that gathers the most mouths is also the one
	# with the shallowest well relative to its length.
	var target: Vector3 = lamp.call("emitter_point_toward", global_position)
	var to_target := _flat(target - global_position)
	var dist := to_target.length()
	if dist <= stop_distance:
		return true
	var blocked_within := stop_distance + _body_radius + probe_ahead
	return dist <= blocked_within and _probe(to_target.normalized(), probe_ahead)

## Is the lamp body on this creature's side of the world, or behind something? Seeing spill is
## enough to walk toward a lamp; it is not permission to drink through whatever cast the shadow.
##
## `mount_slack` is load-bearing, not a nicety. A wall-mounted lamp sits ON the wall face, so the
## ray's endpoint lies exactly on a collider and the engine reports a hit at essentially the full
## ray length. A bare "any hit → refuse" would therefore make every wall lamp in the project
## permanently undrinkable. The slack is the physical depth a fixture may be recessed into its
## mounting, which is why it is an @export the level author can raise for a deeper alcove.
##
## Evaluated every frame through `_arrived`, so this also covers a Svetovik that rolls out of reach
## mid-drink rather than only checking once on arrival.
func _lamp_reachable(lamp: Node3D) -> bool:
	# To the nearest point on the emitting surface, so a creature beside one end of a tube is not
	# refused because the midpoint is behind a column.
	var target: Vector3 = lamp.call("emitter_point_toward", global_position)
	var params := PhysicsRayQueryParameters3D.create(global_position, target, WORLD_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	# One value rather than two returns, again only so the answer can be recorded with the ray.
	var reachable := hit.is_empty() or global_position.distance_to(hit.position) >= global_position.distance_to(target) - mount_slack
	if debug_trace:
		_reach_ray = {
			"from": global_position,
			"to": target,
			"stopped_at": target if hit.is_empty() else hit.position,
			"reachable": reachable,
			"lamp": lamp,
		}
	return reachable

## QUESTION 2 proper: can this creature see light from this lamp? Cheap test first, fan second.
func _light_visible(lamp: Node3D) -> bool:
	# The bulb itself, plus two lateral peeks that clear a column standing NEAR THE LAMP. This is
	# the common case in an open room and costs one ray, so it runs before anything expensive.
	var lamp_pos: Vector3 = lamp.global_position
	var to_lamp := _flat(lamp_pos - global_position)
	var right := to_lamp.cross(Vector3.UP).normalized() * peek_offset
	# The fourth target is the lamp's OWN answer to "where is my pool?". It costs one ray and it is
	# what makes a small or narrow fixture findable in seconds instead of tens of seconds — the fan
	# below samples the whole sphere, so its odds of landing on a small pool are poor. Note it is
	# still checked like any other bearing: through a clear ray and then `_is_lit`. No shortcut into
	# "visible" is introduced, so the guarantee in DECISIONS.md §Код holds — sampling changes move
	# false negatives only, and no number of rays buys sight through a ceiling.
	var bright: Vector3 = lamp.call("bright_point")
	for target in [lamp_pos, lamp_pos + right, lamp_pos - right, bright]:
		if _ray_reaches_glow(target, lamp):
			return true

	# Bulb hidden. Fall back to "can I see anything this lamp lights?".
	#
	# MEMOISATION (called lazy evaluation, or a cached getter, depending on the language you came
	# from): the fan is expensive and lamp-independent, so it is built on first demand and reused
	# for the rest of the scan. `_perceive()` clears `_looked` once per scan; a creature standing in
	# plain sight of a lamp returns above and never pays for the fan at all — three rays instead of
	# twenty-seven. The mutation inside what reads like a query is the price, and it is why the flag
	# is reset in exactly one place rather than wherever it seemed convenient.
	if not _looked:
		_look_around()
		_looked = true
	for p in _spill_points:
		if _is_lit(p, lamp):
			return true
	return false

## One bearing, both legs. Clear line all the way → the bulb is in view. Blocked → the surface it
## stopped on is the farthest thing this bearing can show the creature, so ask whether that surface
## is lit. The old version assumed it was, purely because it sat inside the glow sphere.
##
## Lamps have no collider, so an unobstructed ray aimed at one simply finds nothing and reports it.
func _ray_reaches_glow(target: Vector3, lamp: Node3D) -> bool:
	var params := PhysicsRayQueryParameters3D.create(global_position, target, WORLD_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		# Nothing in the way at all — the bulb itself is in view. Lamps carry no collider, so "no
		# hit" IS "I can see the fixture".
		if debug_trace:
			_trace.append({"kind": "aim", "from": global_position, "to": target, "blocked": false, "verdict": "bulb", "lamp": lamp})
		return true
	# Hoisted into a variable purely so the verdict can be recorded alongside the ray that produced
	# it; `_is_lit` also records its own entries for the same point, which is what lets you see the
	# two questions answered separately.
	var lit := _is_lit(hit.position, lamp)
	if debug_trace:
		_trace.append({"kind": "aim", "from": global_position, "to": hit.position, "blocked": true, "verdict": "lit" if lit else "dark", "lamp": lamp})
	return lit

## WHERE A SEEKING CREATURE WANTS TO GO — routing the body (not a point) past corners. Straight while
## the way is clear; nudge away from a corner the thin sight ray cleared; hug the wall toward the
## target when a wall crosses the path outright. Stays SEEKING throughout — it still has a target.
##
## Returns a bearing and moves nothing. `_steer` decides how much of that bearing the body may
## actually adopt this frame, which is why a creature no longer reverses in one frame when a nearer
## lamp lights up behind it.
##
## The probes below test the bearing being ASKED FOR, not the direction the body is currently
## travelling, and during a large turn those differ. That is deliberate: the question here is "is the
## route to the target clear?", which is about the route. Whatever the lagging body actually scrapes
## against on the way round is resolved by `move_and_slide()`, which is what it is for.
func _seek_dir() -> Vector3:
	_engaged = false
	# Walk toward the nearest point on the emitter, not its centre — otherwise a creature approaching
	# a long tube from the side aims at its midpoint and slides along it instead of closing.
	var aim: Vector3 = _target.call("emitter_point_toward", global_position)
	var desired := _flat(aim - global_position).normalized()

	if _probe(desired, probe_ahead):
		# A wall crosses the path — take the smallest deviation from the target bearing that is
		# clear, so the body slides along the wall while still angling toward the target. Prefer
		# the designer's shoulder side on ties. Falls through to `desired` if fully boxed in.
		var hand := -1.0 if follow_right else 1.0
		for step in range(1, 5):
			var a := avoid_angle * float(step)
			var near := desired.rotated(Vector3.UP, a * hand)
			var far := desired.rotated(Vector3.UP, -a * hand)
			if not _probe(near, probe_ahead):
				desired = near
				break
			if not _probe(far, probe_ahead):
				desired = far
				break
	else:
		# Clear ahead — steer away from a corner the fat body would clip, else go straight.
		var left_blocked := _probe(desired.rotated(Vector3.UP, avoid_angle), avoid_probe)
		var right_blocked := _probe(desired.rotated(Vector3.UP, -avoid_angle), avoid_probe)
		if left_blocked and not right_blocked:
			desired = desired.rotated(Vector3.UP, -avoid_angle * 0.5)
		elif right_blocked and not left_blocked:
			desired = desired.rotated(Vector3.UP, avoid_angle * 0.5)

	return desired

## WHERE A WANDERING CREATURE WANTS TO GO — forward-until-geometry, then hug the wall with one
## shoulder (right-hand rule). Same arithmetic as before; it now returns the leaned bearing instead
## of writing `_heading` itself, so that `_steer` stays the single writer.
##
## That the lean is expressed as a *bearing offset from the current heading* rather than as an angle
## is why `turn_speed` and `max_turn_rate` are separate knobs: this function leans, `_steer` decides
## whether the body can keep up with the lean. At the shipped defaults it always can (see
## `max_turn_rate`), so wall-following behaves exactly as it did.
##
## Probes are cast along `_heading`, the body's real facing, because they ask what is physically in
## front of this creature right now — unlike the seek probes above, which ask about a route.
func _wall_follow_dir(delta: float) -> Vector3:
	var shoulder := _heading.cross(Vector3.UP)
	if not follow_right:
		shoulder = -shoulder

	var forward_blocked := _probe(_heading, probe_ahead)
	var wall_on_shoulder := _probe(shoulder, probe_side)

	if forward_blocked:
		# Concave corner — turn away from the shoulder to follow the wall around.
		_engaged = true
		return _heading - shoulder * turn_speed * delta
	if wall_on_shoulder:
		# Hugging cleanly — hold the line.
		_engaged = true
		return _heading
	if _engaged:
		# Convex corner — the wall fell away; curve toward the shoulder to keep it.
		return _heading + shoulder * turn_speed * delta
	# Not engaged yet — still crossing open floor toward the wall chosen when this state was
	# entered. Naming that bearing rather than reusing `_heading` is what lets the body turn onto
	# it over several frames instead of being snapped onto it at the transition.
	return _wander_bearing

## Direction to the nearest wall: fan rays around the horizontal circle, return the bearing of
## the closest hit. Falls back to the current heading in an open room (nothing within scan).
func _nearest_wall_dir() -> Vector3:
	var best_dir := _heading
	var best_dist := INF
	for i in wander_rays:
		var ang := TAU * float(i) / float(wander_rays)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var params := PhysicsRayQueryParameters3D.create(
			global_position, global_position + dir * wander_scan, WORLD_MASK, [get_rid()])
		var hit := get_world_3d().direct_space_state.intersect_ray(params)
		if not hit.is_empty():
			var d: float = global_position.distance_to(hit.position)
			if d < best_dist:
				best_dist = d
				best_dir = dir
	return best_dir

## Is there geometry within `clearance` metres of this creature's HIDE, along `dir`?
##
## The ray still starts at `global_position` — the capsule's centre — and simply runs the body
## radius further. Starting it out at the skin instead would read better but breaks in the exact
## case that matters: pressed against a wall, the skin point sits ON the wall surface, and a ray
## beginning on a surface is free to miss it (the engine finds no crossing to report). Casting
## from the centre has no such edge, and any hit inside the body is impossible anyway — solid
## geometry and the capsule cannot occupy the same space.
func _probe(dir: Vector3, clearance: float) -> bool:
	var to := global_position + dir.normalized() * (_body_radius + clearance)
	var params := PhysicsRayQueryParameters3D.create(global_position, to, WORLD_MASK, [get_rid()])
	return not get_world_3d().direct_space_state.intersect_ray(params).is_empty()

## How wide this body actually is, asked of the collision shape rather than written down twice.
##
## Duck-typing again, one rung lower than `has_method`: `"radius" in shape` asks a Resource whether
## it exposes that property at all. Capsule, sphere and cylinder all do and all mean the same thing
## by it, so all three work here without this function naming a single one of them — the same reason
## the light code asks `has_method("current_reach")` instead of demanding a Lamp. A box would not
## answer, and gets the fallback below.
##
## Runs in `_ready`, which fires once the node AND its children are in the tree — so the child
## `CollisionShape3D` is guaranteed to exist and be reachable here, which is not true in `_init`.
func _measure_body_radius() -> float:
	for child in get_children():
		# `as` casts or yields null — never an error — so it doubles as the type test. Needed
		# rather than `is` here because `get_children()` is typed `Node`, and reaching for
		# `global_transform` on a bare Node gives the compiler nothing to infer a type from.
		var col := child as CollisionShape3D
		if col == null or col.shape == null or not ("radius" in col.shape):
			continue
		# Scale counts: a creature scaled up in the level scene has a wider body than its shape
		# resource claims. That resource is shared by every instance, so a per-instance size
		# difference can only live in the transform. Horizontal axes only — feelers are flat.
		var s: Vector3 = col.global_transform.basis.get_scale()
		return float(col.shape.radius) * maxf(s.x, s.z)
	# No round shape to ask. Feelers then measure from the centre, as they used to.
	push_warning("Creature: no CollisionShape3D with a radius; feelers measure from the centre.")
	return 0.0

func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)
