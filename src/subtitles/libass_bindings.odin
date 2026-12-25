#+build linux:default
package subtitles

import "core:c"

// libass 0.17.5 public API. The renderer owns the returned image list and bitmaps.

Library :: struct {}
Ass_Renderer :: struct {}
Track :: struct {}
Image :: struct {
	w, h, stride: c.int,
	bitmap:       [^]u8,
	color:        u32,
	x, y:         c.int,
	next:         ^Image,
	kind:         c.int,
}
Style :: struct {
	name, font:                                                 cstring,
	size:                                                       f64,
	primary, secondary, outline_color, shadow_color:            u32,
	bold, italic, underline, strikeout:                         c.int,
	scale_x, scale_y, spacing, angle:                           f64,
	border_style:                                               c.int,
	outline, shadow:                                            f64,
	alignment, margin_l, margin_r, margin_v, encoding, pattern: c.int,
	blur:                                                       f64,
	justify:                                                    c.int,
}
foreign import libass "system:ass"
@(link_prefix = "ass_")
foreign libass {
	library_init :: proc() -> ^Library ---
	library_done :: proc(_: ^Library) ---
	set_extract_fonts :: proc(_: ^Library, _: c.int) ---
	add_font :: proc(_: ^Library, _: cstring, _: [^]u8, _: c.int) ---
	renderer_init :: proc(_: ^Library) -> ^Ass_Renderer ---
	renderer_done :: proc(_: ^Ass_Renderer) ---
	set_frame_size :: proc(_: ^Ass_Renderer, _: c.int, _: c.int) ---
	set_storage_size :: proc(_: ^Ass_Renderer, _: c.int, _: c.int) ---
	set_pixel_aspect :: proc(_: ^Ass_Renderer, _: f64) ---
	set_margins :: proc(_: ^Ass_Renderer, _: c.int, _: c.int, _: c.int, _: c.int) ---
	set_use_margins :: proc(_: ^Ass_Renderer, _: c.int) ---
	set_fonts :: proc(_: ^Ass_Renderer, _: cstring, _: cstring, _: c.int, _: cstring, _: c.int) ---
	set_font_scale :: proc(_: ^Ass_Renderer, _: f64) ---
	set_line_spacing :: proc(_: ^Ass_Renderer, _: f64) ---
	set_line_position :: proc(_: ^Ass_Renderer, _: f64) ---
	set_cache_limits :: proc(_: ^Ass_Renderer, _: c.int, _: c.int) ---
	set_selective_style_override_enabled :: proc(_: ^Ass_Renderer, _: c.int) ---
	set_selective_style_override :: proc(_: ^Ass_Renderer, _: ^Style) ---
	new_track :: proc(_: ^Library) -> ^Track ---
	free_track :: proc(_: ^Track) ---
	process_codec_private :: proc(_: ^Track, _: [^]u8, _: c.int) ---
	process_chunk :: proc(_: ^Track, _: [^]u8, _: c.int, _: i64, _: i64) ---
	configure_prune :: proc(_: ^Track, _: i64) ---
	flush_events :: proc(_: ^Track) ---
	render_frame :: proc(_: ^Ass_Renderer, _: ^Track, _: i64, _: ^c.int) -> ^Image ---
}
