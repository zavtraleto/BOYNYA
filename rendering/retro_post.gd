extends CanvasLayer

## ==========================================================================================
## Retro post-process — the PS1 look of the whole game, in one node.
##
## WHAT THIS NODE IS
##   Two effects that are easy to mistake for one:
##
##   1. BIG PIXELS. Done here, in this script, by the engine — not by the shader. We tell the
##      Viewport to render 3D into a small buffer (480x270 inside a 1920x1080 window) and blow it
##      back up with nearest-neighbour filtering. Lighting, shadows, fog and glow are therefore
##      all *computed* at 480x270, which is where the genuine PS1 crunch comes from. A shader that
##      only snapped UVs could not fake this — it would still shade every full-res pixel first and
##      then throw the work away.
##
##   2. COLOUR QUANTIZATION + ORDERED DITHERING. That lives in retro_post.gdshader, on this
##      node's ColorRect child, and runs on the finished image.
##
##   3. THE SCOTOPIC STAGE — what the dark parts of the picture do instead of being #000000.
##      Also in retro_post.gdshader, running BEFORE the quantizer for reasons explained there.
##      It shares this node because it shares the backbuffer copy: a second full-screen pass would
##      mean a second copy every frame, and getting the ordering wrong between the two would put
##      un-quantized noise on top of a 125-colour image.
##
## WHERE IT ATTACHES
##   The CanvasLayer root of rendering/retro_post.tscn, which is instanced once in
##   scenes/main.tscn as a child of the scene root. Not per-level: it is a property of the view,
##   not of the floor.
##
## WHAT IT TALKS TO
##   Almost nothing. No signals out, no groups, no exports pointing at other nodes. It reads the
##   Viewport (an engine object) and writes uniforms into its own child's material.
##
##   The single exception is `set_eye_adaptation()`, called by entities/player/vision.gd through a
##   connection made in scenes/main.gd. That is deliberately a bare float and nothing else: we are
##   told a number between 0 and 1, exactly as with `contrast`, and we never learn where it came
##   from or ask. We still know nothing about lamps, creatures or the player — and that has to stay
##   true, because the moment this file starts reading the simulation it becomes a second, hidden
##   place where the light rules live.
##
## WHAT IT DELIBERATELY DOES NOT TOUCH
##   project.godot. The obvious way to get a low-resolution game in Godot is the
##   rendering/scaling_3d project settings, or window/stretch/mode = "viewport" — but CLAUDE.md
##   forbids editing project.godot, and both settings have per-Viewport equivalents that are
##   plain properties. So the same result is reached from GDScript, at runtime, from one node.
## ==========================================================================================

## How many screen pixels wide one rendered pixel should be. 4 => 480x270 in a 1080p window.
## Godot clamps scaling_3d_scale to a minimum of 0.1, so anything past 10 silently stops growing.
@export_range(1, 10, 1) var pixel_size: int = 2: set = _set_pixel_size

@export_group("Look")
## Allowed steps per colour channel. 5 => 5^3 = 125 colours in the whole image.
## Lower = harder banding = more visible light rings. The main knob.
@export_range(2, 32, 1) var levels: int = 5: set = _set_levels
## 0 = raw hard bands, 1 = full Bayer weave across every band edge.
@export_range(0.0, 1.0, 0.01) var dither_strength: float = 1.0: set = _set_dither_strength
## Grade applied before quantization. Both neutral at 1.0. These move where the bands land
## without touching a single lamp.
@export_range(0.5, 3.0, 0.01) var contrast: float = 1.0: set = _set_contrast
@export_range(0.0, 2.0, 0.01) var saturation: float = 1.0: set = _set_saturation
## How the steps are spaced. 1.0 = evenly across 0..1; higher bunches them toward black, which is
## where this game's whole picture lives. See the long note in retro_post.gdshader — at 1.0 the
## dark surround dithers up to a bright 0.25 and speckles the void with red and green.
@export_range(1.0, 3.0, 0.05) var quantize_gamma: float = 2.2: set = _set_quantize_gamma

