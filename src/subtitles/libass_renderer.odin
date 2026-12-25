#+build linux:default
package subtitles

import "core:c"
import "core:fmt"
import "core:math"
import sdl "vendor:sdl3"

// libass overlay renderer used on webOS (over Starfish video) and in desktop tests.
// Matches Linux mpv subtitle defaults: uniform font/size/color for dialogue while
// positioned ASS signs keep their placement.
SRT_HEADER: string : `[Script Info]
ScriptType: v4.00+
PlayResX: %d
PlayResY: 288
ScaledBorderAndShadow: yes
Kerning: yes
YCbCr Matrix: None
[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Rubik Medium,18,&H0000CCFF,&H0000CCFF,&H66000000,&H66000000,0,0,0,0,100,100,0,0,1,0,0.6,2,%d,%d,%d,-1
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
`
Renderer :: struct {
	library:       ^Library,
	renderer:      ^Ass_Renderer,
	track:         ^Track,
	texture:       ^sdl.Texture,
	rect:          sdl.FRect,
	last_ms:       i64,
	retain_events: bool,
}

open :: proc(
	r: ^Renderer,
	header: []u8,
	plain: bool,
	width, height: i32,
	retain_events: bool = false,
) -> bool {
	close(r)
	r.library = library_init()
	if r.library == nil {return false}
	set_extract_fonts(r.library, 0)
	add_font(r.library, "Rubik-Medium.ttf", raw_data(RUBIK_TTF), c.int(len(RUBIK_TTF)))
	add_font(
		r.library,
		"Rubik-MediumItalic.ttf",
		raw_data(RUBIK_ITALIC_TTF),
		c.int(len(RUBIK_ITALIC_TTF)),
	)
	r.renderer = renderer_init(r.library)
	r.track = new_track(r.library)
	if r.renderer == nil || r.track == nil {close(r); return false}
	set_fonts(r.renderer, nil, "Rubik Medium", 0, nil, 0)
	set_frame_size(r.renderer, 1920, 1080)
	set_storage_size(r.renderer, plain ? 0 : width, plain ? 0 : height)
	set_pixel_aspect(r.renderer, 1)
	scale := min(1920.0 / f64(max(1, width)), 1080.0 / f64(max(1, height)))
	video_w, video_h := i32(f64(width) * scale), i32(f64(height) * scale)
	x, y := max(0, (1920 - video_w) / 2), max(0, (1080 - video_h) / 2)
	set_margins(r.renderer, y, y, x, x)
	set_use_margins(r.renderer, c.int(plain))
	set_line_position(r.renderer, 2.5) // mpv sub-pos=97.5.
	set_line_spacing(r.renderer, -12) // mpv sub-line-spacing=-12.
	font_scale := plain ? 1080.0 / f64(max(1, video_h)) : 1.0
	set_font_scale(r.renderer, font_scale)
	set_cache_limits(r.renderer, 0, 16)
	style := Style {
		name          = "Default",
		font          = "Rubik Medium",
		size          = 18,
		primary       = 0xffcc0000,
		secondary     = 0xffcc0000,
		outline_color = 0x66,
		shadow_color  = 0x66,
		scale_x       = 1,
		scale_y       = 1,
		border_style  = 1,
		shadow        = 0.6,
		alignment     = 2,
		blur          = 0.1,
	}
	// Selective font scale, size, font name, colors, border/shadow, and blur.
	override_bits: c.int = (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 6) | (1 << 11)
	if plain {
		// mpv scales its options from 720 reference pixels to libass PlayResY=288.
		playres_x := i32(288.0 * f64(video_w) / f64(max(1, video_h)))
		margin_x := i32(math.round(7.0 * f64(playres_x) / 384))
		margin_y := i32(math.round(13.0 * font_scale))
		script := fmt.aprintf(SRT_HEADER, playres_x, margin_x, margin_x, margin_y)
		defer delete(script)
		process_codec_private(r.track, raw_data(script), c.int(len(script)))
		override_bits |= 1 << 7
	} else {
		process_codec_private(r.track, raw_data(header), c.int(len(header)))
	}
	set_selective_style_override(r.renderer, &style)
	set_selective_style_override_enabled(r.renderer, override_bits)
	r.retain_events = retain_events
	if !retain_events {configure_prune(r.track, 1000)}
	r.last_ms = -1
	return true
}

push :: proc(r: ^Renderer, text: string, position, duration: f64) {
	if r.track == nil || duration <= 0 {return}
	process_chunk(
		r.track,
		raw_data(text),
		c.int(len(text)),
		i64(math.floor(position * 1000 + 1e-6)),
		i64(math.floor(duration * 1000 + 1e-6)),
	)
	r.last_ms = -1
}

flush :: proc(r: ^Renderer) {
	if r.track != nil && !r.retain_events {flush_events(r.track)}
	if r.texture != nil {sdl.DestroyTexture(r.texture); r.texture = nil}
	r.last_ms = -1
}

update :: proc(r: ^Renderer, renderer: ^sdl.Renderer, position: f64) -> (changed, ok: bool) {
	if r.track == nil {return false, true}
	ms := i64(math.floor(max(0, position) * 1000 + 1e-6))
	if ms == r.last_ms {return false, true}
	r.last_ms = ms
	different: c.int
	images := render_frame(r.renderer, r.track, ms, &different)
	if different == 0 && (r.texture != nil || images == nil) {return false, true}
	if r.texture != nil {sdl.DestroyTexture(r.texture); r.texture = nil}
	if images == nil {return true, true}
	left, top, right, bottom := i32(1920), i32(1080), i32(0), i32(0)
	for img := images; img != nil; img = img.next {
		if img.w <= 0 || img.h <= 0 {continue}
		left = min(left, img.x); top = min(top, img.y)
		right = max(right, img.x + img.w); bottom = max(bottom, img.y + img.h)
	}
	w, h := right - left, bottom - top
	if w <= 0 || h <= 0 {return true, true}
	pixels := make([][4]u8, int(w * h))
	defer delete(pixels)
	for img := images; img != nil; img = img.next {
		color := [3]u32{img.color >> 24, (img.color >> 16) & 255, (img.color >> 8) & 255}
		opacity := 255 - (img.color & 255)
		for y in 0 ..< img.h {
			for x in 0 ..< img.w {
				a := u32(img.bitmap[y * img.stride + x]) * opacity / 255
				p := &pixels[(img.y - top + y) * w + img.x - left + x]
				for c in 0 ..< 3 {p[c] = u8((color[c] * a + u32(p[c]) * (255 - a)) / 255)}
				p[3] = u8(a + u32(p[3]) * (255 - a) / 255)
			}
		}
	}
	r.texture = sdl.CreateTexture(renderer, .RGBA32, .STATIC, w, h)
	if r.texture == nil {return true, false}
	r.rect = {f32(left), f32(top), f32(w), f32(h)}
	return true,
		sdl.UpdateTexture(r.texture, nil, raw_data(pixels), w * 4) &&
		sdl.SetTextureBlendMode(r.texture, sdl.BLENDMODE_BLEND_PREMULTIPLIED)
}

draw :: proc(r: ^Renderer, renderer: ^sdl.Renderer) -> bool {
	return r.texture == nil || sdl.RenderTexture(renderer, r.texture, nil, &r.rect)
}

close :: proc(r: ^Renderer) {
	if r.texture != nil {sdl.DestroyTexture(r.texture)}
	if r.track != nil {free_track(r.track)}
	if r.renderer != nil {renderer_done(r.renderer)}
	if r.library != nil {library_done(r.library)}
	r^ = {}
}
