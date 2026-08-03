extends Node

## ==========================================================================================
## THE PLAYER'S EYES — how dark-adapted they currently are, as one number between 0 and 1.
##
## WHAT THIS NODE IS IN GAME TERMS
##   Human night vision is not a setting, it is a chemical state with a time constant. Sit in the
##   dark and rhodopsin rebuilds in your rods over tens of seconds until you can make out shapes by
##   almost nothing. Look at one bright thing and it bleaches in a fraction of a second, and you are
##   blind again for as long as it takes to rebuild.
##
##   That asymmetry is the whole reason this node exists, and it is a GAMEPLAY object, not a visual
##   one. DESIGN.md §Несущие конструкции: «Наказаны и действие, и бездействие. Свет позволяет
##   видеть — и зовёт их.» Adaptation adds a second, delayed price to the first half of that
##   sentence. Taking out a Световик used to cost you exactly one thing — every hungry body in the
##   room turns toward you. Now it also costs your night vision, and the bill arrives several
##   seconds AFTER you throw it away, when you most want to move. That is DESIGN.md §Зазор,
##   «отложенное последствие», attached to the game's main verb for free.
##
## WHERE IT ATTACHES
##   `Vision`, a plain Node under `Player/Camera3D` in entities/player/player.tscn. Under the
##   CAMERA and not under the body on purpose: adaptation is a property of what the eyes are
##   receiving, so it is measured where the eyes are. The camera sits about half a metre above the
##   body origin, and in a game where lamps are read by their pools that difference is real.
##
## ITS SIBLING, `Camera3D/NearField` — read this before touching either.
##   A scriptless `OmniLight3D` at the same place: `omni_range 5`, `light_energy 0.08`, shadows on.
##   That is the signal the shader's rod stage amplifies, and the reason the player can make out
##   three to five metres of unlit room. It carries no script, therefore it never joins the
##   `"lights"` group, therefore creatures cannot perceive it AT ALL — this is DESIGN.md's
##   «инертный свет» (composition rule 9), an existing sanctioned tool rather than a new mechanism.
##
##   It has shadows ON, and that is not decoration: an OmniLight3D without them passes straight
##   through walls, and at five metres that would light the room next door and let the player read
##   geometry through a wall.
##
##   It is deliberately DIMMER THAN AN EMBER (a dead lamp sits at `3.0 * 0.05 = 0.15`; this is
##   `0.08`). Unamplified it is close to invisible, and everything it is worth comes from the rod
##   stage multiplying it by `scotopic_gain` — which the shader gates on the adaptation this node
##   computes. So the near field is NOT free: walk through a lamp pool and you lose it for several
##   seconds along with everything else. Raise `light_energy` far enough and that gate stops
##   mattering, the circle becomes permanent, and the design gives up a safe-option-free darkness
##   for nothing. Tune `scotopic_gain` and `rod_ceiling` first; touch `light_energy` last.
##
##   What this cost, named honestly: DESIGN.md gives the Svetovik's wake phase «видно метра два
##   пола» as its one consolation, and a permanent five-metre circle devalues it. Accepted on
##   Maksim's call — level readability was the larger problem.
##
## WHAT IT TALKS TO
##   Signals out: `adaptation_changed(value)`. Nothing else. We do not call the screen pass, look
##     it up, or know it exists — scenes/main.gd and dev/dev_floor.gd connect this to
##     RetroPost.set_eye_adaptation(). That is the observer pattern kept honest in the direction
##     that matters: a child announces, a parent wires.
##   Signals in: none.
##   Groups queried: "lights" — lit lamps only, exactly the group creature.gd reads.
##
## WHAT IT DELIBERATELY DOES NOT KNOW ABOUT
##   Creatures. Not one reference, in either direction. The invariant that is easy to break by
##   accident here is the other one though — CLAUDE.md, «Свет не пересекает этажи». We get it for
##   free rather than by checking: "lights" only ever contains the current floor's lamps, because
##   scenes/main.gd removes the old floor from the tree BEFORE freeing it, and a node leaves its
##   groups on tree exit. There is no floor test in this file and there must not be one — if a
##   query ever does reach another floor, the bug is in the shell's ordering, not here.
##
##   It also does not know what KIND of light it is standing in. A building lamp, a thrown
##   Световик, one waking in your hand and a Светоед blackout all arrive through the same group and
##   are treated identically. That is why there is no flashlight switch in this file, and why there
##   must not be one: CLAUDE.md's verb set is closed, and a light that only some code recognises is
##   how special cases start.
## ==========================================================================================

