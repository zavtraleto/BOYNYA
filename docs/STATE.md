# Build state

Updated by Claude Code when a slice is confirmed working in the editor.
Only list what has been run and seen. Prompted ≠ built. Built ≠ confirmed.

## Confirmed in engine

- Graybox megastructure hall — columns, `WorldEnvironment` fog, retro low-res render
- `CharacterBody3D` + camera, walking. **Note:** jump + ledge-mantle are still live in
  `player.gd` / `player.tscn` (`State` enum `HANGING`/`MANTLING`, `LedgeDetector`,
  step-up assist). `DECISIONS.md` §Движение and the CLAUDE.md closed-verb-set both mark
  the extra movement verbs for removal after the loop — that removal is not done yet.
- Dark scene — ambient at zero, point light with shadows
- Throw (two-stage) — take a mushroom out of the pocket into the hand (keys 1/2), then
  throw; a Svetovik leaves the hand and lands
- Light economy, lamp side — `lamp.gd` is a well: `energy` drains when a drinker reports
  its draw and regenerates at `r`; hysteresis relight (dark at `energy 0`, relights only
  past `relight_fraction`); `energy` drives intensity **and** range together. Works on
  `OmniLight3D` and `SpotLight3D`. Live/dead split across two groups (`"lamps"` all,
  `"lights"` lit-only)
- Visible light source — each lamp carries an emissive orb the lamp dims/hides in lockstep
  with `energy`; per-instance material so lamps dim independently
- Svetovik = battery — `regen_rate 0`, drains only when drunk (no self-discharge), dims
  out and frees itself at `energy 0`; the old lifetime timer is gone
- Pocket inventory (confirmed 2026-07-28) — per-floor stock `svetovik_pocket` /
  `svetoed_pocket` set on the floor scene; hands start EMPTY; take out with 1/2 into the
  right/left hand, then throw from the hand; bottom-left HUD counter (`hud.gd`); debug
  key M toggles infinite auto-supply (pocket never drains). This **is** the per-floor
  Svetovik limit (finite starting stock); how it replenishes mid-floor is still open.
- Svetoed — throw path wired (left hand, right-click): take out with 2, lock onto the lit
  lamp under the crosshair within `svetoed_aim_cone` and home to it, else fall inert on a
  whiff (`svetoed.gd`, `player._throw_svetoed` / `_aimed_lit_light`). Take-out + throw ran
  in the 07-28 pocket pass; the homing-and-draining-a-lamp behaviour is not separately
  logged as confirmed yet.
- Debug scaffolding (prototype-only, retire with creatures) — K drains / L refills the
  lamp under the crosshair (angular pick, no collider needed)
- Creature brain (confirmed 2026-07-27) — three states (seeking / drinking /
  wall-following), a function of light only, never references the player. Sees the nearest
  visible live light where its `sense_radius` overlaps the lamp's `current_reach()` (two
  circles) with a clear ray into the lit region — occluded by geometry, won't target a
  lamp behind a column; re-scans on a jittered `randf_range(0.2, 0.5)s`. Drinks via
  `lamp.drink(d)` (draws stack, `d > r` so lamps die, dead ones leave `"lights"` and it
  re-routes). Wall-follows by forward-until-geometry + right-hand rule when nothing is
  visible, slower in the dark via `move_speed_in_darkness` (now wired in WANDERING).
  Collision layers split `world` / `creatures` / `player` so sight rays hit only geometry
  (never the player — no reference needed)
- Bounded creature test room (`levels/test_room.tscn`) — walls, columns, a divider for
  occlusion, lamps + creatures; `main.tscn` = Player + room

## Next slice — the game loop

The economy runs on its own. Remaining player-facing pieces before the floor is a *game*:

1. ✅ `energy` on a light source: drains per drinker at `d`, regenerates at `r`, `d > r`
2. ✅ `energy` drives range and intensity (plus visible source; Svetovik = battery)
3. ✅ Creature: seeking / drinking / wall-following, switching on `energy == 0` and on
   line-of-sight visibility within `R`
4. ✅ (code) Sound marker on the starving state (sated = silent, hungry = noisy) — built as a
   parametric audio layer, see §Implemented, awaiting in-editor confirmation. Feel not judged yet.
5. Contact → death → floor restart — **implemented, awaiting in-editor confirmation.**
   Player-side `KillZone` `Area3D` (mask = creatures) reloads the scene on contact; a
   `Finish` `Area3D` at the far end of `test_room` reloads on player entry. One mechanism:
   `get_tree().reload_current_scene()` resets player position, pocket stock, every creature
   to its spawn, and lamp energy in a single call. `died` signal seam for a future
   fade/sound. → move to ✅ once verified in the editor.

**Question it answers:** is it interesting to just watch the floor live, before throwing
anything? — tuned in `test_room.tscn` (lamp/creature counts + `d/r/R`).

## Implemented, awaiting in-editor confirmation