@export_group("Darkness")
## What the dark parts of the picture do — the scotopic (rod-driven) stage. The long explanation
## of WHY each of these exists is in retro_post.gdshader; these are only the Inspector handles.
##
## One warning worth repeating here, because it is the one that bites: `eigengrau_color` is tied to
## `levels` and `quantize_gamma` above. Its channels are chosen to sit inside the quantizer's second
## band under full dither, and past roughly 0.05 per channel they start crossing into the band above
## and the void fills with bright coloured speckle. Raise `levels` and this can go up with it;
## change either without re-deriving the other and the darkness stops being dark.
@export var eigengrau_color: Color = Color(0.030, 0.034, 0.042): set = _set_eigengrau_color
## Luma below which rods take over. Scaled internally by adaptation.
@export_range(0.0, 1.0, 0.01) var darkness_threshold: float = 0.35: set = _set_darkness_threshold
## How hard the rod stage amplifies dim signal that is already in the frame. Never invents signal:
## a surface receiving zero stays zero at any gain. What it amplifies is the player's own
## `Camera3D/NearField` light — see the note on it in entities/player/vision.gd.
@export_range(1.0, 64.0, 0.5) var scotopic_gain: float = 12.0: set = _set_scotopic_gain
## The anti-gamma clamp — a hard ceiling on the dark band, so turning up monitor brightness makes
## the void lighter but never more readable. Raise this and darkness becomes a cheat code.
## Doubles as the brightness cap of the near field: first knob to reach for if the circle around
## the player reads too bright or too white.
@export_range(0.0, 0.5, 0.005) var rod_ceiling: float = 0.035: set = _set_rod_ceiling
## Optic-nerve grain: amount, and how many times a second it re-rolls. 60 Hz reads as a broken TV;
## ~12 Hz reads as noise inside an eye. The amount is a ceiling reached only where the rod signal
## is strong, so this roughens the near field and leaves empty dark untouched.
@export_range(0.0, 0.2, 0.005) var noise_intensity: float = 0.04: set = _set_noise_intensity
@export_range(1.0, 60.0, 1.0) var noise_rate: float = 12.0: set = _set_noise_rate
## How completely the monochrome rod image replaces the colour image where rods dominate. Kept
## under 1.0 so warm-live vs cold-inert stays readable (`DESIGN.md`), which full rod vision loses.
@export_range(0.0, 1.0, 0.01) var desaturation_amount: float = 0.75: set = _set_desaturation_amount

## FIRST ENCOUNTER — @onready timing.
## @onready runs the initialiser at _ready() time, not at object construction. That matters here
## because $Screen does not exist until this node's children have been added to the tree. Writing
## `var screen := $Screen` without @onready would crash on instantiation.
@onready var screen: ColorRect = $Screen


func _ready() -> void:
	# The Viewport is the thing that actually owns the 3D render target. For a node sitting in the
	# main scene this is the root Window, which is itself a Viewport — Godot's tree always has one
	# at the top, and get_viewport() walks up to the nearest one.
	var viewport := get_viewport()

	# FIRST ENCOUNTER — signals as the observer pattern.
	# The Viewport announces "my size changed" by emitting a signal; anything that cares subscribes
	# a function to it. The Viewport does not know we exist and never will — that is the whole
	# point of the pattern, and it is the same shape as light_died / mushroom_picked elsewhere in
	# this project, just with an engine object as the emitter instead of one of ours.
	# Resizing the window changes how many screen pixels one rendered pixel covers, so the dither
	# grid has to be recomputed or it drifts out of step with the blocks.
	viewport.size_changed.connect(_apply_scaling)

	_apply_scaling()
	# Push every look uniform once. The exported setters below keep them in sync afterwards, but
	# they cannot do anything before the node is in the tree (see _set_pixel_size), so the initial
	# values have to be sent from here.
	_push("levels", levels)
	_push("dither_strength", dither_strength)
	_push("contrast", contrast)
	_push("saturation", saturation)
	_push("quantize_gamma", quantize_gamma)
	_push("eigengrau_color", eigengrau_color)
	_push("darkness_threshold", darkness_threshold)
	_push("scotopic_gain", scotopic_gain)
	_push("rod_ceiling", rod_ceiling)
	_push("noise_intensity", noise_intensity)
	_push("noise_rate", noise_rate)
	_push("desaturation_amount", desaturation_amount)


## How dark-adapted the viewer's eyes currently are: 1 = fully night-adapted, 0 = just blinded.
##
## A METHOD, not an @export, and the difference is the point. Everything above is a look knob Maksim
## drags in the Inspector and leaves alone. This one is written every frame from outside, by
## entities/player/vision.gd, and an Inspector slider that something else fights you for is a
## slider that lies. So the only way in is a call, and the caller is wired explicitly in
## scenes/main.gd and dev/dev_floor.gd rather than reaching for us on its own.
##
## What this node does NOT learn by receiving it: anything about the game. This is a float between
## 0 and 1, exactly like `contrast`. That the number happens to be computed from lamps is knowledge
## that lives entirely in vision.gd, which is what keeps the header's promise above — the moment
## this file starts asking the world how bright it is, the light rules have a second home.
func set_eye_adaptation(value: float) -> void:
	_push("eye_adaptation", clampf(value, 0.0, 1.0))


