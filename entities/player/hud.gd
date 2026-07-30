extends Control

## Screen overlay: a center crosshair dot, a bottom-left pocket counter, and an optional
## top-right audio debug block. Everything is drawn in _draw() — no texture assets, PS1-minimal.
## The Player owns this node and pushes values down with set_counts() / set_lamp_debug(); we never
## reach back up to it. That direction is the rule, not a habit: a HUD that reaches upward has to
## know what it is attached to, and stops being reusable the moment anything else wants one.

@export var dot_radius := 2.5
@export var dot_color := Color(0.85, 0.85, 0.85, 0.9)

@export_group("Pocket counter")
@export var text_color := Color(0.8, 0.8, 0.8, 0.85)
@export var font_size := 16
@export var margin := 16.0          ## inset from the bottom-left corner, in pixels
@export var line_height := 20.0     ## vertical gap between the two lines

@export_group("Audio debug")
@export var debug_color := Color(0.55, 0.85, 0.6, 0.9)  ## green so it never reads as game UI
@export var debug_font_size := 14
@export var debug_width := 260.0    ## reserved width of the top-right block, in pixels

# Pocket stock the Player last pushed to us. -1 = not set yet (draw nothing until told).
var _svetovik := -1
var _svetoed := -1
var _auto_supply := false           ## debug flag: annotate the readout when infinite supply is on

# Audio debug block. Empty = off; the Player stops pushing when the toggle is off, and we simply
# stop drawing. No visibility flag of our own — one source of truth for "is it on", and it lives
# with the thing the player actually toggles.
var _lamp_debug: Dictionary = {}

## Called by the Player whenever the pocket changes. We only store and request a redraw — Control
## repaints lazily, so _draw() runs on the next frame with the new numbers.
func set_counts(svetovik: int, svetoed: int, auto_supply: bool = false) -> void:
	_svetovik = svetovik
	_svetoed = svetoed
	_auto_supply = auto_supply
	queue_redraw()

## Called by the Player every frame while the audio debug toggle is on, and once with an empty
## dictionary when it goes off. Same contract as set_counts(): store, ask for a repaint, done.
func set_lamp_debug(data: Dictionary) -> void:
	_lamp_debug = data
	queue_redraw()

func _draw() -> void:
	draw_circle(size * 0.5, dot_radius, dot_color)
	_draw_lamp_debug()

	if _svetovik < 0:
		return   # Player hasn't reported yet — nothing to show

	# Default engine font, no asset needed. In auto-supply the count is meaningless (the pocket
	# never drains), so show an infinity marker instead of a frozen number.
	var font := ThemeDB.fallback_font
	var sv := "inf" if _auto_supply else str(_svetovik)
	var se := "inf" if _auto_supply else str(_svetoed)
	# Two baselines stacked up from the bottom-left corner. draw_string positions text by its
	# baseline (bottom of the glyphs), so the lower line sits at size.y - margin.
	var bottom := size.y - margin
	draw_string(font, Vector2(margin, bottom - line_height), "Svetovik  " + sv, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)
	draw_string(font, Vector2(margin, bottom), "Svetoed   " + se, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)

## The audio diagnostic block, top-right. Audio is close to impossible to debug by ear — a hum that
## sounds wrong could be the curve, the instability, the fade envelope or the bus routing, and all
## four fail the same way from the listener's chair. So each is shown separately:
##
##   charge / shape   — is the CURVE doing what you drew? shape is the curve's own output, before
##                      any range is applied, so a flat shape at charge 0.2 is a curve problem and
##                      nothing else.
##   base vs final    — the gap between them IS the instability. If final tracks base exactly, the
##                      wobble is not reaching the mixer; if they diverge at full charge, the
##                      instability curve is not zeroed at x=1.
##   gate             — the fade envelope. Should sit at 1.00 on a live lamp and ramp, not jump.
##   bus / playing    — routing. A perfect set of numbers with `playing false` or the wrong bus
##                      name is the one failure that produces total silence.
func _draw_lamp_debug() -> void:
	if _lamp_debug.is_empty():
		return
	var font := ThemeDB.fallback_font
	var x := size.x - debug_width - margin
	var y := margin + debug_font_size

	# String.format-style "%" works as in C / Python here. `%-8s` left-pads a label to a fixed
	# width so the numbers form a column the eye can scan while they change.
	var lines := [
		"[F3] LAMP AUDIO",
		"%-8s %s" % ["node", _lamp_debug.get("name", "?")],
		"%-8s %.1f m" % ["dist", _lamp_debug.get("distance", 0.0)],
		"",
		"%-8s %.3f" % ["charge", _lamp_debug.get("charge", 0.0)],
		"%-8s %.3f" % ["shape", _lamp_debug.get("shape", 0.0)],
		"",
		"%-8s %.3f  (base %.3f)" % ["pitch", _lamp_debug.get("pitch", 0.0), _lamp_debug.get("pitch_base", 0.0)],
		"%-8s %.1f  (base %.1f)" % ["dB", _lamp_debug.get("db", 0.0), _lamp_debug.get("db_base", 0.0)],
		"%-8s %+.3f" % ["wobble", _lamp_debug.get("wobble", 0.0)],
		"%-8s %.3f" % ["gate", _lamp_debug.get("gate", 0.0)],
		"",
		"%-8s %s  %s" % ["bus", _lamp_debug.get("bus", "?"),
			"playing" if _lamp_debug.get("playing", false) else "STOPPED"],
	]
	for line in lines:
		if line != "":
			draw_string(font, Vector2(x, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, debug_font_size, debug_color)
		y += debug_font_size + 4.0
