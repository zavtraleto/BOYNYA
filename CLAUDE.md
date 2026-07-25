# Null Spore — project instructions

Short first-person atmospheric horror. Godot 4.7.1, GDScript only, Forward+. PS1-era retro look: low-poly, low-res, heavy contrast, fog.

Design model: `docs/DESIGN.md`. Build state: `docs/STATE.md`. Rejected approaches: `docs/DECISIONS.md`. Balance log: `docs/TUNING.md`. Read them when the task touches gameplay — they are not loaded automatically.

---

## Invariants — violating these means the change is wrong

**Creatures do not perceive the player.** No reference to the player node in creature scripts. No raycast toward the player, no distance-to-player check, no noise or footstep response, no alerted / searching / forgot states, no awareness meter. A creature is a function of light only.

**A creature has exactly three states:** drinking at a source, seeking a visible source, wall-following when nothing is visible. Do not add a fourth.

**The verb set is closed:** throw Svetovik, throw Svetoed, pick, walk, run. Do not add verbs — including jump, crouch, mantle, lean — even if a task seems to imply one.

**Time is never a constant.** Anything time-based takes a range via `randf_range()` / `randi_range()`. No magic `10.0` lifetimes.

**Creature navigation stays dimension-agnostic.** Wall-following resolves via collision query, never a hardcoded axis or assumed flat floor. Vertical levels are planned later; do not bake flatness in.

**Light does not cross floors.** A creature only ever queries light sources on its own floor. A hatch is a hole and a transition to the next level — not a light channel. Never implement light propagation, visibility, or creature awareness between floors, and never let a light query reach outside the current floor's scene.

If a task cannot be done without breaking one of these, stop and say which invariant is in the way. Do not quietly work around it.

---

## Simulation model

The floor runs without the player. Do not script events; let these rules produce them.

1. A lamp is a **well**: `energy` regenerates at rate `r` when nothing drinks from it.
2. Each drinking creature removes `d` per second. `d > r`, so any drinker eventually kills its lamp. Multiple drinkers stack.
3. `energy` drives the light's range and intensity. A refilling lamp reaches nearby creatures first, distant ones later.
4. `energy == 0` → the light is dead, its drinkers are starving.
5. A starving creature that sees a live source within radius `R` by line of sight walks to it and parks. Seeing none, it wall-follows.
6. Sated creatures are silent. Starving creatures emit sound — this is the player's only sensor in a blackout.

A thrown Svetovik is a **battery**, not a well: finite charge, no regeneration. A Svetoed drains its host's regeneration too, so the well does not refill while it holds.

Contact with a creature kills the player and restarts the floor. Floors are short — target 2–3 minutes — because waiting out a blackout is a legitimate strategy and must not be punished by a long replay.

Difficulty is tuned by the ratio `(creatures × d)` to `(lamps × r)`, by starting lamp charges, and by **how many Svetoviks the player carries**. Not by adding mechanics per floor. Svetoviks are currently unlimited for prototyping only — a per-floor limit is planned and is a primary difficulty knob, so do not build anything that assumes an infinite supply.

---

## Glossary

Design docs are in Russian; code is always English. Use exactly these identifiers so the two vocabularies stay aligned.

| Design term (RU) | Code |
| --- | --- |
| Световик | `Svetovik` |
| Светоед | `Svetoed` |
| колодец / заряд лампы | `energy` |
| скорость выпивания | `d` |
| скорость восстановления | `r` |
| радиус видимости света | `R` |
| гнездо | `nest` |
| этаж | `floor` |
| люк | `hatch` |

Do not invent synonyms (`LightMushroom`, `Glowball`, `Lantern`). If a new design term needs a code name, add it to this table in the same change.

---

## Architecture

- **Smallest thing that works now.** Add a named signal marking where to revisit, not the abstraction itself.
- No `.tres` Resource files until 2+ things genuinely share a shape.
- No managers, singletons, event buses, or folder taxonomies until the build demands them. Autoloads are expected eventually for floor swapping — do not add one before floors exist.
- Prefer duck-typing over inheritance: `has_method("...")` instead of a shared base class.
- Nodes manage their children; signals notify their parents. Avoid `get_node("../../../X")` — use `%UniqueName`, `@export` references, or signals.
- Keep player-owned state separate from object-owned state. They have different lifecycles.
- Light sources expose their state through their own node. Creatures query the world for lights; lights do not know about creatures.

---

## GDScript / Godot 4 style

- Godot 4.x only. Never Godot 3 APIs.
- Nodes: `CharacterBody3D` (not `KinematicBody3D`), `Node3D` (not `Spatial`). Use `position`, not `translation`.
- Syntax: `@onready`, `@export`, `await`. Never `onready` / `export` / `yield`.
- Signals: past-tense `snake_case` — `light_died`, `mushroom_picked`, `creature_starved`.
- Classes `PascalCase` (`class_name Svetovik`), vars and functions `snake_case`, constants `SCREAMING_SNAKE_CASE`.
- Prefer connecting signals in code: `signal_name.connect(_on_callback)`. If the editor is better, walk through the GUI steps explicitly.
- Renderer: Forward+. Do not switch to Compatibility until the profiler produces numbers. Volumetric fog requires Forward+.
- Depth fog raises the floor of darkness and fights with shadows. Flag this whenever fog and contrast are touched together.

---

## Working with Maksim

Senior frontend engineer (React/TS/Next.js), new to Godot and 3D. He designs the logic in plain language, operates the editor, and reads every line before accepting it.

- Full implementations are fine when they earn their place, but always paired with the reasoning — never a blob to rubber-stamp.
- When touching a scene, say which node the script attaches to, which scene it belongs in, and how signals connect. No "just paste this."
- Prefer the smallest modular change that answers the current question.

---

## Documentation upkeep

- Confirmed a slice in the editor → update `docs/STATE.md`.
- Changed balance numbers → append a dated line to `docs/TUNING.md` with the values and what changed in feel.
- Rejected an approach for architectural or design reasons → append to `docs/DECISIONS.md`.
- Changed a mechanic → edit `docs/DESIGN.md` in the same change. Edit in place; do not rewrite the file wholesale.

---

## Commands

- Run: `godot --path .`
- Headless: `godot --headless --path .`
- Export: `godot --headless --path . --export-release "Linux/X11"`

Godot 4.7.1 source is vendored at `.godot-source/`. Consult it for exact API signatures instead of guessing — training data may lag 4.7.1.