## Sets the low-resolution 3D render and tells the shader how big a rendered pixel came out.
func _apply_scaling() -> void:
	var viewport := get_viewport()

	# SCALING_3D_MODE_NEAREST is the piece that makes this look like a PS1 and not like a blurry
	# upscale. The default, SCALING_3D_MODE_BILINEAR, interpolates between the small buffer's
	# texels on the way up and gives soft mush. Nearest picks one texel and repeats it, so the
	# block edges stay razor sharp. (Godot 4.7; the mode did not exist in early Godot 4.)
	viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_NEAREST
	viewport.scaling_3d_scale = 1.0 / float(pixel_size)

	# Work out the size of the 3D buffer the engine ACTUALLY produced and hand it to the shader,
	# which needs it to put exactly one dither cell on each rendered pixel.
	#
	# The measurement has to start from the WINDOW size, not from viewport.get_visible_rect().
	# Those are different numbers here: the project runs with window/stretch/mode = "canvas_items",
	# so the 2D coordinate space stays at the project's base resolution (1152x648) while the window
	# and the render target are whatever the window actually is (measured live: 1920x1080). Sizing
	# the dither grid off the canvas space would silently report the same 480x270 at every window
	# size and drift out of step with the blocks.
	#
	# floor, not round: the renderer computes the buffer as int(target * scale), which truncates
	# (servers/rendering/renderer_viewport.cpp). Matching that exactly is what keeps the dither
	# weave locked to the blocks when the window is not divisible by pixel_size.
	var target := Vector2(get_window().size)
	_push("render_size", Vector2(
		max(1.0, floor(target.x * viewport.scaling_3d_scale)),
		max(1.0, floor(target.y * viewport.scaling_3d_scale))
	))


## Writes one uniform into the shader on the ColorRect child.
## Guarded because the exported setters below can fire before _ready() — see _set_pixel_size.
func _push(uniform: String, value: Variant) -> void:
	if screen == null:
		return
	var material := screen.material as ShaderMaterial
	if material == null:
		return
	material.set_shader_parameter(uniform, value)


# ------------------------------------------------------------------------------------------
# Exported setters. Everything above is plumbing; these exist purely so Maksim can drag the
# sliders in the Inspector while the game is running and watch the look change live.
#
# FIRST ENCOUNTER — @export with a setter, and when it runs.
# `@export var x = 4: set = _set_x` makes Godot call _set_x whenever the value is assigned —
# including while the scene file is being loaded, BEFORE _ready() and before this node has a
# parent or children. So a setter can never assume the tree exists. Here that is handled by
# is_node_ready() and by the null guard in _push(); _ready() then sends every value once, which
# covers the assignments that arrived too early to do anything.
# ------------------------------------------------------------------------------------------

func _set_pixel_size(value: int) -> void:
	pixel_size = value
	if is_node_ready():
		_apply_scaling()

func _set_levels(value: int) -> void:
	levels = value
	_push("levels", levels)

func _set_dither_strength(value: float) -> void:
	dither_strength = value
	_push("dither_strength", dither_strength)

func _set_contrast(value: float) -> void:
	contrast = value
	_push("contrast", contrast)

func _set_saturation(value: float) -> void:
	saturation = value
	_push("saturation", saturation)

func _set_quantize_gamma(value: float) -> void:
	quantize_gamma = value
	_push("quantize_gamma", quantize_gamma)

func _set_eigengrau_color(value: Color) -> void:
	eigengrau_color = value
	# A `source_color` vec3 uniform takes a Color straight — Godot converts, and it keeps the
	# Inspector's colour picker instead of three anonymous float sliders.
	_push("eigengrau_color", eigengrau_color)

func _set_darkness_threshold(value: float) -> void:
	darkness_threshold = value
	_push("darkness_threshold", darkness_threshold)

func _set_scotopic_gain(value: float) -> void:
	scotopic_gain = value
	_push("scotopic_gain", scotopic_gain)

func _set_rod_ceiling(value: float) -> void:
	rod_ceiling = value
	_push("rod_ceiling", rod_ceiling)

func _set_noise_intensity(value: float) -> void:
	noise_intensity = value
	_push("noise_intensity", noise_intensity)

func _set_noise_rate(value: float) -> void:
	noise_rate = value
	_push("noise_rate", noise_rate)

func _set_desaturation_amount(value: float) -> void:
	desaturation_amount = value
	_push("desaturation_amount", desaturation_amount)
