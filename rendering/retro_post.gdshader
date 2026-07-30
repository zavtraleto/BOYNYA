// =============================================================================================
// Retro post-process — colour quantization + 4x4 ordered (Bayer) dithering.
//
// WHERE THIS RUNS
//   On the ColorRect "Screen" inside rendering/retro_post.tscn, whose CanvasLayer sits at
//   layer 0 — after the 3D world is drawn, before the HUD (which is on layer 1). So the image
//   this shader eats is the world only; the crosshair and the pocket counter stay untouched
//   and full-resolution on top.
//
// WHAT IT DOES NOT DO
//   It does not make the pixels big. By the time this runs, the 3D has ALREADY been rendered at
//   480x270 and blown back up nearest-neighbour by the Viewport (see retro_post.gd). The screen
//   is already blocky; this pass only decides what colour each block ends up.
// =============================================================================================

shader_type canvas_item;

// canvas_item shaders normally get lit by 2D lights (Light2D). There are none in this project and
// we want the exact framebuffer values, unmodified — "unshaded" skips the light() stage entirely.
render_mode unshaded;

// FIRST ENCOUNTER — hint_screen_texture.
// This hint asks the renderer for a copy of what has been drawn into the framebuffer SO FAR this
// frame. It is not free: it forces a full-screen backbuffer copy every frame before this item is
// drawn. One copy for one full-screen pass is the normal cost of any post-process in Godot; the
// thing to avoid is putting this hint on many small items, which would trigger many copies.
//   repeat_disable — never wrap at the screen edge; sampling outside is a bug, not a feature.
//   filter_nearest — no smoothing. The blocks are already there and we want them exact.
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_nearest;

// Steps allowed per colour channel. 5 means each of R, G and B may only be one of
// 0.00 / 0.25 / 0.50 / 0.75 / 1.00 — so 5^3 = 125 possible colours in the whole image.
// Lower = harder bands = more visible light rings. This is the main knob of the look.
uniform int levels : hint_range(2, 32) = 5;

// 0 = hard banding with no texture at all, 1 = full ordered dither across each band edge.
uniform float dither_strength : hint_range(0.0, 1.0) = 1.0;

// Grade applied BEFORE quantization. Both default to 1.0 (neutral). These exist so the bands can
// be moved without touching a single lamp: pushing contrast drags mid-tones apart and changes
// which parts of a light pool land on which step.
uniform float contrast : hint_range(0.5, 3.0) = 1.0;
uniform float saturation : hint_range(0.0, 2.0) = 1.0;

// The colour space the quantization steps are spaced in. 1.0 = evenly spaced across 0..1.
//
// Evenly spaced is WRONG for this game, and measurably so. A lit floor here reads about 0.33 and
// the dark surround about 0.004-0.03 — the whole picture lives in the bottom third, and almost
// none of it in the top. With 5 evenly spaced steps the first threshold sits at 0.125, so the
// entire dark surround falls in one step, and ordered dithering — which is obliged to preserve
// average brightness — represents a value of 0.008 by lighting up 3% of pixels at FULL 0.25.
// That is a bright red or green dot in what the design requires to be void: it would let the
// player read the shape of a room he is not supposed to be able to read (DESIGN.md, ember rule —
// «уголёк отмечает узел, но никогда не показывает путь»).
//
// Raising the exponent bunches the steps toward black: at 2.2 the allowed outputs become roughly
// 0, 0.047, 0.22, 0.54, 1.0. The dark surround now dithers between 0 and 0.047 instead of 0 and
// 0.25 — still textured, five times dimmer — while the lit floor and the column face land on
// separate bands, which is the visible-areas look. This is the same reasoning behind gamma
// encoding in general: perceived brightness is not linear, so equal steps are not equal.
uniform float quantize_gamma : hint_range(1.0, 3.0) = 2.2;

// Resolution of the low-res 3D buffer in pixels (480x270 at pixel_size 4 in a 1080p window).
// Pushed in by retro_post.gd. See the Bayer lookup in fragment() for why this and not a
// screen-pixel block size.
uniform vec2 render_size = vec2(480.0, 270.0);

