# Claude Project Profile: Null Spore (Нулевая Спора)

## What this is
- First-person light immersive sim / atmospheric horror. Short.
- Setting: an infinitely growing biomechanical megastructure; the player descends toward its heart.
- Aesthetic: PS1-era retro — low-poly, low-res, heavy contrast, fog.
- Engine: Godot 4.x (currently 4.7.1), Forward+ renderer, GDScript only. No Godot 3 syntax, ever.

## Design shape (this constrains what code is allowed to do)
- **Authored spine** (the descent, act structure, finale) + **systemic half** (creatures, light, the decay of every state).
- **Core loop:** read the room's light → decide what to change → throw → the room's creatures re-flow along the new gradient → the change decays on its own → read the room again.

### The Creature Law — HARD RULE, enforce in code
- Creatures **do not know the player exists.** No patrol points, no reaction to footstep noise, no line of sight to the player, no alerted / searching / forgot states, no awareness meter.
- A creature is **a function of light.** It flows along the illumination gradient toward the nearest active light. Its state lives **in the room**, not in its head.
- If a requested task would give a creature perception of the player, **STOP and flag it.** That reintroduces the entire cost of the stealth genre, which is exactly the cost this rule exists to avoid. Do not quietly add player-detection because it seems natural.

### Player verbs — CLOSED, do not add verbs
- Movement: run, crouch, jump, mantle, lean.
- pick — take a mushroom off a wall or floor.
- throw — throw a held mushroom.

### Mushroom types (what gets thrown)
- Svetovik — sticks to a surface, emits light. Dies unpredictably.
- Svetoed — sticks to a light source, kills it. Releases unpredictably.

### Time is never a constant
- Anything time-based (a light dying, a Svetoed releasing, decay) takes a **range**, never a fixed number. Use `randf_range()` / `randi_range()`, not a magic constant. A round timer ("burns for exactly 10s") kills partial readability and turns anxiety into bookkeeping.

## Workflow (how Claude Code is used on this project)
- Maksim is a senior frontend engineer (React/TS/Next.js), new to Godot, game loops, and 3D. He designs the logic in plain language and operates the editor; Claude Code implements scripts.
- Full implementations are fine when they earn their place — but always paired with the architectural reasoning, never a blob to rubber-stamp. He reads and reviews every line and builds the Godot model by modifying output by hand.
- Prefer the smallest modular change that answers the current question. Explain the *why* and the pattern, not just the diff.
- When touching a scene: say which node the script attaches to, which scene it belongs in, and how signals connect. No "just paste this."

## Architecture principles
- **No premature abstraction. Smallest thing that works now.** Add a named signal for when to revisit, not the abstraction itself.
- No `.tres` Resource files until 2+ things genuinely share a shape.
- No managers, singletons, autoloads, event buses, or folder taxonomies until the build demands them.
- Prefer **duck-typing over inheritance**: check `has_method("...")` instead of introducing a shared base class.
- "Nodes manage their children, signals notify their parents." Avoid `get_node("../../../X")`. Use unique names (`%Name`), `@export` references, or signals.
- Keep player-owned state (grab / gesture) separate from object-owned state (pull progress). They have different lifecycles.

## GDScript / Godot 4 style
- Godot 4.x only. Never reference Godot 3 APIs.
- Nodes: `CharacterBody3D` (not `KinematicBody3D`), `Node3D` (not `Spatial`). Use `position` (not `translation`).
- Syntax: `@onready`, `@export`, `await`. Never `onready` / `export` / `yield`.
- Signals: past-tense `snake_case` (`light_died`, `mushroom_picked`, `gesture_released`).
- Naming:
  - Classes: `PascalCase` (`class_name Svetovik`)
  - Vars / functions: `snake_case` (`@export var light_lifetime_min: float`)
  - Constants: `SCREAMING_SNAKE_CASE` (`const FOG_FAR = 80.0`)
- Renderer: Forward+ by default. Do not switch to Compatibility until the profiler produces numbers. Volumetric fog requires Forward+.
- **Fog note:** depth fog raises the floor of darkness and fights with shadows. Keep this in mind whenever fog and contrast come up together.

## Commands
- Run game: `godot --path .`
- Run headless: `godot --headless --path .`
- Export: `godot --headless --path . --export-release "Linux/X11"` (adjust preset name)

## Engine source reference
- The Godot 4.7.1 source is vendored at `.godot-source/`. Consult it for exact API signatures and built-in class internals instead of guessing — training data may lag 4.7.1.
