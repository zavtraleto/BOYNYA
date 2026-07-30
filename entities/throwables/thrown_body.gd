extends RigidBody3D
class_name ThrownBody

## Landing physics shared by everything the player throws — Svetovik and a whiffed Svetoed.
##
## Attaches to: nothing directly. It is a BASE SCRIPT: `entities/throwables/svetovik.gd` and
## `entities/throwables/svetoed.gd` say `extends ThrownBody`, so the root RigidBody3D of
## `svetovik.tscn` / `svetoed.tscn` gets this behaviour through them.
##
## What it does, by the surface it hits first:
##   wall     -> grabs, kills its momentum, creeps DOWN for a random few seconds, lets go, falls
##   ceiling  -> hangs for a random spell, then drops
##   floor    -> settles: a short damped roll, then locks in place forever
##
## Signals out: `came_to_rest`, once, when the body has finished moving for good. The Svetovik
## ignores it; the Svetoed uses it to start its self-clear timer.
## Signals in: none. Nothing drives this from outside except the two `_begin_*` calls below.
##
## What it deliberately does NOT know about: creatures, the player, light. It never references
## them and never needs to — see the collision-layer section in `_begin_flight`, which is how
## "a resting mushroom is not an obstacle and not a wall to creature navigation" is enforced by
## construction rather than by a check.
##
## Why one base script instead of duck-typing (CLAUDE.md prefers `has_method()` over inheritance):
## that rule is about how one node TALKS TO another — don't demand a type when a method will do.
## These two nodes don't talk to each other at all; they ARE the same physics, byte for byte.
## Copying it into both files would guarantee the two drift the first time a number gets tuned in
## one and not the other. Recorded as a deliberate narrow exception in docs/DECISIONS.md.

signal came_to_rest   ## fired once, when the body has finished moving for good

## Fired once, at the FIRST surface contact — the impact. Distinct from `came_to_rest`, which can
## arrive seconds later: a mushroom that grabs a wall strikes it immediately and then creeps down
## for a few seconds before it settles. The sound of hitting something belongs to the first moment,
## not the last. `surface` carries which kind it was (the `Surface` enum), so a future wall / floor
## / ceiling split needs no new signal.
signal struck_surface(surface: int)


## The body's life as a state machine. Only the FIRST surface contact classifies: after a wall
## release or a ceiling drop it is ordinary falling until it settles, never a second slide. That
## keeps the outcome predictable and makes an endless slide->fall->slide loop impossible.
##
## OFF is the escape hatch for the Svetoed's homing throw, which drives its own position and must
## not be touched by any of this.
enum Phase { FLYING, SLIDING, HANGING, FALLING, RESTING, OFF }

## What the body is touching this physics frame. NONE and WALL have to be separate values —
## "touching nothing" and "touching something that is neither floor nor ceiling" are opposite
## answers, and collapsing them into a single 0 would make every wall hit read as still airborne.
enum Surface { NONE, FLOOR, CEILING, WALL }

## Collision layers, as named in project.godot: 1 = world, 2 = creatures, 3 = player.
## A layer is a bitmask, so layer 1 is bit 0, i.e. the value 1.
const WORLD_LAYER := 1

# --- gameplay knobs. Every duration is a RANGE, never a constant (CLAUDE.md invariant):
# a fixed 3.0s slide turns dread into arithmetic the player can count out loud.
@export var slide_speed_min := 0.35     ## m/s the body creeps down a wall — a crawl, visibly not a fall
@export var slide_speed_max := 0.7
@export var slide_time_min := 2.0       ## seconds it holds the wall before letting go
@export var slide_time_max := 4.5
@export var hang_time_min := 3.0        ## seconds it hangs from a ceiling. Longer than a slide: height buys reach, and reach is worth waiting for
@export var hang_time_max := 7.0
@export var land_angular_damp := 8.0    ## applied ON CONTACT, never at spawn — see _apply_landing_damping
@export var land_linear_damp := 1.0     ## keep low: damping caps fall speed at roughly 9.8/this, so a big value makes a ceiling drop float down

