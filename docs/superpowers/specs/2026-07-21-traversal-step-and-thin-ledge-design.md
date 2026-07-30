# Traversal: invisible step-up + thin-ledge mantle

**Date:** 2026-07-21
**Status:** SUPERSEDED (2026-07-29) — the verb set was closed to throw / pick / walk / run
(see CLAUDE.md → Invariants). Step-up, jump, and mantle are no longer part of the design; this
spec is kept only as a record. Do not implement it. Rationale in `docs/DECISIONS.md`.

## Context / problem

Two gaps in the current player traversal (`player.gd` + `ledge_detector.gd`):

1. **No step-up.** Godot's `CharacterBody3D` has no built-in step offset, so any low
   obstacle — a curb, a single stair, debris ~20–30cm — hard-stops the player. Forcing
   a jump over every curb feels wrong; every normal FPS lifts you over these invisibly.
2. **Mantle can't grab thin/floating ledges.** The current detection fires a *forward*
   ray low on the wall face, then probes down for the lip. A thin floating slab (a small
   room's roof, a platform, a table) has nothing solid down low, so the forward ray sails
   underneath it and no ledge is found. The player wants to jump up beside such a roof and
   mantle onto it.

This design supersedes the earlier auto-vault-with-motion path (which played a visible
climb on low edges — the opposite of what's wanted) and revises the mantle detection.

## Traversal tiers (heights measured from the feet)

| Height above feet | Behavior |
|---|---|
| 0 – ~0.35m | **Invisible step-up** — no jump, no animation |
| ~0.35 – 1.0m | Jump on top (jump apex ~1.03m clears it) |
| ~1.0 – 2.5m | **Jump + mantle grab** (now including thin/floating ledges) |

## Mechanism 1 — Invisible step-up (controller stair-stepping)

A silent step-assist in the player's movement code, fully separate from the mantle system.
No visible motion, no per-object collider authoring — works on arbitrary geometry.

- **Knob:** `max_step_height ≈ 0.35` (exported).
- **When:** only while `is_on_floor()` and moving horizontally. Never while airborne.
- **Algorithm** (standard Godot 4 recipe, using `test_move` / `PhysicsTestMotionParameters3D`):
  1. Attempt the normal horizontal move (`move_and_slide`).
  2. If forward progress was blocked by a wall whose top lies within `max_step_height`:
     test-move the body *up* by `max_step_height`, then *forward* by the intended
     horizontal delta, then *snap down*.
  3. If it lands on a valid floor within the step height, accept the stepped-up position;
     otherwise leave the player where the normal move left them (they simply hit the wall).
- **Constraints:** must not add upward velocity (no launching), must preserve horizontal
  velocity, and must not fire on steep walls (only near-vertical low steps).
- **Replaces:** the `_try_auto_vault()` path and the `vault_min_height` / `vault_max_height`
  exports added earlier.

## Mechanism 2 — Down-first mantle detection (thin/floating ledges)

Rewrite `ledge_detector.find_ledge(min_h, max_h)` to look for a *top surface* first
instead of a wall face:

1. **Downward probe.** Cast a ray straight down at `forward_reach` ahead of the player
   (along `-body.global_basis.z`), from `feet + max_h + ε` down to `feet + min_h`. The
   first hit is the candidate **lip** (top surface). This catches wall-tops, tables, and
   thin floating roofs alike, because we look down onto the surface rather than needing to
   hit a tall face at a precise height.
2. **Band check.** Reject if the lip height is outside `[min_h, max_h]`.
3. **Edge confirm + normal.** Fire a short forward ray at `lip.y − edge_probe_drop`
   (~0.15m) to hit the fascia and read the wall normal. Roofs/platforms are real slabs with
   thickness, so this bites reliably.
4. **Fit check.** Unchanged `_is_blocked` capsule shapecast at the stand position, so we
   never promise a climb into a space the player can't occupy.
5. **Return** `hang_position` / `stand_position` / `normal` using the existing `hang_depth`
   math and the height-scaled climb motion already in `_process_mantling`.

Band stays waist→2.5m (`mantle_min_height` 1.0, `mantle_max_height` 2.5). Hang, the
release-to-drop, and the ease-out/height-scaled rise are all unchanged.

## Files to modify

- `player.gd` — replace the auto-vault path with the step-up assist; mantle-grab path and
  tunables otherwise intact.
- `ledge_detector.gd` — rewrite `find_ledge` to the down-first scheme; add `edge_probe_drop`.

## Verification

Build test geometry in `test_floor.tscn` (the current `LedgeBox` is a thin slab floating
1m above the floor — untraversable by design; replace/augment it):

- **Step-up:** a short flight of stairs and a lone ~0.3m curb *resting on the floor* →
  walk into them, player rises invisibly, no jump.
- **Solid mantle:** a solid block with its top at ~1.4m → jump + grab + climb.
- **Thin/floating mantle:** a small room whose roof is a real slab (a few cm thick) with its
  top at ~2.0m → jump up beside it and mantle onto the roof.
- **Regression:** a ~2.4m solid ledge still grabs and reads as a longer climb than the 1.4m one.

Run via the Godot MCP (`run_project` → `get_debug_output` → `stop_project`), confirm no
script errors, then playtest each tier for feel.
