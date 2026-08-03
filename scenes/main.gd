extends Node3D

## The run. Owns which floor is loaded and swaps floors under a player that outlives them.
##
## Attaches to: the root `Node3D` of `scenes/main.tscn` — the project's entry scene
## (`project.godot` `run/main_scene`, which is not ours to edit, so this scene is the one fixed
## point of the whole game and everything else hangs off it).
##
## Scene shape it expects:
##     Node3D            <- this script
##     ├── Player        persists across floors; placed by us, never rebuilt
##     ├── Floors        empty holder; the current floor is instanced in here
##     └── RetroPost     the screen-space pass; persists, so pixelation survives a transition
##
## Signals in:  `Player.died` (connected once in `_ready`)
##              `floor_finished(next_floor)` from every node in group "exits"
##              (re-connected on each load, because each floor brings its own Exit nodes)
## Signals out: none. Nothing is above us.
## Signals wired between others: `Player/Camera3D/Vision.adaptation_changed` ->
##              `RetroPost.set_eye_adaptation`. Both are our children and neither can reach the
##              other on its own, which is precisely the kind of job a shell exists for. Note we
##              never read the value ourselves — we only introduce the two.
## Groups queried: "exits" and "spawn_point", both inside the floor we just instanced.
##
## What it deliberately does not know about: what a floor CONTAINS. It never touches lamps,
## creatures, or geometry — a floor is an opaque PackedScene that happens to carry a SpawnPoint
## and one or more Exits. And it does not know the run's ORDER: each Exit carries its own
## `next_floor` pointer and hands it to us. We only know where the run starts.
##
## Why a plain root script and not an autoload: `CLAUDE.md` opens the autoload door once a second
## floor exists, but an autoload buys global reachability we do not need. This scene is the entry
## scene, it is never reloaded, and the only node that needs to talk to us is the Player — which
## is our own child. A singleton here would be reach we would then have to be disciplined about
## not using. Choose it later if a HUD or a save file genuinely needs the run state from far away.

## Where the run begins. Set in the Inspector on `main.tscn` to `levels/level_1.tscn`.
## Only the FIRST floor lives here — every later floor is named by the Exit that leads to it.
@export var first_floor: PackedScene

@onready var player := $Player
@onready var floors: Node3D = $Floors
@onready var retro_post := $RetroPost

## The live floor node, and the scene it was built from. We keep the PackedScene as well as the
## node because restarting a floor means building a SECOND, pristine instance of the same scene —
## the current node has drained lamps and moved creatures in it and is worthless as a template.
var _floor: Node3D = null
var _current_floor_scene: PackedScene = null

func _ready() -> void:
	# The player announces its own death and does nothing about it (observer pattern: it does not
	# know we exist). Restarting is a floor-level decision, and only we know which floor is
	# current — which is precisely why the player can no longer reload the scene itself.
	player.died.connect(_on_player_died)

	# The player's eyes drive the screen pass's darkness. Wired HERE rather than by either end,
	# because both ends are ours and neither should have to find the other: `vision.gd` sits inside
	# `player.tscn` and knows nothing outside it, and `retro_post.gd` must go on knowing nothing
	# about the game at all — it is handed a float and never asks where it came from.
	#
	# This is the same job as connecting `died` above and the "exits" group below. The shell is the
	# only node in the project that is allowed to know two subtrees exist at once.
	player.vision.adaptation_changed.connect(retro_post.set_eye_adaptation)

	_load_floor(first_floor)

## Death restarts THE FLOOR, not the run — `DESIGN.md` §Смерть, "этаж заново". Rebuilding the
## same PackedScene resets lamp energy, every creature's position and the pocket stock in one go.
##
## Dying and leaving are the same operation (throw a floor away, build one, place the player), so
## they are one line apart: this hands the CURRENT floor back to the loader, `_on_floor_finished`
## hands it the next one. Giving death its own code path would invent a difference that does not
## exist.
func _on_player_died() -> void:
	# Deferred because `died` is emitted from an `Area3D.body_entered` callback, i.e. in the middle
	# of the physics server's flush while it is still iterating bodies. Freeing and rebuilding a
	# whole subtree at that instant is unsafe. `call_deferred` queues the call to run at idle time,
	# once the frame has settled.
	_load_floor.call_deferred(_current_floor_scene)

## An Exit was reached — the void behind its doorway has caught the player. `next_floor` is whatever
## that Exit was authored to point at; null means the Exit is the end of the line, and we rebuild
## the floor the player just left.
##
## Restarting on a null pointer is deliberate rather than a silent no-op: while floors are being
## authored, an Exit you forgot to wire should behave visibly, and "the floor resets" is both
## visible and harmless. A silent teleport into nothing would not be.
##
## THERE IS NOTHING BETWEEN THE TWO FLOORS. This used to raise an opaque full-screen card, hold it
## for a second or two and load behind it; the card is gone (`DECISIONS.md`), so the swap is a hard
## cut. It survives being one because of WHERE it happens: the exit's void catches you 25 m down in
## a room with no light in it, so the frame before the cut is already black. Nothing is hidden
## because there was nothing on screen to hide.
func _on_floor_finished(next_floor: PackedScene) -> void:
	var target := next_floor if next_floor != null else _current_floor_scene

	# Deferred for the same reason as the death path above — this arrives from an `Area3D` callback
	# inside the physics flush, and the tree may not be rebuilt there. Nothing to do with the screen.
	_load_floor.call_deferred(target)