# --- technical thresholds, NOT gameplay timers. The "time is never a constant" invariant is about
# durations the player experiences and plans around; these two are the numerical test for "has it
# stopped moving yet", the physics equivalent of comparing a float to zero. Randomising them would
# add jitter to a measurement, not tension to a decision.
const REST_SPEED := 0.15   ## m/s below which the body counts as motionless
const REST_HOLD := 0.25    ## seconds it must stay that slow before we lock it

var _phase := Phase.FLYING
var _contact := Surface.NONE   ## what _integrate_forces last saw us touching
var _timer := 0.0          ## counts down the current slide or hang
var _slide_speed := 0.0    ## rolled once per slide, so two throws at the same brick differ
var _still_for := 0.0      ## how long linear_velocity has stayed under REST_SPEED


## Called by the subclass the moment the body is launched. Not `_ready()`: the Svetoed decides
## between a homing throw and an inert one AFTER instancing, and a homing throw must never get
## any of this.
func _begin_flight() -> void:
	# contact_monitor makes the physics server keep this body's contact list for us to read;
	# without it `_integrate_forces` would report zero contacts no matter what we hit.
	# 4 rather than 1 because a sphere landing in a corner touches several surfaces at once, and
	# classifying off whichever single contact the solver happened to report first is a coin flip.
	contact_monitor = true
	max_contacts_reported = 4

	# COLLISION LAYERS vs MASKS — first use in this project, so from the ground up.
	# Every physics body carries two bitmasks. `collision_layer` is "which groups I am IN" — what
	# others can find me by. `collision_mask` is "which groups I LOOK AT". They are separate
	# questions, and mixing them up is the classic Godot bug.
	#
	# Whether two bodies collide is a SYMMETRIC test — either side vouching is enough:
	#     A.layer & B.mask  ||  B.layer & A.mask
	# (verified in the engine source, not assumed:
	#  .godot-source/modules/godot_physics_3d/godot_collision_object_3d.h -> interacts_with)
	#
	# So layer 0 + mask WORLD gives us exactly what a thrown mushroom should be:
	#   - it still collides with level geometry: our mask sees world, and the second half of the
	#     test (world.layer 1 & our mask 1) is true, so the pair is created and it lands normally;
	#   - it is on NO layer, so the creature body (mask = world|creatures) and the player body
	#     cannot see it at all — it can never block, push, or be pushed by them;
	#   - and because line-of-sight rays in creature.gd / player.gd query WORLD_MASK, a mushroom
	#     on no layer is invisible to them too. It can never read as a wall to a creature working
	#     out where the light is. That is the "a light is a light, not an obstacle" rule, enforced
	#     by construction instead of by a special case somewhere in the creature.
	#
	# It also means the body physically cannot touch the player, which is why there is no launch
	# guard here: the old 0.1s `_armed` delay in svetovik.gd existed only to stop a soft toss
	# gluing to the thrower's own capsule, and that is now impossible rather than merely unlikely.
	collision_layer = 0
	collision_mask = WORLD_LAYER


## `_integrate_forces` runs INSIDE the physics solver step, once per physics frame, and hands us
## the live simulation state for this body. It is the only place the frame's contact list — and
## crucially each contact's NORMAL — can be read: `body_entered` tells you THAT you hit something
## but not which way the surface faced, and outside the solver the list no longer exists.
##
## It is used here as a pure SENSOR: it reads, records what we are touching, and changes nothing.
## Every actual mutation — freezing, gravity, damping, velocity — happens in `_physics_process`
## below. The split is deliberate. Flipping a body between frozen and dynamic reconfigures it on
## the physics server, and doing that halfway through the server's own step is asking the solver to
## rebuild the thing it is currently solving. Reading is always safe there; restructuring is not.
##
## The cost is that `_physics_process` may act on a contact recorded up to one physics frame ago.
## At 1/60 s, for a mushroom deciding whether it has landed, that is not a difference anyone can
## see — and correctness does not depend on the ordering either way.
##
## The normal each body receives points AWAY FROM THE OTHER BODY, TOWARD ITSELF — the
## "push me out this way" direction — and the two bodies in a pair get mirrored values, so the
## sign does not depend on which of the two the engine happened to call A.
## (godot_body_pair_3d.cpp: A gets -c.normal, B gets +c.normal.)
##
## From the mushroom's point of view, then:
##   n.y > 0.5   something is holding me up   -> floor
##   n.y < -0.5  something is above me        -> ceiling
##   otherwise                                -> wall
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	_contact = _classify_contacts(state)