## Emitted when adaptation actually moves. 1 = fully night-adapted, 0 = just blinded.
signal adaptation_changed(value: float)

@export_group("Adaptation")
## Rods rebuilding: how much adaptation is regained per second in the dark. Slow on purpose — the
## real curve takes tens of seconds, and 0.3 means a full recovery from total blindness is a bit
## over three seconds, which is the compromise between honesty and a floor that lasts 2-3 minutes.
@export var adapt_dark_speed := 0.3
## Bleaching: how fast adaptation is LOST per second under light. Twenty times faster than it comes
## back, and that ratio is the mechanic. It is also why there is no separate "blind the player now"
## function — walking out of a lamp pool already produces the blindness beat, because the eye
## dropped to nothing while you were standing in the light and now has to climb back.
@export var adapt_light_speed := 6.0
## How much summed illumination counts as "fully lit". Lower = easier to wreck your night vision.
@export var light_saturation := 1.0

@export_group("Sampling")
## Seconds between light queries. The adaptation itself is integrated every frame; only the
## measurement is throttled, because a handful of lamps is cheap but not free and nothing about the
## light graph changes meaningfully inside 100 ms.
@export var scan_interval := 0.1

## Rays test level geometry only (layer 1). Same constant and same reasoning as creature.gd and
## lamp.gd, duplicated rather than shared: a shared constant would be a shared dependency between
## three files that otherwise know nothing about each other.
const WORLD_MASK := 1

## FIRST ENCOUNTER — @onready on `get_parent()`.
## This resolves at _ready() time, when the node is guaranteed to be in the tree and to have a
## parent. Writing `var camera := get_parent()` without @onready would run during construction,
## before the node has been added to anything, and hand back null.
@onready var camera: Camera3D = get_parent()

var _adaptation := 1.0        ## start fully dark-adapted: a floor begins in the dark
var _illumination := 0.0      ## last measurement, held between scans
var _scan_timer := 0.0
## Deliberately impossible as an adaptation value, so the FIRST _process always emits and the
## shader gets a real number instead of keeping its own uniform default.
##
## NODE LIFECYCLE — why this is not done in _ready(), which is the obvious place and is wrong.
## Godot readies depth-first: every child runs _ready() before its parent does. We live inside
## player.tscn, so our _ready() has already returned by the time scenes/main.gd runs its own and
## connects `adaptation_changed` to the screen pass. Anything emitted from here would go to an
## empty signal and vanish silently — the picture would simply never change, with nothing in the
## output to say why. Emitting from the first frame instead puts us safely after every connection
## in the tree, and costs one frame nobody can see.
var _last_sent := -1.0