- PS1-картинка: крупные пиксели + квантование цвета + упорядоченный дизеринг (2026-07-30) — новая
  папка `rendering/`, один узел `retro_post.tscn` (CanvasLayer, `layer 0`) в `scenes/main.tscn`.
  Крупные пиксели даёт **движок**, а не шейдер: `Viewport.SCALING_3D_MODE_NEAREST` +
  `scaling_3d_scale = 1/pixel_size` — 3D действительно рендерится в 480×270 и растягивается
  nearest-соседом, значит свет, тени, туман и glow считаются в низком разрешении. Свойства
  вьюпортные, поэтому `project.godot` не тронут. Шейдер на `ColorRect` читает кадр через
  `hint_screen_texture` и квантует цвет с 4×4 Байером, по одному порогу на **отрисованный**
  пиксель. `layer 0` держит проход ниже HUD (`layer 1`), так что прицел и счётчик кармана
  остаются чёткими и неквантованными. В `test_room.tscn` убран AgX-тонемап (`tonemap_mode`
  теперь `0`, Linear) — плёночная кривая гасит насыщенность и съедает «области цвета» до того,
  как квантователь их увидит.
  Проверено измерением в работающей игре: `scaling_3d_mode = 5`, `scale = 0.25`,
  `render_size = (480, 270)`, слои `0`/`1`, `tonemap = 0`. **Ощущение не проверено — это пас
  Максима.** → в Confirmed после просмотра в редакторе.

- Уголёк + инертный свет (2026-07-29) — a dead lamp keeps a faint **cold, shadowless** pool
  instead of going fully black (`ember_fraction` now drives cast light too, plus new
  `ember_range` / `ember_color` in `world/lamp.gd`); colour and shadows swap on the lit/dead
  edge in `_switch_look()`. A spent Svetovik explicitly gets `ember_fraction = 0.0`. Creature
  code **unchanged** — dead lamps already leave `"lights"`, and an inert decorative light is a
  plain scriptless `Light3D` that never joins it. Parses and loads headless; feel not verified.
  Design rule it must obey: *marks a node, never reveals a path* (`DESIGN.md` §Симуляция).
  → move to Confirmed and log a `TUNING.md` line once seen in the editor.

- Разгорание Световика в руке (2026-07-29) — доставание перестало быть бесплатным. A Svetovik
  taken out of the pocket is a DEAD lamp for `randf_range(wake_min, wake_max)` seconds — cold,
  shadowless, outside `"lights"`, so creatures cannot perceive it at all; ~2 m of floor, ember
  doctrine. In the last randomised beat the cold glow stutters (the only warning), then it
  ignites at full charge, warm green, back in `"lights"`, pulling like a thrown Svetovik. New
  `entities/throwables/held_svetovik.{gd,tscn}` owns the fuse; new `starts_dark` export in
  `world/lamp.gd`; `svetovik.gd` now builds its lamp in `_ready()` so a thrown one is **alight in
  flight** (changed behaviour — previously dark until it landed). `creature.gd` **unchanged**.
  Also fixed in the same pass: both angle-based aim scans in `player.gd` now skip lights carried
  by the player, or a Svetoed right-click would have locked onto the player's own hand. Parses
  and loads headless; feel not verified. → move to Confirmed and log a `TUNING.md` line once seen
  in the editor.

- Параметрический звук (2026-07-29) — two continuous sources driven by simulation state, plus
  one-shots, on three mixer buses (`default_bus_layout.tres`: `Lamps` / `Creatures` / `Mushrooms`).

  **Lamps** — `world/lamp_audio.gd` on an `Audio` child of every lamp (so static lamps, thrown
  Svetoviks *and* the Svetovik waking in the hand all get it). Hum pitch/volume are a function of
  `energy` through Inspector-editable `Curve` shapes plus separate min/max ranges; a dying lamp also
  grows unsteady (two per-lamp randomised LFOs, `0.7–2.3` Hz + `3.1–5.7` Hz, volume dips only, never
  rises). Ignition and death are one-shots on the existing `light_relit` / `light_died` edges, on
  their own players so neither can cut the other; the hum fades in/out instead of clicking. `lamp.gd`
  gained exactly one line: `is_lit()`. Разгорание in the hand now has the wake-up sound that
  `held_svetovik.gd` reserved a seam for.

  **Creatures** — `entities/creatures/creature_audio.gd` on an `Audio` child. One voice, pitch and
  volume a function of hunger, continuous, never a switch between clips. Hunger is a 0..1 envelope
  owned by the audio component, NOT a value on the creature (see `DECISIONS.md`): `creature.gd`
  gained only `is_drinking()` and a `light_sighted` signal, and still has exactly three states and no
  awareness of the player. Nothing in the audio layer reads the player — distance is 3D attenuation
  only, verified by moving the player 500 m mid-drink and seeing pitch and volume not move at all.

  **Mushrooms** — `entities/throwables/mushroom_audio.gd`, fired by a new `struck_surface` signal on
  `thrown_body.gd` at the FIRST contact (not `came_to_rest`, which can be seconds later).

  **Debug** — F3 toggles a top-right readout of the nearest lamp's charge, curve output, base-vs-final
  pitch and dB, wobble, gate and bus, so a curve problem, an instability problem and a routing
  problem are told apart by eye. Raw-keycode binding, since `project.godot` is not edited.

  Verified by driving the running game over the interaction server: curve non-linearity (`1:9` ratio
  between the top half and the bottom quarter), instability zero at full charge and monotone
  downward, one-shots firing exactly once per edge, the fade never stepping (`0.014` max per frame),
  impact preceding rest by `267` ms, turn-cooldown suppressing retriggers without extending itself.
  **Feel is not verified — that is Maksim's pass.** → move to Confirmed and revisit `TUNING.md` after.

## Not started

- Svetoed homing/drain confirmation in-editor (throw path wired; behaviour not yet logged)
- `pick`-replenishment of the pocket / gribs placed on the floor — how the finite starting
  stock refills mid-floor (`DESIGN.md` §Открытые вопросы)
- Floor swapping / autoload / hatch transition — `Finish` currently just reloads the floor;
  the seam for loading the *next* floor is marked in `world/finish_zone.gd`