## Reduce this frame's contacts to one answer. Floor beats ceiling beats wall: standing on
## something is the strongest fact available, and in a corner it is the one that decides what
## happens next.
func _classify_contacts(state: PhysicsDirectBodyState3D) -> Surface:
	var count := state.get_contact_count()
	if count == 0:
		return Surface.NONE
	var saw_ceiling := false
	for i in count:
		var n := state.get_contact_local_normal(i)
		if n.y > 0.5:
			return Surface.FLOOR
		if n.y < -0.5:
			saw_ceiling = true
	return Surface.CEILING if saw_ceiling else Surface.WALL


## Wall. The body stays DYNAMIC — we only switch gravity off and write a slow downward velocity
## every frame, letting the solver keep resolving contact for us. That is what makes this
## dimension-agnostic (CLAUDE.md invariant, same reasoning as creature wall-following): it hugs
## the wall, rides round a corner, follows a ramp, and stops when it meets the ground, all without
## a single hardcoded axis on our side. The obvious alternative — freeze it kinematic and add to
## `position` each frame — would need its own downward ray to know when to stop and would sink
## straight through anything the ray missed.
func _begin_slide() -> void:
	_phase = Phase.SLIDING
	_slide_speed = randf_range(slide_speed_min, slide_speed_max)
	_timer = randf_range(slide_time_min, slide_time_max)
	gravity_scale = 0.0
	# Kill the throw on the spot. The solver only cancels the component going INTO the wall, so
	# a fast throw arrives still carrying everything sideways and upward along the brick.
	# Grabbing means grabbing.
	linear_velocity = Vector3.DOWN * _slide_speed
	angular_velocity = Vector3.ZERO
	_apply_landing_damping()


## Ceiling. Freezing is the honest description of hanging: no forces, no drift, it is simply held.
## FREEZE_MODE_STATIC parks the body as if it were level geometry; unfreezing later hands it back
## to the simulation with zero velocity, so it drops from rest exactly as it should.
func _begin_hang() -> void:
	_phase = Phase.HANGING
	_timer = randf_range(hang_time_min, hang_time_max)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	_apply_landing_damping()


## Touched down. Not frozen yet — it gets a short damped roll so a hard throw doesn't stop dead in
## the air like a bug. _physics_process watches for it to go quiet and locks it.
func _begin_settle() -> void:
	_phase = Phase.FALLING
	gravity_scale = 1.0
	_still_for = 0.0
	_apply_landing_damping()


## A mushroom is soft: it must not bounce, and it must not roll like a marble. Godot models no
## rolling friction, so surface friction alone will NOT stop a sphere — angular damping is the
## thing that actually kills a roll.
##
## Applied on contact and never at spawn, because both damps act in flight too: set at birth they
## would eat the throw arc and turn a thrown mushroom into a lobbed sponge. They do stay on for the
## drop after a ceiling release, which is why `land_linear_damp` is the one to keep small — linear
## damping is a drag term, so it caps free-fall speed at about `gravity / land_linear_damp`, and a
## large value would turn a ceiling drop into a descent through syrup.
##
## The PhysicsMaterial is built in code rather than saved as a .tres, per CLAUDE.md — a resource
## file earns its keep when 2+ things genuinely share a shape, and this is one line in one place.
func _apply_landing_damping() -> void:
	if physics_material_override == null:
		var mat := PhysicsMaterial.new()
		mat.friction = 1.0
		mat.bounce = 0.0
		physics_material_override = mat
	angular_damp = land_angular_damp
	linear_damp = land_linear_damp