// FIRST ENCOUNTER — ordered dithering.
// A Bayer matrix is a fixed grid of thresholds arranged so that, whatever level you cut at, the
// chosen cells are spread out as evenly as possible instead of clumping. Feeding it in as a small
// per-pixel offset to a rounding operation makes the rounding alternate in a regular checker-ish
// weave, so a colour that sits halfway between two allowed steps is drawn as a 50/50 mix of them.
// The eye averages it and reads an in-between shade that the palette does not actually contain.
//
// This is the PS1's own trick: the console's framebuffer was 15-bit (32 steps per channel) and it
// dithered on output, which is exactly why its gradients have this crosshatch texture.
//
// Ordered, not random: the pattern is a function of position only, so it does not crawl or fizz
// when the camera moves. Random (blue-noise) dithering would sparkle in motion, which is the one
// thing this project cannot afford — the player reads light shapes to survive.
const float BAYER4[16] = {
	 0.0,  8.0,  2.0, 10.0,
	12.0,  4.0, 14.0,  6.0,
	 3.0, 11.0,  1.0,  9.0,
	15.0,  7.0, 13.0,  5.0
};

// Returns the threshold for a cell, mapped to (0, 1) exclusive.
// The + 0.5 matters: raw values 0..15 divided by 16 give 0.0..0.9375, whose midpoint is 0.469,
// not 0.5. Subtracting 0.5 from that would bias every dithered rounding slightly dark. Adding the
// half-step first centres the set on 0.5 so the offset is symmetric.
float bayer4(ivec2 cell) {
	int x = cell.x % 4;
	int y = cell.y % 4;
	// GLSL's % on a negative int gives a negative result, and FRAGCOORD never goes negative — but
	// the wrap is written explicitly so this stays correct if the pass is ever reused elsewhere.
	if (x < 0) { x += 4; }
	if (y < 0) { y += 4; }
	return (BAYER4[y * 4 + x] + 0.5) / 16.0;
}

void fragment() {
	// SCREEN_UV is the fragment's position on screen normalised to 0..1 — what you sample a
	// screen-space texture with.
	vec3 c = texture(screen_tex, SCREEN_UV).rgb;

	// Grade before quantizing. Rec. 709 luma weights — green carries most of perceived
	// brightness, blue almost none, which is why the coefficients are so lopsided.
	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(luma), c, saturation);
	c = clamp((c - 0.5) * contrast + 0.5, 0.0, 1.0);

	// One Bayer threshold per RENDERED pixel — per big block, not per screen pixel. Without the
	// collapse, a full 4x4 dither pattern would be drawn INSIDE every single big pixel; but a big
	// pixel is one flat colour, so the pattern would have nothing to blend between and would read
	// as dirt.
	//
	// Why SCREEN_UV * render_size and not FRAGCOORD / block_size: this project runs with
	// window/stretch/mode = "canvas_items", which means there are THREE different pixel spaces
	// live at once — the window (1920x1080), the 2D canvas (1152x648, the project base size that
	// get_visible_rect() reports), and the 3D buffer (480x270). FRAGCOORD is in the first, and a
	// ratio computed from the second only happens to agree with it while the aspect matches.
	// SCREEN_UV is normalised, so multiplying it by the 3D buffer size lands on the rendered
	// texel index directly and cannot be wrong in any of the three spaces.
	ivec2 cell = ivec2(SCREEN_UV * render_size);
	float t = (bayer4(cell) - 0.5) * dither_strength;

	// Into the space the steps are spaced in (see quantize_gamma), quantize, and back out.
	vec3 g = pow(c, vec3(1.0 / quantize_gamma));

	// steps is the number of INTERVALS between allowed values: 5 levels means the values 0..4
	// over a 0..1 range, so multiply by 4, round, divide by 4.
	//
	// floor(x + 0.5) is rounding. Adding t (in -0.469..+0.469) before the floor nudges where the
	// rounding tips over, per pixel, by up to half a step — which is precisely ordered dithering.
	//
	// The widely copied godotshaders PS1 shader does this with a while-loop that walks up the
	// levels until it finds the bracket. Same result; this is the branch-free one-liner form.
	float steps = float(levels - 1);
	vec3 quantized = clamp(floor(g * steps + 0.5 + t) / steps, 0.0, 1.0);

	COLOR = vec4(pow(quantized, vec3(quantize_gamma)), 1.0);
}
