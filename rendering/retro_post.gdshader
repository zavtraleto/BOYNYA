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

// =============================================================================================
// SCOTOPIC STAGE — what the dark parts of the picture do.
//
// WHAT THIS MODELS
//   A human eye in the dark is not a camera with the gain turned down. Below roughly 0.01 cd/m²
//   the cones stop responding and the rods take over, and rods are a different instrument:
//   monochrome (no colour at all — hence "at night all cats are grey"), lower acuity, and noisy,
//   because at that light level the limiting factor is individual photons arriving at random plus
//   the retina's own thermal firing. And a rod-driven visual field does not settle to black: it
//   settles to *Eigengrau*, "intrinsic grey", a dim blue-grey that is the nervous system's own
//   noise floor. Pure #000000 is a thing you see only with your eyes removed.
//
//   Sensitivity is also not fixed. It builds over tens of seconds in the dark, and one glance at
//   a bright source destroys it instantly (the pigment bleaches faster than it regenerates). That
//   asymmetry is the whole gameplay consequence, and it is NOT in this file — the shader only
//   receives the result as `eye_adaptation`. See entities/player/vision.gd.
//
// WHY IT RUNS HERE AND NOT IN A PASS OF ITS OWN
//   Ordering. The quantizer below is destructive and deliberately so, and anything added AFTER it
//   escapes the 125-colour palette and lands on screen as raw values the rest of the image cannot
//   contain. Running the eye first means the grain is quantized like everything else — it gets
//   dithered into the same two dark bands instead of fighting them.
//
// THE ONE NUMBER THAT IS NOT FREE: `eigengrau_color`.
//   Its channels must survive quantization without crossing a band edge. At the defaults below
//   (levels 5, quantize_gamma 2.2, dither_strength 1.0) the allowed outputs are
//   0, 0.047, 0.22, 0.54, 1.0, and a channel only stays inside the 0.047 band under full dither
//   while it is under 0.258^2.2 = 0.0507. Push eigengrau to the 0.07-0.10 that the perceptual
//   literature quotes and a good fraction of void pixels jump to 0.217 instead — red and blue
//   crossing at different rates, so the tint arrives as coloured speckle rather than as tint. That
//   is exactly the failure DECISIONS.md §Код records for uniform quantization, and it is fatal
//   here, not ugly: speckle that dense lets the player read the shape of a room the design
//   requires to be unreadable.
//
//   So the values below are the right HUE at a brightness the quantizer can hold. If you change
//   `levels` or `quantize_gamma`, this number is no longer valid and has to be re-derived.
// =============================================================================================

// 1 = fully dark-adapted (rods built up, seeing as much as this game ever lets you).
// 0 = just blinded by light. Driven every frame from entities/player/vision.gd; it is not an
// Inspector knob, which is why retro_post.gd exposes it through a method instead of an @export.
uniform float eye_adaptation : hint_range(0.0, 1.0) = 1.0;

// The floor darkness resolves to instead of black. Read the long note above before changing it.
uniform vec3 eigengrau_color : source_color = vec3(0.030, 0.034, 0.042);

// Luma below which the rods have taken over. Scaled by adaptation, so a light-adapted eye has a
// much lower knee — which is why stepping out of a lamp pool makes the whole room go black rather
// than merely dimmer.
uniform float darkness_threshold : hint_range(0.0, 1.0) = 0.35;

// How hard the rod stage amplifies whatever dim signal is genuinely in the frame.
//
// AMPLIFIES, never invents: this multiplies the luma that the renderer already produced, so a
// surface receiving nothing returns gain * 0 = 0 and stays void. That property is what keeps this
// from being the "Послесвечение" that DECISIONS.md §Механики rejected — no surface remembers any
// light here, and nothing survives the frame it was lit in.
//
// WHAT IT IS AMPLIFYING, because the answer changed once and the first answer was wrong. It is
// the player's own near-field light (`Player/Camera3D/NearField`, a scriptless OmniLight3D at
// roughly half ember brightness), which gives real falloff, real normal shading and real occlusion.
// The first attempt instead raised `ambient_light_energy` on the floor's Environment — and Godot's
// constant-colour ambient is FLAT: `ambient_light = ambient_light_color_energy.rgb` then
// `ambient_light *= albedo.rgb`, with no normal, distance or occlusion term anywhere
// (scene_forward_clustered.glsl:1742 and :2185). On a graybox of near-uniform albedo that paints
// every surface in the level the same value, and a flat field carries no shape at all, so gain
// turned the whole screen into a bright wash. See DECISIONS.md §Код.
uniform float scotopic_gain : hint_range(1.0, 64.0) = 12.0;

