# Light Forms Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give lamps a physical emitting surface — `AreaLight3D` fixtures with size — so a lamp's shape drives both what it lights and how deep its well is, and make a lamp's light visible in the air without volumetric fog.

**Architecture:** `world/lamp.gd` grows four geometry methods that answer questions about the lamp's own emitter (`emitter_area`, `emitter_point_toward`, `lights_point`, `bright_point`); `entities/creatures/creature.gd` stops treating a lamp as a point and asks the lamp instead, so it never learns what a rectangle is. `max_energy` is derived from emitter area. A visible light volume is an additive unshaded `MeshInstance3D` child, driven by the same `energy` fraction that already drives intensity and range.

**Tech Stack:** Godot 4.7.1, GDScript only, Forward+. No new addons, no custom shaders, no `.tres` resources.

**Spec:** `docs/superpowers/specs/2026-07-31-light-forms-design.md` — read it before Task 1. It carries the reasoning; this plan carries the steps.

## Global Constraints

Copied from `CLAUDE.md`. Every task's requirements implicitly include these.

- **Never edit `project.godot`, `.godot/`, or `.godot-source/`.** If a change seems to require it, stop and say so.
- **GDScript only.** Godot 4 syntax: `@onready`, `@export`, `await`. Never `onready` / `export` / `yield`.
- **Creatures do not perceive the player.** No reference to the player node in creature scripts, no ray toward the player, no distance-to-player check, no awareness state.
- **A creature has exactly three states.** SEEKING / DRINKING / WANDERING. Do not add a fourth.
- **Lights do not know about creatures.** A drinker reports its draw; the lamp never looks back at who called. New lamp methods answer questions about the lamp's own geometry and must not learn who asked.
- **Light does not cross floors.** No light query may reach outside the current floor's scene.
- **Time is never a constant.** Anything time-based takes a range via `randf_range()` / `randi_range()`. This plan adds no timers.
- **The verb set is closed.** throw Svetovik, throw Svetoed, pick, walk, run. This plan adds none.
- **Creature navigation stays dimension-agnostic.** Resolve via collision query, never a hardcoded axis.
- **Code is English; design docs are Russian.** Use the glossary in `CLAUDE.md` — `Svetovik`, `energy`, `ember`, `nest`, `hatch`. Do not invent synonyms.
- **Every new or substantially rewritten script carries a header block**, a why-comment above every non-obvious block, and a from-the-ground-up explanation the first time a Godot/3D concept appears in this project. Grep before assuming a concept was already explained.
- **Signals are past-tense `snake_case`** and connected in code: `signal_name.connect(_on_callback)`.
- **No managers, singletons, event buses, or autoloads.** `McpInteractionServer` is editor tooling and exempt.
- Prefer duck-typing (`has_method()` / `.call()`) over inheritance.

---

## How to verify (this project has no test framework)

There are exactly two mechanisms. Both are used in every task below.

### A. Headless parse + scene-load check

```
& "C:\Users\makid\Downloads\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe" --headless --path "C:\Users\makid\Documents\BOYNYA" --quit-after 20
```

The `.exe` is a **folder** containing both the GUI and `_console` variants — use `_console` so stdout/stderr come back.

Clean output = the project parses and every scene loads. **Two benign shutdown lines are expected and are not a regression** (`CLAUDE.md` explains why — looping `.wav` streams are reclaimed on an audio mix callback that never arrives before engine cleanup):

```
WARNING: N ObjectDB instances were leaked at exit
ERROR: M resources still in use at exit
```

`N` and `M` scale with how many looping sounds were active — currently 7 and 3 for `main.tscn`. **Anything else in the output is real.**

This verifies parse and scene-load only. Never gameplay, feel, or rendering.

### B. `eval` against the running game

`mcp_interaction_server.gd` is an autoload that listens on `127.0.0.1:9090` and speaks **newline-delimited JSON**. The `eval` command wraps your code in `func _run():`, so `return` works and `get_tree()` is available (the temp node is added under the autoload, which is in the tree).

Start the game in one terminal (leave it running):

```
& "C:\Users\makid\Downloads\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe" --path "C:\Users\makid\Documents\BOYNYA"
```

Then in a **second** PowerShell, define this helper once per session:

