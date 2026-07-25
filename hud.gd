extends Control

## Screen overlay: a center crosshair dot (highlights when aiming at a grabbable)
## and a bottom-center throw-strength bar shown only while charging. Everything is
## drawn in _draw() — no texture assets, PS1-minimal. The player pushes state in
## via set_target_highlight / set_charge / hide_charge.

@export var dot_radius := 2.5
@export var dot_highlight_radius := 5.0
@export var dot_color := Color(0.85, 0.85, 0.85, 0.9)
@export var dot_highlight_color := Color(0.4, 1.0, 0.5, 1.0)

@export var bar_size := Vector2(260, 14)
@export var bar_bottom_margin := 56.0
@export var bar_bg_color := Color(0, 0, 0, 0.5)
@export var bar_fill_color := Color(0.9, 0.75, 0.3, 1.0)

var _highlight := false
var _charging := false
var _strength := 0.0

func set_target_highlight(on: bool) -> void:
	if on == _highlight:
		return
	_highlight = on
	queue_redraw()

func set_charge(strength: float) -> void:
	_strength = clampf(strength, 0.0, 1.0)
	_charging = true
	queue_redraw()

func hide_charge() -> void:
	if not _charging:
		return
	_charging = false
	queue_redraw()

func _draw() -> void:
	var center := size * 0.5

	# Crosshair dot.
	if _highlight:
		draw_circle(center, dot_highlight_radius, dot_highlight_color)
	else:
		draw_circle(center, dot_radius, dot_color)

	# Throw-strength bar (only while charging).
	if _charging:
		var origin := Vector2(center.x - bar_size.x * 0.5, size.y - bar_bottom_margin)
		draw_rect(Rect2(origin, bar_size), bar_bg_color)
		var fill := Vector2(bar_size.x * _strength, bar_size.y)
		draw_rect(Rect2(origin, fill), bar_fill_color)
