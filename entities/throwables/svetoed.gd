extends ThrownBody
class_name Svetoed

## Thrown EATER — the opposite of a Svetovik. It never becomes a light. Thrown at a live
## source it locks on, homes straight to it (lamps carry no collider, so there is nothing to
## collide with — the target is picked at throw time and the body flies to it), then "eats":
## drives the well's energy to 0 and holds it there for an unpredictable spell, then releases
## and frees, so the well regenerates and relights in the lamp's hysteresis burst. It suppresses
## regen for free — a present drinker already blocks regen in lamp.gd. A battery Svetovik has no
## regen and self-destructs the instant it hits 0 (its light_died -> queue_free), so eating one
## simply turns it off and destroys it — no special case here.
##
## Thrown with no valid target it is INERT: it lands exactly like a Svetovik — grabs a wall and
## creeps down it, hangs from a ceiling, settles on a floor (all of that is the base script,
## `entities/throwables/thrown_body.gd`) — and then clears itself after a short life, so a whiff
## doesn't litter the floor. It never lights while doing any of it: it is the thing that EATS
## light, it has none to give.
##
## It reuses the lamp's one-way drink() report, so lights stay ignorant of who drains them.

@export var homing_speed := 24.0        ## m/s it flies toward a locked source
@export var arrive_distance := 0.4      ## how close to the source counts as landed
@export var eat_min := 4.0              ## min smother duration (range, never a constant)
@export var eat_max := 9.0              ## max smother duration
@export var inert_life_min := 3.0       ## whiffed throw: min time LYING STILL before it clears itself
@export var inert_life_max := 6.0       ## whiffed throw: max time

const SMOTHER_RATE := 1000.0            ## huge draw: zeroes any well in one frame (instant dim), then holds it dark each frame it's reported

var _target: Node3D = null
var _eating := false
var _eat_timer := 0.0

func get_display_mesh() -> Mesh:
	var mi := get_node_or_null("MeshInstance3D") as MeshInstance3D
	return mi.mesh if mi else null

## Locked onto a source: fly straight to it, no gravity and no physics fight — we drive the
## position ourselves. Colliderless in flight so it never bumps world/creatures (LOS to the
## target was already confirmed clear at throw time).
func home_to(target: Node3D, spawn_transform: Transform3D) -> void:
	global_transform = spawn_transform
	_target = target
	# Switch the inherited landing logic off outright. Zeroing the masks below already means no
	# contact is ever reported to it, so this is belt-and-braces — but a homing body is driven by
	# hand, and "the base happens not to fire" is a weaker guarantee than "the base is off".
	_phase = Phase.OFF
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	gravity_scale = 0.0
	collision_layer = 0
	collision_mask = 0

## No valid target: fly, land like a Svetovik (base script), then clear itself.
##
## The clear timer starts when the body STOPS, not when it leaves the hand — hence the signal
## rather than a timer started here. A Svetoed that hangs from a ceiling for up to 7 seconds would
## otherwise burn its whole 3–6 second life still stuck up there and blink out in mid-air. Waiting
## for rest also guarantees the disappearance always happens on the ground, out of the way.
##
## `came_to_rest.connect(_on_came_to_rest)` is the OBSERVER PATTERN, and Godot's signals are its
## native form: the base script announces "I have stopped" without knowing or caring that anyone is
## listening, and this subclass subscribes. The Svetovik connects nothing to the same signal and
## costs nothing for it. Compare an interface with a `onLanded()` method every subclass must
## implement, or a callback field the base has to null-check — a signal is many-to-none-or-more by
## default, which is exactly the relationship here.
func throw_inert(impulse: Vector3, spawn_transform: Transform3D) -> void:
	global_transform = spawn_transform
	came_to_rest.connect(_on_came_to_rest)
	_begin_flight()
	apply_central_impulse(impulse)

func _on_came_to_rest() -> void:
	var life := randf_range(inert_life_min, inert_life_max)
	get_tree().create_timer(life).timeout.connect(queue_free)

## Overriding a method the base script also defines means OURS REPLACES IT — GDScript does not
## chain the two automatically, so without the `super(delta)` below an inert Svetoed would never
## slide, never let go of a ceiling, and never lock: the base's whole landing driver would simply
## stop being called the moment this file declared a method of the same name. `super(...)` is the
## explicit "and now run the parent's version".
##
## The two paths are mutually exclusive by construction, not by luck: home_to() sets _phase to OFF,
## throw_inert() leaves it at FLYING, and nothing moves a body between those.
func _physics_process(delta: float) -> void:
	if _phase != Phase.OFF:
		super(delta)   # inert throw: the base owns sliding, hanging and settling
		return
	if _eating:
		_eat(delta)
		return
	if _target == null:
		return
	# The source can die mid-flight (a creature drains it first): nothing left to eat.
	if not is_instance_valid(_target):
		queue_free()
		return
	var to := _target.global_position - global_position
	if to.length() <= arrive_distance:
		_begin_eat()
		return
	global_position += to.normalized() * homing_speed * delta

func _begin_eat() -> void:
	_eating = true
	_eat_timer = randf_range(eat_min, eat_max)
	global_position = _target.global_position   # sit on the source

func _eat(delta: float) -> void:
	# Ate a battery Svetovik that already self-destructed, or the node is otherwise gone.
	if not is_instance_valid(_target) or not _target.has_method("drink"):
		queue_free()
		return
	# Report a draw every frame: frame 1 zeroes the well (instant dim), each frame after holds
	# it dark and keeps its regen suppressed. The lamp never learns it was us.
	_target.drink(SMOTHER_RATE)
	_eat_timer -= delta
	if _eat_timer <= 0.0:
		queue_free()   # release -> the well regenerates and relights in a burst
