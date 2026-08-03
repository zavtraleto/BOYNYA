# Null Spore — project instructions

Short first-person atmospheric horror. Godot 4.7.1, GDScript only, Forward+. PS1-era retro look: low-poly, low-res, heavy contrast, fog.

Design model: `docs/DESIGN.md`. Build state: `docs/STATE.md`. Rejected approaches: `docs/DECISIONS.md`. Balance log: `docs/TUNING.md`.

**Read `docs/DESIGN.md` before writing or editing creature or light code — `entities/creatures/`, `entities/throwables/` (Svetovik / Svetoed), `world/lamp.gd` — and before changing any `@export` number. Read `docs/TUNING.md` before changing a number that already has a logged value.** Not optional, not "if unclear" — these files are not loaded automatically.

---

## Project layout

```
entities/   gameplay actors: player/, creatures/, throwables/ (svetovik, svetoed)
world/      floor props: lamp, wall_slab, exit, spawn_point
levels/     floor scenes;  scenes/main.tscn is the entry scene
rendering/  screen-space passes: retro_post (big pixels + colour quantization + dithering)
dev/        sandbox stage (dev_floor) — scaffolding, not shipping gameplay; owns its own player, run with F6
docs/       DESIGN · STATE · DECISIONS · TUNING · INBOX · TASKS
```

New gameplay scripts go under `entities/<kind>/` or `world/` — never at the repo root.
(`godot-mcp/` and `mcp_interaction_server.gd` are editor tooling, not game code.)

Never edit `project.godot`, `.godot/`, or `.godot-source/`. If a change seems to require it, say so and stop.

---

## Invariants — violating these means the change is wrong

These are stated as bare rules; the reasoning and the rejected alternatives behind them live in `docs/DECISIONS.md`.

**Creatures do not perceive the player.** No reference to the player node in creature scripts. No raycast toward the player, no distance-to-player check, no noise or footstep response, no alerted / searching / forgot states, no awareness meter. A creature is a function of light only.

**Contact is detected player-side.** The creature has no collision callback referencing the player. The player's own `Area3D` handles the kill.

**Lights do not know about creatures.** A light source exposes its state through its own node. Creatures query the world for lights; the dependency never points the other way.

**A creature has exactly three states:** drinking at a source, seeking a visible source, wall-following when nothing is visible. Do not add a fourth.

**The verb set is closed:** throw Svetovik, throw Svetoed, pick, walk, run. Do not add verbs — including jump, crouch, mantle, lean — even if a task seems to imply one. Throwing is two-stage: take a mushroom out of the pocket (arm) with keys 1/2, then throw. Taking-out is the arming half of the throw verb, not a fourth verb — the pocket is a finite per-floor stock (`svetovik_pocket` / `svetoed_pocket`), the difficulty knob.

**Time is never a constant.** Anything time-based takes a range via `randf_range()` / `randi_range()`. No magic `10.0` lifetimes.

**Creature navigation stays dimension-agnostic.** Wall-following resolves via collision query, never a hardcoded axis or assumed flat floor. Do not bake flatness in.

**Light does not cross floors.** A creature only ever queries light sources on its own floor. An exit is a doorway onto empty space and a transition to the next level — not a light channel. Never implement light propagation, visibility, or creature awareness between floors, and never let a light query reach outside the current floor's scene.

**Never write code that assumes an unlimited supply of Svetoviks.** A per-floor limit is a primary difficulty knob.

---

## When a rule is in the way

If a task cannot be done without breaking an invariant, stop and say which invariant is in the way. Do not quietly work around it.

If something Maksim asks for contradicts this file, ask before doing either. The file may be the thing that is wrong — it is edited as the design moves, not defended. Name the specific line in conflict, say what it would become, and wait. Do not silently follow the request, and do not silently follow the file.

---

## Glossary

Design docs are in Russian; code is always English. Use exactly these identifiers so the two vocabularies stay aligned.

| Design term (RU) | Code |
| --- | --- |
| Световик | `Svetovik` |
| Светоед | `Svetoed` |
| колодец / заряд лампы | `energy` |
| уголёк (свет мёртвой лампы) | `ember` (`ember_fraction` / `ember_range` / `ember_color`) |
| разгорание (Световик просыпается в руке) | `wake` (`wake_min` / `wake_max`, сигнал `ignited`) |
| инертный свет (существа не видят) | plain `Light3D`, no script — never joins `"lights"` |
| скорость выпивания | `d` |
| скорость восстановления | `r` |
| радиус видимости света (`R` = чутьё + свет) | `sense_radius` + `current_reach()` |
| излучатель (светящая поверхность светильника) | `emitter` |
| площадь излучателя | `emitter_area` |
| гнездо | `nest` |
| этаж | `floor` |
| выход (проём + пустота за ним) | `Exit` (`world/exit.tscn`) |

Do not invent synonyms (`LightMushroom`, `Glowball`, `Lantern`). If a new design term needs a code name, add it to this table in the same change.

---

## Architecture

