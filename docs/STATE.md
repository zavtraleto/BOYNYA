# Build state

Updated by Claude Code when a slice is confirmed working in the editor.
Only list what has been run and seen. Prompted ≠ built. Built ≠ confirmed.

## Confirmed in engine

- Graybox megastructure hall — columns, `WorldEnvironment` fog, retro low-res render
- `CharacterBody3D` + camera, walking, jump (jump slated for removal)
- Dark scene — ambient at zero, point light with shadows
- Throw — a ball (mushroom) leaves the hand and lands
- Creature — `CharacterBody3D` capsule, drives in a straight line at the nearest active light
- `pick` — RayCast from camera, E → `queue_free()`
- Pull-gesture slice 1 — gesture state machine, progress accumulation, drain on release
  (built for the previous game; survives only if it becomes mushroom-picking)
- Light economy, lamp side — `lamp.gd` is a well: `energy` drains when a drinker reports
  its draw and regenerates at `r`; hysteresis relight (dark at `energy 0`, relights only
  past `relight_fraction`); `energy` drives intensity **and** range together. Works on
  `OmniLight3D` and `SpotLight3D`. Live/dead split across two groups (`"lamps"` all,
  `"lights"` lit-only)
- Visible light source — each lamp carries an emissive orb the lamp dims/hides in lockstep
  with `energy`; per-instance material so lamps dim independently
- Svetovik = battery — `regen_rate 0`, drains only when drunk (no self-discharge), dims
  out and frees itself at `energy 0`; the old lifetime timer is gone
- Debug scaffolding (prototype-only, retire with creatures) — K drains / L refills the
  lamp under the crosshair (angular pick, no collider needed)

## Next slice — the light economy

The gate on everything else. The lamp side is confirmed; the creature side is what remains.

1. ✅ `energy` on a light source: drains per drinker at `d`, regenerates at `r`, `d > r`
2. ✅ `energy` drives range and intensity (plus visible source; Svetovik = battery)
3. Creature: drinking / seeking / wall-following, switching on `energy == 0` and on visibility
4. Sound marker on the starving state
5. Contact with a creature → death → floor restart

Note: creatures don't yet call `drink()` — the debug K key stands in for a drinker until
they do. The lamp's `drink(rate)` interface is what the creature will use.

Test scene: a П-shaped or ring corridor, four lamps, two creatures, one entrance, one exit.

**Question it answers:** is it interesting to just watch the floor live, before throwing anything?

## Not started

- Svetoed
- Creature line-of-sight check within radius R
- Wall-following via collision query
- Per-floor Svetovik limit (required, not optional — currently unlimited for prototyping only)
- Floor swapping / autoload / hatch transition