// THE ANTI-GAMMA CLAMP, and the reason this is a design feature and not decoration.
//
// The rod image is hard-limited to this value, and the grain below is added at an amplitude
// comparable to what is left underneath it. So the dark band has a fixed ceiling and a fixed
// signal-to-noise ratio. A player who turns their monitor brightness up multiplies signal and
// noise by the same factor and learns nothing new: the void gets lighter, never more readable.
// Without the ceiling, gamma is a cheat code — the usual way "dark" horror games are defeated.
//
// It doubles as the brightness cap of the whole near field, so it is also the first knob to reach
// for if the visible circle around the player reads as too bright or too white. Note what it is
// competing with: a lit floor in this game measures about 0.33, so anything approaching a tenth of
// that is already conspicuous at 5 levels of quantization.
uniform float rod_ceiling : hint_range(0.0, 0.5) = 0.035;

// Optic-nerve grain: amplitude, and how many times a second it re-rolls.
//
// The rate matters as much as the amount. Re-rolling every frame is 60 Hz fizz and reads as a
// broken television; ~12 Hz reads as noise inside an eye. Quantizing TIME also decouples the look
// from framerate, so it does not change character when the scene gets heavy.
//
// The amplitude is a CEILING reached only where the rod signal is at full strength — see the shot
// noise note in fragment(). Empty dark gets no grain at all, so raising this roughens the visible
// circle around the player and leaves the void exactly as flat as it was.
uniform float noise_intensity : hint_range(0.0, 0.2) = 0.04;
uniform float noise_rate : hint_range(1.0, 60.0) = 12.0;

// How completely the rod image replaces the colour image where rods dominate. The rod image is
// monochrome by construction, so this single blend delivers the desaturation, the Eigengrau floor
// and the grain in one operation — there is no separate desaturate step.
//
// Held below 1.0 deliberately. Full replacement is the physically honest answer — rods really are
// colourblind — but it also throws away the one channel that tells a warm live lamp from a cold
// inert one, and DESIGN.md makes that distinction load-bearing («холодный = инертный, тёплый =
// живой»). Leaving a quarter of the colour through keeps the tell alive in the near field.
uniform float desaturation_amount : hint_range(0.0, 1.0) = 0.75;