## The driver: everything that CHANGES the body happens here, acting on what `_integrate_forces`
## last observed. One place to read the whole life of a thrown mushroom, top to bottom.
func _physics_process(delta: float) -> void:
	match _phase:
		Phase.FLYING:
			# First touch decides everything, and only the first: after a wall release or a ceiling
			# drop the body is in FALLING, which never re-classifies. No slide->fall->slide loop.
			#
			# That same fact is what makes `struck_surface` a true one-shot needing no guard flag:
			# this branch runs only while the phase is FLYING, and every case below leaves FLYING
			# on the way out. Surface.NONE is the one case that does not — it means we are still
			# in the air, so there is nothing to announce.
			if _contact != Surface.NONE:
				struck_surface.emit(_contact)
			match _contact:
				Surface.FLOOR: _begin_settle()
				Surface.CEILING: _begin_hang()
				Surface.WALL: _begin_slide()
		Phase.SLIDING:
			# The wall met the ground before the slide timer ran out: it has arrived, stop early.
			if _contact == Surface.FLOOR:
				_begin_settle()
				return
			# Rewritten every frame rather than applied once: the solver cancels the component of
			# velocity going into the wall on contact, so a one-shot impulse would die immediately.
			# Zeroing spin too — a mushroom creeping down a wall does not tumble.
			linear_velocity = Vector3.DOWN * _slide_speed
			angular_velocity = Vector3.ZERO
			_timer -= delta
			if _timer <= 0.0:
				_release_wall()
		Phase.HANGING:
			_timer -= delta
			if _timer <= 0.0:
				_release_ceiling()
		Phase.FALLING:
			# Note there is no contact branch here. Once settling, `_check_for_rest` owns the
			# ending, and it works off velocity alone — which is what makes it robust: it does not
			# care whether the body stopped on a floor, a ledge, or wedged against a column.
			# Re-running `_begin_settle` on every floor contact would reset the "how long has it
			# been still" accumulator each frame the body lies on the ground — exactly while it is
			# trying to prove it has stopped — and it would never lock.
			_check_for_rest(delta)


## Let go of the wall: hand gravity back and stop writing velocity. Whatever it was doing at that
## instant is what it carries into the fall.
func _release_wall() -> void:
	_phase = Phase.FALLING
	gravity_scale = 1.0
	_still_for = 0.0


func _release_ceiling() -> void:
	_phase = Phase.FALLING
	freeze = false
	gravity_scale = 1.0
	_still_for = 0.0
	# A frozen body is out of the solver, so `_integrate_forces` has not run since it grabbed the
	# ceiling and `_contact` still reads CEILING. Nothing in FALLING looks at it, but leaving a
	# stale sensor reading behind is how a later phase quietly acts on a fact that expired.
	_contact = Surface.NONE


## "Has it stopped?" needs a HOLD, not a single slow frame: a body changing direction — clipping a
## corner, rocking as it settles — passes through near-zero speed for one frame while still very
## much in motion. Requiring the speed to stay low for REST_HOLD is what tells a genuine stop apart
## from that instant, and it is why the accumulator resets on any fast frame.
func _check_for_rest(delta: float) -> void:
	if linear_velocity.length() > REST_SPEED:
		_still_for = 0.0
		return
	_still_for += delta
	if _still_for >= REST_HOLD:
		_lock_in_place()


## The end state, and the same one the old `_stick()` produced: frozen where it lies, and
## completely colliderless. Both bitmasks go to zero, so from here on no ray, body, or query in the
## game can find it — it is scenery that happens to glow. Frozen as well as colliderless, so it
## stays put regardless of what wanders through it.
func _lock_in_place() -> void:
	_phase = Phase.RESTING
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	collision_layer = 0
	collision_mask = 0
	came_to_rest.emit()
