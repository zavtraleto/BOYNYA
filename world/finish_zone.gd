extends Area3D

## The floor's exit. Walk into it and the floor restarts (for now).
##
## Detection is goal-side by design: this is not a creature, so the player-side-detection
## invariant (which is about creature contact) doesn't apply. The area's collision_mask is the
## PLAYER layer only, so `body_entered` can fire for nothing else — the callback needs no test
## to identify the body.
##
## SEAM: today reaching the exit just reloads the current scene. When floor-swapping exists
## (DESIGN.md §Этажи — a hatch is a hole and a transition to the next level), this is where the
## next floor loads instead. Kept as one call site so that change lands in one place.

func _ready() -> void:
	body_entered.connect(_on_body_entered)

func _on_body_entered(_body: Node) -> void:
	# Deferred for the same reason as the player's death path: `body_entered` fires during the
	# physics flush, and rebuilding the whole tree mid-step is unsafe. `call_deferred` runs it
	# once the frame settles. Reload rebuilds every node from its authored state — a clean floor.
	get_tree().call_deferred("reload_current_scene")