## _process, not _physics_process, and the distinction matters here.
##
## FIRST ENCOUNTER — the two loops, from the ground up. Godot runs two separate update loops.
## `_physics_process` ticks at a FIXED rate (60 Hz by default) regardless of framerate, and it is
## where anything that must be deterministic and frame-rate independent lives — movement,
## collisions, the creature brain. `_process` runs once per RENDERED frame, at whatever rate the
## machine manages, and it is where anything that only has to look right lives.
##
## Adaptation is a visual quantity feeding a shader that is redrawn per frame, so per-frame is
## exactly right: integrating it on the physics tick would make it step visibly on a machine
## rendering faster than 60 fps. The raycasts below are the one part that would prefer physics
## timing, and they are safe here because `direct_space_state` queries are valid from _process too —
## they read the physics state as of the last tick rather than mutating it.
func _process(delta: float) -> void:
	_scan_timer -= delta
	if _scan_timer <= 0.0:
		_scan_timer = scan_interval
		_illumination = _measure_light(camera.global_position)

	# Where the eye is heading: fully lit means no dark adaptation at all, darkness means all of it.
	var target := 1.0 - clampf(_illumination / light_saturation, 0.0, 1.0)

	# THE ASYMMETRY, in one line. Losing adaptation (target below where we are) is fast; regaining
	# it is slow. Everything the design wants out of this node comes from these two speeds being
	# different, and nothing else in the file has an opinion about blindness.
	var speed := adapt_light_speed if target < _adaptation else adapt_dark_speed

	# move_toward, not lerp. lerp(a, b, speed * delta) is an exponential decay whose rate depends on
	# framerate and which never actually arrives; move_toward walks at a real metres-per-second rate
	# and stops exactly on the target. For a quantity a player is meant to be able to time — "how
	# long until I can see again" — the honest linear ramp is the right one.
	_adaptation = move_toward(_adaptation, target, speed * delta)

	# Emit only on change. At rest this node is silent, so the shader uniform is not rewritten sixty
	# times a second with a number that did not move. is_equal_approx handles float dust.
	if not is_equal_approx(_adaptation, _last_sent):
		_last_sent = _adaptation
		adaptation_changed.emit(_adaptation)


## How much light is actually falling on `p`, summed over every lit lamp on this floor.
##
## Deliberately NOT a physical illuminance calculation. It is a monotone stand-in: 1.0 right at an
## emitter, falling linearly to 0 at the edge of its throw, added across lamps so standing between
## two of them blinds you more than standing near one. Real inverse-square would spend almost the
## whole range near zero and make the effect read as a switch at the lamp itself.
##
## The lamp is asked, never second-guessed. `lights_point()` is world/lamp.gd's own exact answer to
## "do I illuminate this point", including the single-sided test that makes an AreaLight3D light
## only what is in front of it — re-deriving any of that here would be a second light model that
## drifts from the first.
func _measure_light(p: Vector3) -> float:
	var total := 0.0
	var space := camera.get_world_3d().direct_space_state

	for lamp in get_tree().get_nodes_in_group("lights"):
		# Duck-typing over a shared base class, as everywhere in this project: we require the three
		# methods, not the type. A future light source that answers them works here untouched.
		if not lamp.has_method("lights_point"):
			continue
		if not lamp.lights_point(p):
			continue

		var throw: float = lamp.current_throw()
		if throw <= 0.0:
			continue

		# The nearest point on the emitting SURFACE, not the lamp's origin. A three-metre tube lights
		# you from whichever part of it you are standing under, and measuring from its centre would
		# report you as far from a light you are directly beneath.
		var q: Vector3 = lamp.emitter_point_toward(p)

		# Occlusion. lamp.gd's docstring on lights_point() says this explicitly: the lamp answers
		# pure geometry and the CALLER fires the ray, because the exclusion list is the caller's
		# business. Ours is empty — WORLD_MASK hits level geometry only, so the ray passes straight
		# through the player's own body (layer 4) and through creatures (layer 2) without an exclude
		# list at all. That is the same trick creature.gd uses, and it is what lets a creature stand
		# between you and a lamp without casting a shadow it has no business casting.
		var params := PhysicsRayQueryParameters3D.create(q, p, WORLD_MASK)
		if not space.intersect_ray(params).is_empty():
			continue

		total += 1.0 - clampf(q.distance_to(p) / throw, 0.0, 1.0)

	return total


## What the eye is doing right now, for anything that wants to read it — the F3 debug readout, a
## future sound cue. Read-only on purpose: this node owns the value and nothing sets it from
## outside, which is what keeps "the eye is a consequence of the light graph" true.
func adaptation() -> float:
	return _adaptation