- **Smallest thing that works now.** Add a named signal marking where to revisit, not the abstraction itself.
- Full implementations are fine for a self-contained node. Never a full implementation that also introduces an abstraction the current task doesn't need.
- No `.tres` Resource files until 2+ things genuinely share a shape.
- No managers, singletons, event buses, or folder taxonomies until the build demands them. No autoload until a second floor exists in the scene — the `McpInteractionServer` autoload (`mcp_interaction_server.gd`) is editor tooling and exempt.
- Prefer duck-typing over inheritance: `has_method("...")` instead of a shared base class.
- Nodes manage their children; signals notify their parents. Avoid `get_node("../../../X")` — use `%UniqueName`, `@export` references, or signals.

---

## GDScript / Godot 4

- Nodes: `CharacterBody3D` (not `KinematicBody3D`), `Node3D` (not `Spatial`). Use `position`, not `translation`.
- Syntax: `@onready`, `@export`, `await`. Never `onready` / `export` / `yield`.
- Signals: past-tense `snake_case` — `light_died`, `mushroom_picked`, `creature_starved`.
- Connect signals in code: `signal_name.connect(_on_callback)`. If the editor is genuinely better for a case, walk through the GUI steps explicitly.
- Do not switch off Forward+ until the profiler produces numbers. Volumetric fog requires Forward+.
- Depth fog raises the floor of darkness and fights with shadows. Flag this whenever fog and contrast are touched together.

Godot 4.7.1 source is vendored at `.godot-source/`. Consult it for exact API signatures instead of guessing — training data may lag 4.7.1.

---

## Working with Maksim

Experienced engineer, new to Godot and 3D. He designs the logic in plain language, operates the editor, and reads every line before accepting it.

**Write code to be read and learned from.** Maksim reads every line before accepting it. Code that runs but cannot be followed is not done.

Every new or substantially rewritten script carries:

- **A header block.** What this node *is* in game terms, which scene and which node it attaches to, what it talks to (signals in, signals out, groups it joins or queries), and what it deliberately does not know about — usually an invariant, name it.
- **A why-comment above every non-obvious block** — not every line. Why this approach, what the engine is doing underneath, what would break under the obvious alternative. If the only honest comment restates the line, write no comment.
- **A first-encounter explanation.** The first time a Godot or 3D concept appears anywhere in this project — `_physics_process` vs `_process`, `move_and_slide`, transforms and basis vectors, collision layers vs masks, `@onready` timing, deferred calls, the node lifecycle — explain it from the ground up right there, in full. Later uses assume it. Grep before assuming it was already explained.
- **The pattern named when one appears** — signals as the observer pattern, callables and what a closure captures, duck-typing instead of a base class. Name it and explain it properly. Comparisons to other languages and stacks are welcome when they clarify.

Comments are English, like all code. Design docs stay Russian; the glossary table above is the bridge between the two.

Teaching lives in comments and in the reply. **It never justifies extra code** — no wrapper, no abstraction, no extra node added so a concept has somewhere to live. If a concept has no natural home in the current change, explain it in the reply and leave the code small.

When touching a scene, say which node the script attaches to, which scene it belongs in, and how signals connect. No "just paste this."

**Nothing is done until Maksim confirms it.** After a gameplay change, state exactly what to do in the editor to verify it and what should be observed — expected behaviour and the failure mode that would mean it is wrong.

Use the Godot MCP editor connection to inspect live state, verify a node path, or read an actual property value. Do not use it to make edits Maksim has not seen. Guessing at a node path when the editor is connected is a mistake.

---

## Documentation upkeep

- Confirmed a slice in the editor → update `docs/STATE.md`.
- Changed balance numbers → append a dated line to `docs/TUNING.md` with the values and what changed in feel.
- Rejected an approach for architectural or design reasons → append to `docs/DECISIONS.md`.
- Changed a mechanic → edit `docs/DESIGN.md` in the same change. Edit in place; do not rewrite the file wholesale.

---

## Commands

Run (opens the editor / game): `godot --path .`

Headless compile + scene-load check (no editor) — `godot` is not on PATH, and the binary path is
machine-local, so substitute the real `..._console.exe`:

```
& "<Godot 4.7 _console.exe>" --headless --path . --quit-after 20
```

Clean output = the project parses and all scenes load. This verifies parse/scene-load only — never
gameplay, input, or feel. Maksim confirms feel in the editor himself.

**Since audio exists, "clean" includes two benign shutdown lines** and they are not a regression:

```
WARNING: N ObjectDB instances were leaked at exit
ERROR: M resources still in use at exit   (the looping .wav streams)
```

`--quit-after` kills the process while the lamp hums and creature voices are mid-loop. Godot stops
the players correctly (verified: `playing` is already false by `_exit_tree`), but the
`AudioStreamPlaybackWAV` objects are only reclaimed on the next audio mix callback, which never
arrives before engine cleanup. It is shutdown ordering inside the engine, not reachable from
GDScript, and it does not happen on a normal quit. N and M scale with how many looping sounds were
active, so they are a property of the SCENE, not a fixed pair — measured 2026-08-02:

| scene | N | M | what is looping |
| --- | --- | --- | --- |
| `scenes/main.tscn` (→ `level_1`) | 8 | 3 | 3 lamp hums + 1 creature voice |
| `dev/dev_floor.tscn` | 13 | 3 | 4 lamp hums + 3 creature voices |

Run a non-entry scene by naming it: `... --headless --path . res://dev/dev_floor.tscn --quit-after 120`.
**Anything else in the output is real.** One exception that is not: `McpInteractionServer: Failed to
listen on port 9090` just means the editor is already open and holding the port.