```powershell
function Send-Godot($cmd, $params = @{}) {
  $c = New-Object System.Net.Sockets.TcpClient('127.0.0.1', 9090)
  $s = $c.GetStream()
  $json = (@{ command = $cmd; params = $params; id = 1 } | ConvertTo-Json -Depth 10 -Compress) + "`n"
  $b = [Text.Encoding]::UTF8.GetBytes($json)
  $s.Write($b, 0, $b.Length); $s.Flush()
  Start-Sleep -Milliseconds 500
  $buf = New-Object byte[] 131072
  $n = $s.Read($buf, 0, $buf.Length)
  [Text.Encoding]::UTF8.GetString($buf, 0, $n)
  $c.Close()
}
```

Usage:

```powershell
Send-Godot 'eval' @{ code = "return get_tree().get_nodes_in_group('lamps').size()" }
```

**The TDD analogue in this project:** write the `eval` check FIRST, run it against the unmodified game and watch it report the wrong value, then make the change and watch it report the right one. Every task below is written that way. Do not skip the red run — it is the only thing proving the check tests anything.

### What is NOT verified here

Feel, look, and balance. Rendering questions (does an `AreaLight3D` read at 480×270, does its always-on soft shadow survive the dither) are **Maksim's pass in the editor** and are listed in the spec under §Что проверяется в редакторе. Do not claim them.

---

## File structure

| File | Responsibility | Task |
|---|---|---|
| `world/lamp.gd` | The well + its emitter geometry. Every question about "does this lamp light that point" lives here and nowhere else. | 1, 2, 3, 6 |
| `entities/creatures/creature.gd` | Perception and the three states. Asks the lamp about geometry; never computes emitter shape itself. | 4 |
| `world/lamp_area.tscn` | New. An `AreaLight3D` wearing `lamp.gd`, with glow + volume + audio children. | 5 |
| `levels/test_room.tscn` | Where the three fixture types get placed next to the existing omni lamps for comparison. | 7 |
| `docs/DESIGN.md`, `docs/DECISIONS.md`, `docs/TUNING.md`, `docs/STATE.md` | The design record. | 7 |

`world/lamp.tscn` is **not** modified — the omni lamp keeps working exactly as it does, which is what makes Tasks 1–4 safe.

---

### Task 1: Collapse the per-type range fork and fix the `energy` init bug

Two changes to `world/lamp.gd` that are both pure cleanup and both prerequisites for `AreaLight3D`. No behaviour change for any existing lamp.

**Files:**
- Modify: `world/lamp.gd:41` (the `energy` initialiser), `world/lamp.gd:55-79` (`_ready`), `world/lamp.gd:192-210` (the range abstraction)

**Interfaces:**
- Consumes: nothing
- Produces: `_get_full_range() -> float` and `_set_range(value: float) -> void` keep the same names and signatures; they simply stop switching on node type. `energy` is guaranteed to equal `max_energy` after `_ready()` unless `starts_dark`.

**Background the implementer needs.** `omni_range` (`.godot-source/scene/3d/light_3d.cpp:653`), `spot_range` (`:686`) and `area_range` (`:764`) are all registered as the *same* underlying parameter, `PARAM_RANGE` — they are three inspector names for one value. So the type switch is unnecessary. `Light3D.get_param()` / `set_param()` reach it directly and work for every light type including ones that do not exist yet.

The second bug: `lamp.gd:41` reads `var energy := max_energy`. In Godot a member initialiser runs when the object is **constructed**, which is before the scene's stored property values are applied. So `energy` captures the *declared default* `3.0`, not whatever a scene set. It is invisible today because no scene overrides `max_energy` — and it becomes a real bug the moment Task 3 derives `max_energy` from area.

- [ ] **Step 1: Write the failing check**

Save as `verify_task1.ps1` in the repo root (delete it in Step 6 — it is scaffolding, not a deliverable):

```powershell
Send-Godot 'eval' @{ code = @"
var scene = load('res://world/lamp.tscn')
var n = scene.instantiate()
n.max_energy = 6.0
get_tree().current_scene.add_child(n)
var result = {'energy': n.energy, 'max_energy': n.max_energy, 'full_range': n._get_full_range()}
n.queue_free()
return result
"@ }
```

- [ ] **Step 2: Run it against the unmodified game and watch it fail**

> **If you are reading tasks out of order:** this check only works *before* Task 3. From Task 3 on,
> `max_energy` is derived in `_ready()` and would overwrite the `6.0` set here. Task 3 has its own
> equivalent check that goes through `point_emitter_area` instead.

Start the game (see §B), then run the check.

Expected NOW (wrong): `energy` is `3.0` while `max_energy` is `6.0` — the lamp is born at half charge. `full_range` should already read `15.0`.

If `energy` already equals `6.0`, stop — the bug is not what this task describes and the plan needs revisiting.

- [ ] **Step 3: Collapse the range abstraction**

Replace `world/lamp.gd:192-210` (the block starting `## --- omni / spot range abstraction`) entirely with:

```gdscript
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
```

- [ ] **Step 4: Fix the `energy` initialiser**

At `world/lamp.gd:41`, change:

```gdscript
var energy := max_energy
```

to:

```gdscript
## Assigned properly in _ready(). It CANNOT be initialised from `max_energy` here: a member
## initialiser runs at construction, before the scene's stored property values are applied, so it
## would capture the declared default rather than what the scene actually says.
var energy := 0.0
```

Then in `_ready()`, insert as the **first** statement of the function body (before `add_to_group("lamps")`):

```gdscript
	# Full charge is the starting state, and it has to be written here rather than at the
	# declaration — see the note on `energy` above. `starts_dark` below overrides it.
	energy = max_energy
```

- [ ] **Step 5: Run the check and watch it pass**

Restart the game, run `verify_task1.ps1`.

Expected: `energy` = `6.0`, `max_energy` = `6.0`, `full_range` = `15.0`.

- [ ] **Step 6: Run the headless check and delete the scaffolding**

```
& "C:\Users\makid\Downloads\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe" --headless --path "C:\Users\makid\Documents\BOYNYA" --quit-after 20
```

Expected: only the two benign shutdown lines. Then `rm verify_task1.ps1`.

- [ ] **Step 7: Commit**

```bash
git add world/lamp.gd
git commit -m "refactor(lamp): address range by PARAM_RANGE, fix energy init order

omni_range/spot_range/area_range are one parameter; the type switch was
unnecessary and blocked AreaLight3D. Also fixes energy capturing the
declared default of max_energy instead of the scene's value."
```

---

### Task 2: Emitter geometry on the lamp

Add the methods that describe the lamp's emitting surface. Nothing calls them yet, so this task cannot change behaviour — which is the point: it lands and is reviewed on its own.

**Files:**
- Modify: `world/lamp.gd` — add `WORLD_MASK` const, `point_emitter_area` export, and five methods near `current_reach()` (`:96-104`)

**Interfaces:**
- Consumes: `_get_full_range()` from Task 1
- Produces:
  - `emitter_area() -> float` — m² of emitting surface
  - `emitter_half_extent() -> float` — half-diagonal of the emitter, 0 for a point light
  - `emitter_point_toward(p: Vector3) -> Vector3` — closest point on the emitter to `p`
  - `current_throw() -> float` — scaled range **from the emitting surface**, 0 when dead
  - `current_reach() -> float` — **bounding radius** = `current_throw() + emitter_half_extent()`, 0 when dead (changed meaning, same name)
  - `lights_point(p: Vector3) -> bool` — exact illumination test, **no raycast**
  - `bright_point() -> Vector3` — centre of this lamp's pool

- [ ] **Step 1: Write the failing check**

`verify_task2.ps1`:

```powershell
Send-Godot 'eval' @{ code = @"
var l = get_tree().get_nodes_in_group('lamps')[0]
return {
  'has_emitter_area': l.has_method('emitter_area'),
  'has_point_toward': l.has_method('emitter_point_toward'),
  'has_lights_point': l.has_method('lights_point'),
  'has_bright_point': l.has_method('bright_point'),
  'reach': l.current_reach()
}
"@ }
```

- [ ] **Step 2: Run it and watch it fail**

Expected NOW: all four `has_*` are `false`. Note the `reach` value — it must be unchanged at the end of this task, because an omni lamp's `emitter_half_extent()` is zero.

- [ ] **Step 3: Add the constant and the export**

Near the top of `world/lamp.gd`, after the `signal` declarations:

```gdscript
## Physics layer 1 — level geometry. `bright_point()` casts against it so its ray stops on walls
## and floors and never on a creature or the player, who live on their own layers. Same value and
## same reason as `creature.gd`'s WORLD_MASK; it is duplicated rather than shared because a shared
## constant would need a home node, and neither script should depend on the other.
const WORLD_MASK := 1
```

With the other `@export`s:

```gdscript
@export var point_emitter_area := 1.0  ## m² a POINT light stands in for — see emitter_area()
```

- [ ] **Step 4: Add the emitter geometry methods**

Insert after `current_reach()` (which you are also replacing here). The whole block:

```gdscript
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
```

Delete the old `current_reach()` (`world/lamp.gd:96-104`) — it is replaced by `current_throw()` + `current_reach()` above.

- [ ] **Step 5: Run the check and watch it pass**

Restart the game, run `verify_task2.ps1`.

Expected: all four `has_*` are `true`, and `reach` is **the same number as in Step 2** — an omni lamp has zero half-extent, so its bounding radius is unchanged.

- [ ] **Step 6: Verify the emitter maths on a point light**

```powershell
Send-Godot 'eval' @{ code = @"
var l = get_tree().get_nodes_in_group('lamps')[0]
var probe = l.global_position + Vector3(3, 0, 0)
return {
  'area': l.emitter_area(),
  'half_extent': l.emitter_half_extent(),
  'point_toward_is_origin': l.emitter_point_toward(probe) == l.global_position,
  'lights_near': l.lights_point(probe),
  'lights_far': l.lights_point(l.global_position + Vector3(999, 0, 0)),
  'bright_below': l.bright_point().y < l.global_position.y
}
"@ }
```

Expected: `area` = `1.0`, `half_extent` = `0.0`, `point_toward_is_origin` = `true`, `lights_near` = `true`, `lights_far` = `false`, `bright_below` = `true`.

- [ ] **Step 7: Headless check, delete scaffolding, commit**

Run the headless check (expect only the two benign lines), then `rm verify_task2.ps1`.

```bash
git add world/lamp.gd
git commit -m "feat(lamp): emitter geometry — area, nearest point, exact lit test, bright point

Nothing consumes these yet. current_reach() keeps its name but now means
bounding radius; current_throw() is the scaled range from the surface."
```

---

### Task 3: Derive the well from emitter area

**Files:**
- Modify: `world/lamp.gd` — `max_energy` stops being an `@export`, `energy_density` becomes one, `_ready()` derives

**Interfaces:**
- Consumes: `emitter_area()` from Task 2
- Produces: `max_energy` is a plain `var`, correct from `_ready()` onward. `energy_density: float` is the new per-lamp knob.

**Why the defaults change nothing.** `energy_density = 3.0` and `point_emitter_area = 1.0` multiply to `3.0`, which is exactly today's `max_energy`. Every existing omni lamp comes out of this task with the identical well it had. That is deliberate — it makes a regression visible immediately.

- [ ] **Step 1: Write the failing check**

`verify_task3.ps1`:

```powershell
Send-Godot 'eval' @{ code = @"
var out = []
for l in get_tree().get_nodes_in_group('lamps'):
  out.append({'name': l.name, 'max_energy': l.max_energy, 'area': l.emitter_area(), 'has_density': 'energy_density' in l})
return out
"@ }
```

- [ ] **Step 2: Run it and watch it fail**

Expected NOW: every lamp reports `has_density` = `false`. Record each lamp's `max_energy` — every one should be `3.0`, and they must all still be `3.0` at the end of this task.

- [ ] **Step 3: Replace the `max_energy` export**

At `world/lamp.gd:32`, change:

```gdscript
@export var max_energy := 3.0          ## the well's ceiling
```

to:

```gdscript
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
```

- [ ] **Step 4: Derive it in `_ready()`**

In `_ready()`, replace the `energy = max_energy` line added in Task 1 with:

```gdscript
	# Derive the well before anything reads it. `_apply_light()` divides by max_energy, so a zero
	# would be a division by zero rather than a dim lamp — the floor keeps a mis-authored
	# `area_size` of (0, 0) from taking the whole floor down.
	max_energy = maxf(0.001, energy_density * emitter_area())
	energy = max_energy
```

- [ ] **Step 5: Run the check and watch it pass**

Restart the game, run `verify_task3.ps1`.

Expected: every lamp reports `has_density` = `true`, `area` = `1.0`, and **`max_energy` = `3.0` — the same value recorded in Step 2.** A different number means `point_emitter_area` or `energy_density` is wrong.

- [ ] **Step 6: Verify the derivation actually responds to area**

```powershell
Send-Godot 'eval' @{ code = @"
var scene = load('res://world/lamp.tscn')
var n = scene.instantiate()
n.point_emitter_area = 2.0
get_tree().current_scene.add_child(n)
var m = n.max_energy
var e = n.energy
n.queue_free()
return {'max_energy': m, 'energy': e}
"@ }
```

Expected: both `6.0`. (This also re-confirms Task 1's fix — `energy` follows the derived ceiling.)

- [ ] **Step 7: Headless check, delete scaffolding, commit**

```bash
git add world/lamp.gd
git commit -m "feat(lamp): derive max_energy from emitter area

energy_density * emitter_area(). Defaults reproduce today's max_energy of
3.0 exactly, so no existing lamp changes. regen_rate deliberately does NOT
scale with area — that would break the mandatory d > r on large fixtures."
```

---

### Task 4: Teach the creature that emitters have extent

The behavioural task, and the one that can regress. Every change replaces "the lamp is at `lamp.global_position`" with "ask the lamp".

**Files:**
- Modify: `entities/creatures/creature.gd` — `_physics_process` (`:201`), `_perceive` (`:330`), `_is_lit` (`:348`), `_light_visible` (`:458`), `_ray_reaches_glow` (`:488`), `_seek_dir` (`:509`), `_arrived` (`:429`), `_lamp_reachable` (`:450`)

**Interfaces:**
- Consumes: `lights_point`, `emitter_point_toward`, `bright_point`, `current_reach` from Task 2
- Produces: no new public API. `_is_lit`, `_light_visible` and `_ray_reaches_glow` take a lamp **node** instead of a `lamp_pos: Vector3` + `reach: float` pair.

- [ ] **Step 1: Write the failing check**

`verify_task4.ps1` — it drives a real creature at a real lamp:

```powershell
Send-Godot 'eval' @{ code = @"
var c = get_tree().get_nodes_in_group('creatures')
if c.is_empty():
  c = get_tree().current_scene.find_children('*', 'CharacterBody3D', true, false).filter(func(n): return n.has_method('is_drinking'))
if c.is_empty():
  return {'error': 'no creature found'}
var cr = c[0]
var l = get_tree().get_nodes_in_group('lights')[0]
return {
  'creature': cr.name,
  'lamp': l.name,
  'sees_lamp': cr._light_visible(l),
  'reachable': cr._lamp_reachable(l)
}
"@ }
```

- [ ] **Step 2: Run it and watch it fail**

Expected NOW: an error about argument count or type — `_light_visible` currently takes `(lamp_pos: Vector3, reach: float)` and `_lamp_reachable` takes `(lamp_pos: Vector3)`. That failure is the point: it proves the check is calling the real functions.

Before changing anything, also record baseline behaviour so you can prove no regression in Step 8:

```powershell
Send-Godot 'eval' @{ code = "var out = []
for l in get_tree().get_nodes_in_group('lamps'):
  out.append({'name': l.name, 'energy': snapped(l.energy, 0.01)})
return out" }
```

Wait ~20 seconds and run it again. At least one lamp's `energy` must be falling — that is a creature drinking. If nothing drains, fix the scene before touching code, or Step 8 proves nothing.

- [ ] **Step 3: Rewrite `_is_lit` to ask the lamp**

Replace `entities/creatures/creature.gd:348-356` (the whole `_is_lit` function, keeping its long docstring above it) with:

```gdscript
func _is_lit(point: Vector3, lamp: Node3D) -> bool:
	# THE SHAPE QUESTION BELONGS TO THE LAMP. A creature that computed this itself would have to
	# know what a rectangle is, and then what a cone is, and then it would need a branch per light
	# type — the fork this project has been deleting rather than growing.
	if not lamp.call("lights_point", point):
		return false
	# THE OCCLUSION QUESTION BELONGS HERE, because the exclusion list is ours. Fired from the point
	# on the emitting SURFACE nearest the target, not from the lamp's origin: for a 3 m tube those
	# are different places, and a column that hides the midpoint need not hide the near end.
	var from: Vector3 = lamp.call("emitter_point_toward", point)
	var to_spot := from.distance_to(point)
	var params := PhysicsRayQueryParameters3D.create(from, point, WORLD_MASK, [get_rid()])
	var shadow := get_world_3d().direct_space_state.intersect_ray(params)
	if shadow.is_empty():
		return true
	return from.distance_to(shadow.position) >= to_spot - SHADOW_BIAS
```

- [ ] **Step 4: Rewrite `_ray_reaches_glow` and `_light_visible`**

Replace `entities/creatures/creature.gd:488-493` (`_ray_reaches_glow`) with:

```gdscript
func _ray_reaches_glow(target: Vector3, lamp: Node3D) -> bool:
	var params := PhysicsRayQueryParameters3D.create(global_position, target, WORLD_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return true
	return _is_lit(hit.position, lamp)
```

Replace `entities/creatures/creature.gd:458-481` (`_light_visible`) with:

```gdscript
func _light_visible(lamp: Node3D) -> bool:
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

	if not _looked:
		_look_around()
		_looked = true
	for p in _spill_points:
		if _is_lit(p, lamp):
			return true
	return false
```

- [ ] **Step 5: Rewrite `_lamp_reachable`, `_arrived` and the `_seek_dir` target**

Replace `entities/creatures/creature.gd:450-455` (`_lamp_reachable`) with:

```gdscript
func _lamp_reachable(lamp: Node3D) -> bool:
	# To the nearest point on the emitting surface, so a creature beside one end of a tube is not
	# refused because the midpoint is behind a column.
	var target: Vector3 = lamp.call("emitter_point_toward", global_position)
	var params := PhysicsRayQueryParameters3D.create(global_position, target, WORLD_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if hit.is_empty():
		return true
	return global_position.distance_to(hit.position) >= global_position.distance_to(target) - mount_slack
```

Replace `entities/creatures/creature.gd:429-437` (`_arrived`) with:

```gdscript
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
```

In `_seek_dir()` (`:509`), change:

```gdscript
	var desired := _flat(_target.global_position - global_position).normalized()
```

to:

```gdscript
	# Walk toward the nearest point on the emitter, not its centre — otherwise a creature approaching
	# a long tube from the side aims at its midpoint and slides along it instead of closing.
	var aim: Vector3 = _target.call("emitter_point_toward", global_position)
	var desired := _flat(aim - global_position).normalized()
```

- [ ] **Step 6: Update the two call sites**

In `_physics_process` (`:201`), change `elif _arrived(_target.global_position):` to:

```gdscript
		elif _arrived(_target):
```

In `_perceive()` (`:330`), change `if _light_visible(entry[1].global_position, entry[2]):` to:

```gdscript
			if _light_visible(entry[1]):
```

The `reach` value in `entry[2]` is now used only by the distance gate above it. Leave the gate exactly as it is — `sense_radius + reach` remains the correct conservative bound, and it stays correct for an emitter with extent because `current_reach()` (Task 2) already adds the half-extent.

- [ ] **Step 7: Run the check and watch it pass**

Restart the game, run `verify_task4.ps1`.

Expected: `sees_lamp` and `reachable` come back as booleans with no error.

- [ ] **Step 8: Prove no regression on the existing omni lamps**

Re-run the baseline drain check from Step 2, twice, ~20 seconds apart:

```powershell
Send-Godot 'eval' @{ code = "var out = []
for l in get_tree().get_nodes_in_group('lamps'):
  out.append({'name': l.name, 'energy': snapped(l.energy, 0.01)})
return out" }
```

Expected: lamps still drain — a creature is still finding, walking to, and drinking a lamp exactly as before. **If nothing drains now but did in Step 2, this task regressed and must not be committed.**

Also confirm the state machine is intact:

```powershell
Send-Godot 'eval' @{ code = @"
var cr = get_tree().current_scene.find_children('*', 'CharacterBody3D', true, false).filter(func(n): return n.has_method('is_drinking'))[0]
return {'states_in_enum': cr.State.size(), 'drinking': cr.is_drinking()}
"@ }
```

Expected: `states_in_enum` = `3`.

- [ ] **Step 9: Headless check, delete scaffolding, commit**

```bash
git add entities/creatures/creature.gd
git commit -m "feat(creature): perceive emitters with extent

_is_lit/_light_visible/_ray_reaches_glow take the lamp node and ask it for
shape; occlusion rays fire from the nearest point on the emitting surface.
Arrival and seeking aim at that point too, which is what lets several
creatures line up along a tube. Adds bright_point() to the cheap ray path.
Still three states, still no reference to the player."
```

---

### Task 5: `world/lamp_area.tscn`

**Files:**
- Create: `world/lamp_area.tscn`

**Interfaces:**
- Consumes: `world/lamp.gd` (all of Tasks 1–3), the audio subtree pattern from `world/lamp.tscn`
- Produces: a scene whose root is an `AreaLight3D` wearing `lamp.gd`, default `area_size = (1, 1)` (the "big square" type)

**Why a second scene and not a flag.** `lamp.tscn`'s root is an `OmniLight3D`; a node's class cannot be changed by a property. The two scenes share the script, which is where all the behaviour lives, so the duplication is the `.tscn` boilerplate only.

- [ ] **Step 1: Write the failing check**

`verify_task5.ps1`:

```powershell
Send-Godot 'eval' @{ code = @"
if not ResourceLoader.exists('res://world/lamp_area.tscn'):
  return {'exists': false}
var n = load('res://world/lamp_area.tscn').instantiate()
get_tree().current_scene.add_child(n)
n.global_position = Vector3(0, 8, 0)
var out = {
  'exists': true,
  'class': n.get_class(),
  'area': n.emitter_area(),
  'max_energy': n.max_energy,
  'in_lights': n.is_in_group('lights'),
  'half_extent': snapped(n.emitter_half_extent(), 0.001),
  'lights_below': n.lights_point(n.global_position + Vector3(0, -2, 0)),
  'lights_above': n.lights_point(n.global_position + Vector3(0, 2, 0))
}
n.queue_free()
return out
"@ }
```

- [ ] **Step 2: Run it and watch it fail**

Expected NOW: `{'exists': false}`.

- [ ] **Step 3: Create the scene**

Create `world/lamp_area.tscn` with exactly this content. The `uid` values for the ext_resources are copied from `world/lamp.tscn`; Godot will assign this scene its own `uid` on first save.

```
[gd_scene format=3]

[ext_resource type="Script" uid="uid://ctsy11qr18fep" path="res://world/lamp.gd" id="1_lamp"]
[ext_resource type="Script" uid="uid://bs8ry1lmifdv1" path="res://world/lamp_audio.gd" id="2_audio"]
[ext_resource type="AudioStream" uid="uid://c7iqjikcu4og8" path="res://assets/sound/lamp_loop.wav" id="3_hum"]
[ext_resource type="AudioStream" uid="uid://da505ey7ya2ks" path="res://assets/sound/lamp_on.wav" id="4_on"]
[ext_resource type="AudioStream" uid="uid://cp3prr6vdbnd1" path="res://assets/sound/lamp_off.wav" id="5_off"]

[sub_resource type="StandardMaterial3D" id="StandardMaterial3D_areaglow"]
albedo_color = Color(0.1, 0.09, 0.07, 1)
emission_enabled = true
emission = Color(1, 0.85, 0.65, 1)
emission_energy_multiplier = 2.5

[sub_resource type="QuadMesh" id="QuadMesh_areaglow"]
material = SubResource("StandardMaterial3D_areaglow")

[sub_resource type="Curve" id="Curve_pitch"]
_data = [Vector2(0, 0), 0.0, 0.0, 0, 0, Vector2(0.15, 0.35), 0.0, 0.0, 0, 0, Vector2(0.4, 0.9), 0.0, 0.0, 0, 0, Vector2(1, 1), 0.0, 0.0, 0, 0]
point_count = 4

[sub_resource type="Curve" id="Curve_volume"]
_data = [Vector2(0, 0), 0.0, 0.0, 0, 0, Vector2(0.15, 0.35), 0.0, 0.0, 0, 0, Vector2(0.4, 0.9), 0.0, 0.0, 0, 0, Vector2(1, 1), 0.0, 0.0, 0, 0]
point_count = 4

[sub_resource type="Curve" id="Curve_instability"]
_data = [Vector2(0, 1), 0.0, 0.0, 0, 0, Vector2(0.3, 0.15), 0.0, 0.0, 0, 0, Vector2(1, 0), 0.0, 0.0, 0, 0]
point_count = 3

[node name="LampArea" type="AreaLight3D"]
light_color = Color(1, 0.85, 0.65, 1)
light_energy = 3.0
shadow_enabled = true
area_range = 9.0
area_size = Vector2(1, 1)
script = ExtResource("1_lamp")
glow_mesh = NodePath("Glow")

[node name="Glow" type="MeshInstance3D" parent="."]
mesh = SubResource("QuadMesh_areaglow")

[node name="Audio" type="Node3D" parent="."]
script = ExtResource("2_audio")
charge_to_pitch = SubResource("Curve_pitch")
charge_to_volume = SubResource("Curve_volume")
charge_to_instability = SubResource("Curve_instability")

[node name="Hum" type="AudioStreamPlayer3D" parent="Audio"]
stream = ExtResource("3_hum")
volume_db = 10.213
unit_size = 4.0
max_distance = 25.0
bus = &"Lamps"

[node name="Ignite" type="AudioStreamPlayer3D" parent="Audio"]
stream = ExtResource("4_on")
volume_db = -20.426
unit_size = 6.0
max_distance = 30.0
bus = &"Lamps"

[node name="Die" type="AudioStreamPlayer3D" parent="Audio"]
stream = ExtResource("5_off")
unit_size = 6.0
max_distance = 30.0
bus = &"Lamps"
```

- [ ] **Step 4: Make the glow quad match the emitter**

The `Glow` quad is authored 1×1. It has to wear the fixture's real size, or a 3 m tube shows a 1 m bulb. In `world/lamp.gd`, at the end of `_setup_glow()`, add:

```gdscript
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
```

- [ ] **Step 5: Run the check and watch it pass**

Restart the game, run `verify_task5.ps1`.

Expected: `exists` = `true`, `class` = `AreaLight3D`, `area` = `1.0`, `max_energy` = `3.0`, `in_lights` = `true`, `half_extent` = `0.707`, **`lights_below` = `true`, `lights_above` = `false`** — the last pair is the single-sided emission, and it is the property «свет не пересекает этажи» now leans on.

- [ ] **Step 6: Verify a tube's geometry**

```powershell
Send-Godot 'eval' @{ code = @"
var n = load('res://world/lamp_area.tscn').instantiate()
n.area_size = Vector2(3.0, 0.2)
get_tree().current_scene.add_child(n)
n.global_position = Vector3(0, 8, 0)
var near_end = n.emitter_point_toward(n.global_position + Vector3(1.4, -1, 0))
var out = {
  'area': snapped(n.emitter_area(), 0.001),
  'max_energy': snapped(n.max_energy, 0.001),
  'point_offset_x': snapped(near_end.x - n.global_position.x, 0.01)
}
n.queue_free()
return out
"@ }
```

Expected: `area` = `0.6`, `max_energy` = `1.8`, `point_offset_x` = `1.4` — the emitter point tracks along the tube toward the asker rather than sitting at the centre.

- [ ] **Step 7: Headless check, delete scaffolding, commit**

```bash
git add world/lamp_area.tscn world/lamp.gd
git commit -m "feat(lamp): AreaLight3D fixture scene

Same lamp.gd on an AreaLight3D root; area_size drives the well, the glow
quad and the emitter geometry. Emission is single-sided (local -Z), so a
ceiling fixture cannot light the floor above it."
```

---

### Task 6: The visible light volume

**Files:**
- Modify: `world/lamp.gd` — `volume_mesh` export, `_setup_volume()`, volume handling in `_apply_light()`
- Modify: `world/lamp_area.tscn` and `world/lamp.tscn` — add a `Volume` child

**Interfaces:**
- Consumes: `current_throw()` from Task 2
- Produces: `volume_mesh: MeshInstance3D` export; the volume is visible only while `_lit`

- [ ] **Step 1: Write the failing check**

`verify_task6.ps1`:

```powershell
Send-Godot 'eval' @{ code = @"
var n = load('res://world/lamp_area.tscn').instantiate()
get_tree().current_scene.add_child(n)
n.global_position = Vector3(0, 8, 0)
var lit_visible = n.volume_mesh != null and n.volume_mesh.visible
var lit_scale_z = n.volume_mesh.scale.z if n.volume_mesh != null else -1.0
n.energy = 0.0
await get_tree().physics_frame
await get_tree().physics_frame
var dead_visible = n.volume_mesh != null and n.volume_mesh.visible
n.queue_free()
return {'lit_visible': lit_visible, 'lit_scale_z': snapped(lit_scale_z, 0.01), 'dead_visible': dead_visible}
"@ }
```

- [ ] **Step 2: Run it and watch it fail**

Expected NOW: an error, because `volume_mesh` does not exist on the script.

- [ ] **Step 3: Add the export and the material setup**

With the other `@export`s in `world/lamp.gd`:

```gdscript
## Optional additive mesh that draws this lamp's light IN THE AIR. See _setup_volume().
@export var volume_mesh: MeshInstance3D
```

Add this function next to `_setup_glow()`:

```gdscript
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
```

Call it from `_ready()`, immediately after `_setup_glow()`:

```gdscript
	_setup_volume()
```

- [ ] **Step 4: Drive the volume from energy in `_apply_light()`**

In `_apply_light()`, inside the `if not _lit:` branch, before `return`:

```gdscript
		# A dead lamp draws no volume at all. A glowing volume is visible from anywhere with line of
		# sight, which is REVEALING A PATH — precisely what the ember doctrine forbids («уголёк
		# отмечает узел, но никогда не показывает путь»). The ember stays a pool on the floor.
		if volume_mesh != null:
			volume_mesh.visible = false
```

And at the end of the lit branch:

```gdscript
	if volume_mesh != null:
		volume_mesh.visible = true
		_fit_volume()
```

Then add:

```gdscript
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
```

- [ ] **Step 5: Add the `Volume` child to both lamp scenes**

In `world/lamp_area.tscn`, add these sub-resources and node, and add `volume_mesh = NodePath("Volume")` to the root node's properties:

```
[sub_resource type="StandardMaterial3D" id="StandardMaterial3D_areavolume"]
transparency = 1
blend_mode = 1
shading_mode = 0
cull_mode = 1
albedo_color = Color(1, 0.85, 0.65, 0.06)

[sub_resource type="BoxMesh" id="BoxMesh_areavolume"]
material = SubResource("StandardMaterial3D_areavolume")
```

```
[node name="Volume" type="MeshInstance3D" parent="."]
mesh = SubResource("BoxMesh_areavolume")
```

In `world/lamp.tscn`, do the same but with a `SphereMesh` (radius `0.5`, height `1.0`, so a unit scale means a 1 m diameter sphere and `_fit_volume`'s `Vector3.ONE * throw` gives a sphere of the throw's diameter), and add `volume_mesh = NodePath("Volume")` to the root.

- [ ] **Step 6: Run the check and watch it pass**

Restart the game, run `verify_task6.ps1`.

Expected: `lit_visible` = `true`, `lit_scale_z` = `9.0` (matching `area_range`), `dead_visible` = `false`.

- [ ] **Step 7: Verify the volume tracks charge**

```powershell
Send-Godot 'eval' @{ code = @"
var n = load('res://world/lamp_area.tscn').instantiate()
get_tree().current_scene.add_child(n)
n.global_position = Vector3(0, 8, 0)
n.energy = n.max_energy * 0.5
await get_tree().physics_frame
var half = n.volume_mesh.scale.z
n.energy = n.max_energy
await get_tree().physics_frame
var full = n.volume_mesh.scale.z
n.queue_free()
return {'half': snapped(half, 0.01), 'full': snapped(full, 0.01)}
"@ }
```

Expected: `full` ≈ `9.0`, `half` ≈ `4.5` — the volume is exactly the throw, so the player reads charge off the size.

- [ ] **Step 8: Headless check, delete scaffolding, commit**

```bash
git add world/lamp.gd world/lamp.tscn world/lamp_area.tscn
git commit -m "feat(lamp): additive light volume, no fog required

Unshaded additive mesh scaled to current_throw(), hidden when dead. Adds
glow in the air without illuminating any geometry, so the room stays as
dark as it was. Volumetric fog was rejected: its quality knob lives in
project.godot, which is off-limits."
```

---

### Task 7: Place the three fixture types and update the design record

**Files:**
- Modify: `levels/test_room.tscn` — three `lamp_area.tscn` instances
- Modify: `docs/DESIGN.md`, `docs/DECISIONS.md`, `docs/TUNING.md`, `docs/STATE.md`

**Interfaces:**
- Consumes: everything above
- Produces: nothing code-facing

**Placement.** Put the three next to the existing omni lamps rather than replacing them — side by side is the only way to judge whether the new forms read. `test_room.tscn`'s ceiling and existing lamps are around `y ≈ 5`; mount the fixtures just under the ceiling, rotated so their local **−Z faces down** (an `AreaLight3D` emits along −Z, so an unrotated one fires sideways). A −90° rotation about X does it: `transform = Transform3D(1, 0, 0, 0, 0, -1, 0, 1, 0, x, y, z)`.

| name | `area_size` | m² | `max_energy` |
|---|---|---|---|
| `LampSmallSquare` | `Vector2(0.6, 0.6)` | 0.36 | 1.08 |
| `LampTube` | `Vector2(3.0, 0.2)` | 0.6 | 1.8 |
| `LampBigSquare` | `Vector2(1.0, 1.0)` | 1.0 | 3.0 |

- [ ] **Step 1: Write the failing check**

`verify_task7.ps1`:

```powershell
Send-Godot 'eval' @{ code = @"
var out = []
for l in get_tree().get_nodes_in_group('lamps'):
  out.append({'name': l.name, 'class': l.get_class(), 'area': snapped(l.emitter_area(), 0.01), 'max_energy': snapped(l.max_energy, 0.01), 'aims_down': l.global_transform.basis.z.y > 0.9})
return out
"@ }
```

- [ ] **Step 2: Run it and watch it fail**

Expected NOW: only `OmniLight3D` entries — no `AreaLight3D` in the scene.

- [ ] **Step 3: Add the three instances to `levels/test_room.tscn`**

Add the ext_resource:

```
[ext_resource type="PackedScene" path="res://world/lamp_area.tscn" id="7_area"]
```

And three instances, choosing `x`/`z` positions inside the room and clear of the existing lamps, with `y` just under the ceiling:

```
[node name="LampSmallSquare" parent="." instance=ExtResource("7_area")]
transform = Transform3D(1, 0, 0, 0, 0, -1, 0, 1, 0, -6, 4.9, -6)
area_size = Vector2(0.6, 0.6)

[node name="LampTube" parent="." instance=ExtResource("7_area")]
transform = Transform3D(1, 0, 0, 0, 0, -1, 0, 1, 0, 0, 4.9, -6)
area_size = Vector2(3, 0.2)

[node name="LampBigSquare" parent="." instance=ExtResource("7_area")]
transform = Transform3D(1, 0, 0, 0, 0, -1, 0, 1, 0, 6, 4.9, -6)
area_size = Vector2(1, 1)
```

Open `test_room.tscn` in the editor afterwards and nudge the positions so nothing intersects a wall or a column — the numbers above are a starting grid, not measured placements.

- [ ] **Step 4: Run the check and watch it pass**

Expected: three `AreaLight3D` entries with `area` `0.36` / `0.6` / `1.0`, `max_energy` `1.08` / `1.8` / `3.0`, and `aims_down` = `true` on all three. **If `aims_down` is `false`, the rotation is wrong and the fixture is lighting a wall.**

- [ ] **Step 5: Update `docs/DESIGN.md`**

Edit in place; do not rewrite the file.

> **Read `DESIGN.md` before writing anything here.** Several of these edits were made on 2026-07-31,
> after this plan was written — the `R` re-frame and composition rule 8 are already in the file, and
> the atom vocabulary has been rewritten into **graph language**. Verify each item below and skip
> the ones already done rather than duplicating them.
>
> **Use the current vocabulary, not the old one.** The water words are retired (`DECISIONS.md`
> §Структура): **узел** (a lamp), **связь** (perception edge), **остров** (connected component),
> **гнездо** (a node with a body drinking — a STATE, not a placeable), **трасса** (the line a body
> actually walks), **карман** (dark AND off every current трасса), **срез** (geometry placed to break
> a связь), **слепой узел**. Writing «русло» or «заводь» here would undo that pass.

- **§Симуляция** — add the emitter paragraph: a lamp has an emitting surface with size, `max_energy` derives from its area, `r` deliberately does not (it would break `d > r` on large fixtures).
- **§Симуляция** — replace the difficulty sentence «Сложность = отношение `(существ × d)` к `(ламп × r)`» with the two-knob version: **направление** = `(существ × d)` vs `(ламп × r)`, **темп** = суммарная площадь излучателей. Name that the second knob is the one the player can see.
- **The `R` paragraph** — re-frame as a conservative bound rather than the level's main dial. **Likely already done — check first.**
- **§Правила композиции** — the fixture vocabulary (building light is rectangular, Svetovik is a sphere, a tube lights a strip so a трасса can be drawn with light and a карман becomes authorable without a column) is **rule 8 and likely already present — check first.**
- **§Словарь атомов уровня** — add nothing. It was rewritten on 2026-07-31 and already carries the emitter model.
- **§Глоссарий in `CLAUDE.md`** — add `излучатель` → `emitter`, `площадь излучателя` → `emitter_area`, `узел` → `node` (a lamp), `трасса` → the body's walked path, `карман` → a dark spot off every трасса.

- [ ] **Step 6: Update `docs/DECISIONS.md`**

Append these, in the existing «что — почему отвергнуто» format:

- **Объёмный туман как механизм читаемости света** — rejected. Its quality/cost knob is `rendering/environment/volumetric_fog/volume_size` in ProjectSettings, and `project.godot` cannot be edited, so it would be an expensive system with no tuning. Replaced by an additive mesh, which additionally authors its falloff as a texture and illuminates nothing. Fog remains welcome later as garnish on already-readable light.
- **NB: аддитивный объём — это не воскресшее «Послесвечение».** Same section as the ember NB. That rejection was a shader system where surfaces react to light they had been under; this is a light source drawing its own present extent, no shader, no surface involvement.
- **Масштабирование `r` вместе с площадью** — rejected by arithmetic. Time-to-kill `A·k / (d − A·ρ)` goes negative on a large enough fixture, making it unkillable and breaking the mandatory `d > r`. Capacity scales with size; refill rate does not.
- **Поднять `spill_rays` ради маленьких пятен** — rejected. It charges every creature on every scan for a problem only small pools have. Replaced by `bright_point()`: the lamp offers the centre of its own pool, one ray, in the cheap path.
- **`max_energy` как @export рядом с выводом из площади** — rejected. Two ways to say one thing, one of which silently loses. Per-lamp tuning goes through `energy_density`.

- [ ] **Step 7: Update `docs/TUNING.md`**

- Add a dated `2026-07-31` line with `energy_density = 3.0`, `point_emitter_area = 1.0`, `area_range = 9.0`, and the three `area_size` values with their derived wells and time-to-kill. State plainly that feel is **not** judged — only measured.
- Note that the tube's width is a gameplay number: `3.0 × 0.05` (bare tube) yields ~1.1 s of life; author to the diffuser's width, not the glass.
- **Mark the orientation table at the top of the file as pre-07-30.** It predates the sight rewrite, and the 07-30 entry already says earlier lines no longer measure the same thing — but that table is the first thing a reader sees and carries no marker.
- Log the thrown Svetovik's `omni_range = 15.0`, inherited from `lamp.tscn`'s default, versus 7.64–9.63 on the wall lamps. It is the largest light in the game and that is currently recorded nowhere.

- [ ] **Step 8: Update `docs/STATE.md`**

Add to **§Implemented, awaiting in-editor confirmation** — not to §Confirmed. Nothing in this plan has been seen on screen. List the editor checks from the spec's §Что проверяется в редакторе, and flag the two rendering unknowns explicitly: whether an `AreaLight3D` reads at 480×270, and what its always-on soft shadow (`renderer_scene_cull.cpp:1795`) does to the ordered dither.

- [ ] **Step 9: Headless check, delete scaffolding, commit**

```bash
git add levels/test_room.tscn docs/
git commit -m "feat(levels): three AreaLight3D fixture types in test_room + design record

Small square, tube, big square beside the existing omni lamps for
comparison. DESIGN.md gains the emitter model and splits difficulty into
direction (rates) and pace (total emitter area); R is re-framed as a
conservative bound rather than the level's main dial."
```

---

## After the plan

Everything here is parse-verified and measurement-verified. **None of it is feel-verified or look-verified** — that is Maksim's editor pass, and `STATE.md` must keep it in §Implemented until he has done it.

Deferred by the spec, not forgotten:
- Round fixture via `area_texture`
- Fourth type (2 m² rectangle) — when a floor needs a 15-second anchor
- `SpotLight3D` as a surgical beam
- Volumetric fog as garnish over already-readable light