## The only place in the project that swaps a floor. Tear the old one out, build the new one,
## put the player where the new floor says.
##
## NODE LIFECYCLE — first time this project depends on it in detail. A Godot node is only "live"
## while it is inside the SceneTree. Entering the tree is what starts everything: the node gets
## `_enter_tree`, then `_ready`, its `@onready` variables resolve, it registers with any groups it
## calls `add_to_group` on, and `_process`/`_physics_process` begin. Leaving the tree reverses all
## of it. A node that exists in memory but sits outside the tree is inert — it is not processed,
## not drawn, and not findable by a group query. "Instanced" and "live" are two different states,
## and the line between them is `add_child`.
func _load_floor(scene: PackedScene) -> void:
	if scene == null:
		push_warning("main.gd: asked to load a null floor — check `first_floor` in the Inspector.")
		return

	if _floor != null:
		# ORDER MATTERS, and not for a style reason. `queue_free()` does NOT delete the node now —
		# it puts it on the SceneTree's delete queue, which is flushed at the END of the frame. Up
		# until that flush the node is still in the tree, and a node in the tree is still in its
		# groups (Godot deregisters groups on tree EXIT — `scene/main/node.cpp` `_propagate_exit_tree`).
		#
		# So `old.queue_free(); add_child(new)` would leave BOTH floors' lamps sitting in the
		# "lights" group for one frame, and a creature on the new floor scanning that group could
		# lock onto a lamp on the floor being deleted. That is the *Light does not cross floors*
		# invariant broken by a timing detail — no light code involved, no way to see it by reading
		# `creature.gd`. `remove_child` exits the tree SYNCHRONOUSLY, which deregisters the whole
		# old subtree from every group before the next line runs, and closes the window.
		floors.remove_child(_floor)
		_floor.queue_free()   # now purely a memory concern: nothing can observe it any more
		_floor = null

	# A PackedScene is a recipe, not an object: `instantiate()` builds a fresh node tree from it
	# every call. This is why restarting a floor is free of reset code — we do not un-drain lamps
	# or walk creatures home, we throw the used copy away and cook a new one from the same recipe.
	_floor = scene.instantiate()

	# `add_child` runs the new subtree's `_enter_tree` and `_ready` SYNCHRONOUSLY, depth-first,
	# before it returns (`scene/main/node.cpp`: `_propagate_enter_tree()` then `_propagate_ready()`,
	# the latter gated on the parent already being ready — `Floors` is). So by the next line every
	# lamp, creature, Exit and SpawnPoint in this floor has run `_ready` and joined its groups. No
	# `await` and no "wait one frame" is needed before the group queries below. Worth knowing
	# precisely, because the equivalent guess in most engines would be wrong.
	floors.add_child(_floor)
	_current_floor_scene = scene

	_connect_exits()
	_place_player()

## Subscribe to every Exit the new floor brought with it. Re-done per load because these are new
## node instances each time — the old floor's Exits died with it, and their connections with them.
##
## We connect to the group rather than to a known path so a floor can have two Exits, or none,
## without the shell caring. Duck-typing over a base class, as everywhere else here: we require a
## `floor_finished` signal, not a class.
func _connect_exits() -> void:
	var exits := get_tree().get_nodes_in_group("exits")
	if exits.is_empty():
		push_warning("main.gd: floor '%s' has no Exit — it cannot be left." % _floor.name)
	for exit in exits:
		exit.floor_finished.connect(_on_floor_finished)

## Put the player where this floor says it starts, and give them this floor's pocket stock.
##
## This is the whole reason a persistent player needs a SpawnPoint at all: the player node is no
## longer rebuilt from `player.tscn` on every transition, so nothing resets it for us any more.
func _place_player() -> void:
	# A floor must declare exactly one arrival. Two nodes in the group is not a crash and not even
	# visibly wrong at first — `get_first_node_in_group` just returns one of them, and WHICH one is
	# not something a floor author controls — so the same floor can start you in two different
	# places on two runs. Duplicating a SpawnPoint while laying out a room is easy to do and hard to
	# notice, which is exactly what a warning is for.
	var spawns := get_tree().get_nodes_in_group("spawn_point")
	if spawns.size() > 1:
		push_warning("main.gd: floor '%s' has %d spawn points — one of them is being used, arbitrarily." % [_floor.name, spawns.size()])

	var spawn := get_tree().get_first_node_in_group("spawn_point")
	if spawn == null:
		push_warning("main.gd: floor '%s' has no SpawnPoint — leaving the player where they stood." % _floor.name)
		# Still hand the floor over, or thrown mushrooms would land in the previous floor's node.
		# Yaw: its own, i.e. leave it alone, since there is no marker to take one from.
		player.enter_floor(_floor, player.rotation.y, player.svetovik_pocket, player.svetoed_pocket)
		return

	player.global_position = spawn.global_position

	# FACING is handed over, not applied. Only yaw is passed: copying the marker's full basis would
	# let a tilted marker roll the camera, and a first-person body is meant to stay upright — the
	# body owns yaw (turning), the camera owns pitch (looking up/down).
	#
	# Passed rather than written, even though the player now always applies it. Position above is
	# ours to set because we are moving a node between floors; where someone is LOOKING is theirs,
	# and a shell that reached in and rotated the camera would be a shell that had opinions about
	# first-person cameras. We say where this floor would like them to stand and face; they own the
	# transform.
	player.enter_floor(_floor, spawn.rotation.y, spawn.svetovik_pocket, spawn.svetoed_pocket)