// Hash noise: position (and time) in, one pseudo-random 0..1 out, no texture needed.
//
// This is Dave Hoskins' hash rather than the `fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5)`
// that every shader tutorial uses. The sin version is not portable: `sin` at those magnitudes is
// implementation-defined in precision, so the same scene grains differently on different GPUs, and
// on some it collapses into visible diagonal banding. This one is pure multiply-and-fract, which
// every GPU agrees on.
float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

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

	// Which RENDERED pixel — which big block — this fragment belongs to. Both the grain below and
	// the Bayer dither further down are indexed by it, so they stay locked to the same grid.
	//
	// Why SCREEN_UV * render_size and not FRAGCOORD / block_size: this project runs with
	// window/stretch/mode = "canvas_items", which means there are THREE different pixel spaces
	// live at once — the window (1920x1080), the 2D canvas (1152x648, the project base size that
	// get_visible_rect() reports), and the 3D buffer (480x270). FRAGCOORD is in the first, and a
	// ratio computed from the second only happens to agree with it while the aspect matches.
	// SCREEN_UV is normalised, so multiplying it by the 3D buffer size lands on the rendered
	// texel index directly and cannot be wrong in any of the three spaces.
	ivec2 cell = ivec2(SCREEN_UV * render_size);

	// ── SCOTOPIC STAGE ───────────────────────────────────────────────────────────────────────
	// The eye, before the display. See the block comment on the uniforms above.

	// Rec. 601 weights here, not the Rec. 709 ones used for the grade below, and the difference is
	// not an oversight. 709 asks "how bright does this look on a calibrated display" — the right
	// question for a colour grade. 601's flatter green bias is the closer match to what the retina
	// actually integrates, and this is the branch that decides whether the retina has given up.
	float luma = dot(c, vec3(0.299, 0.587, 0.114));

	// Where "dark" begins, scaled by how dark-adapted the eye currently is. A light-adapted eye
	// (adaptation near 0) pulls the knee down to a sliver of its full value, so almost everything
	// outside the light you are standing in falls off the bottom.
	//
	// The max() is not paranoia. `darkness_threshold` is an Inspector slider whose range starts at
	// 0, and smoothstep(e0, e1, x) with e0 == e1 is UNDEFINED in GLSL — it divides by (e1 - e0).
	// Different drivers return different things, so dragging the slider to zero would produce a
	// screen that looks broken in a way that reproduces on one machine and not another.
	float knee = max(darkness_threshold * mix(0.15, 1.0, eye_adaptation), 0.0001);

	// smoothstep, not a hard cutoff: a step here would draw a visible contour line around every
	// pool of light at exactly the luma where rods take over, and the eye finds edges like that
	// instantly. The lower bound at a quarter of the knee gives the crossfade somewhere to live.
	float dark = 1.0 - smoothstep(knee * 0.25, knee, luma);

	// The rod image: monochrome, amplified, then ceilinged. Note it is built from `luma`, so it
	// carries no colour of its own — mixing toward it IS the desaturation.
	float rod = min(luma * mix(1.0, scotopic_gain, eye_adaptation), rod_ceiling);

	// How much rod signal this pixel actually has, 0..1. Everything below keys off this rather
	// than off `dark`, and the difference is the whole character of the effect: `dark` is true of
	// the entire unlit screen, while this is true only where there is something to see. Grain that
	// follows `dark` is a carpet over the picture; grain that follows this sits on the near field
	// and leaves the void alone.
	float rod_norm = clamp(rod / max(rod_ceiling, 0.0001), 0.0, 1.0);

	// Grain. Both the Eigengrau floor and the noise scale with adaptation, because a
	// light-adapted eye does not see its own noise floor — it just sees black. So the moment
	// after you lose your night vision is genuinely emptier, not merely dimmer.
	//
	// The mod() is what keeps this working in a long session, and its absence is a slow bug rather
	// than a visible one. TIME counts seconds since the game started and never resets — not between
	// floors, not on death. At 12 Hz the raw term reaches ~266000 after ten minutes, and a float32
	// carries about seven significant digits, so the fract() inside hash12 would be operating on
	// the last two decimal places of a large number: the grain gradually loses entropy and settles
	// into a static pattern. Wrapping the counter every 1024 frames costs one instruction and caps
	// the magnitude forever. The repeat is 85 seconds apart and invisible — it is noise.
	float n = hash12(vec2(cell) + mod(floor(TIME * noise_rate), 1024.0) * 37.0);

	// SHOT NOISE, and this is why the grain is tied to signal rather than sprayed over everything.
	//
	// The noise in real scotopic vision is mostly photon shot noise: photons arrive as independent
	// random events, so over a fixed interval the count is Poisson-distributed and its standard
	// deviation is sqrt(count). Relative noise therefore goes as 1/sqrt(count) — dimmer is noisier
	// — but ABSOLUTE noise goes as sqrt(count), so where nothing arrives at all, nothing fluctuates.
	// A void that is genuinely receiving zero light is not noisy. It is silent and flat.
	//
	// So sqrt(rod_norm) is both the physically right envelope and exactly the look wanted here:
	// grain rides on the near field where there is something to resolve, and the far dark settles
	// into plain Eigengrau instead of a full-screen carpet of static.
	float grain = sqrt(rod_norm);

	vec3 rod_col = eigengrau_color * eye_adaptation
			+ vec3(rod)
			+ (n - 0.5) * noise_intensity * eye_adaptation * grain;

	c = mix(c, rod_col, dark * desaturation_amount);
	// ─────────────────────────────────────────────────────────────────────────────────────────

	// Grade before quantizing. Rec. 709 luma weights — green carries most of perceived
	// brightness, blue almost none, which is why the coefficients are so lopsided.
	//
	// Watch the interaction with the stage above: `contrast` pivots around 0.5, and everything the
	// scotopic stage produces sits far below that, so raising contrast pushes the Eigengrau floor
	// back DOWN toward black rather than making the dark more legible. If the void looks crushed
	// after a grade change, that is why.
	float grade_luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(grade_luma), c, saturation);
	c = clamp((c - 0.5) * contrast + 0.5, 0.0, 1.0);

	// One Bayer threshold per RENDERED pixel — per big block, not per screen pixel. Without the
	// collapse, a full 4x4 dither pattern would be drawn INSIDE every single big pixel; but a big
	// pixel is one flat colour, so the pattern would have nothing to blend between and would read
	// as dirt.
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
