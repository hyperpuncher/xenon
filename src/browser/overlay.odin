package browser

import "base:intrinsics"
import "core:simd"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

OVERLAY_BANDS :: 3

Overlay_State :: struct {
	surface:         ^sdl.Surface,
	renderer:        ^sdl.Renderer,
	damage:          [OVERLAY_BANDS]sdl.Rect,
	saved_engine:    ^ttf.TextEngine,
	saved_texts:     map[Text_Cache_Key]Text_Cache_Entry,
	saved_text_tick: u64,
	saved_pres:      sdl.FRect,
	saved_images:    [dynamic]Cached_Image,
	saved_icons:     [Icon]^sdl.Texture,
	saved_hero_fade: ^sdl.Texture,
	saved_fade:      ^sdl.Texture,
	saved_spinner:   ^sdl.Texture,
	saved_async:     bool,
}

overlay_begin :: proc(w, h: i32) -> (ov: Overlay_State, ok: bool) {
	ov.surface = sdl.CreateSurface(w, h, .BGRA32)
	if ov.surface == nil {return ov, false}
	ov.renderer = sdl.CreateSoftwareRenderer(ov.surface)
	if ov.renderer == nil {
		sdl.DestroySurface(ov.surface)
		ov.surface = nil
		return ov, false
	}
	_ = sdl.SetRenderLogicalPresentation(ov.renderer, 1920, 1080, .LETTERBOX)

	ov.saved_engine = text_engine
	ov.saved_texts = text_cache
	ov.saved_text_tick = text_cache_tick
	ov.saved_pres = text_presentation
	ov.saved_images = images
	ov.saved_icons = icon_textures
	ov.saved_hero_fade = hero_fade
	ov.saved_fade = player_fade_texture
	ov.saved_spinner = spinner_texture
	ov.saved_async = async_images

	text_engine = ttf.CreateRendererTextEngine(ov.renderer)
	if text_engine == nil {
		text_engine = ov.saved_engine
		sdl.DestroyRenderer(ov.renderer)
		sdl.DestroySurface(ov.surface)
		return {}, false
	}
	text_cache = nil
	text_cache_tick = 0
	font_scale = 0
	text_presentation = {}
	images = nil
	icon_textures = {}
	hero_fade = nil
	player_fade_texture = nil
	spinner_texture = nil
	async_images = false
	return ov, true
}

overlay_draw :: proc(ov: ^Overlay_State, view: Player_View) -> bool {
	if ov.renderer == nil {return false}
	// The previous draw was flushed by RenderPresent. Clear only the
	// regions it touched; mpv composites the fade separately.
	_ = sdl.SetSurfaceClipRect(ov.surface, nil)
	for &region in ov.damage {
		if region.w > 0 && !sdl.FillSurfaceRect(ov.surface, &region, 0) {return false}
	}
	if draw_player(ov.renderer, view, draw_background = false) {
		ov.damage = overlay_regions(ov.surface)
		return true
	}
	// If a draw failed partway through, flush it before a full clear.
	_ = sdl.RenderPresent(ov.renderer)
	ov.damage = {}
	ov.damage[0] = {0, 0, ov.surface.w, ov.surface.h}
	return false
}

@(private)
overlay_has_alpha :: proc(row: [^]u8, x: i32) -> bool {
	// BGRA32 keeps alpha in the last byte on all architectures.
	mask := transmute(u32)([4]u8{0, 0, 0, 255})
	block := intrinsics.unaligned_load(cast(^#simd[16]u32)&row[x * 4])
	return (simd.reduce_or(block) & mask) != 0
}

@(private)
// Keep the clock, spinner, and bottom controls out of one screen-sized
// bitmap. Find pixel bounds inside each horizontal part of the surface.
overlay_regions :: proc(surface: ^sdl.Surface) -> (regions: [OVERLAY_BANDS]sdl.Rect) {
	pixels := cast([^]u8)surface.pixels
	for &rect, part in regions {
		top := surface.h * i32(part) / OVERLAY_BANDS
		bottom := surface.h * i32(part + 1) / OVERLAY_BANDS
		left, right := surface.w, i32(0)
		first, last := bottom, top
		for y in top ..< bottom {
			row := pixels[y * surface.pitch:]
			// Test only the ends of a row; its interior is already covered.
			x := i32(0)
			for x + 16 <= surface.w && !overlay_has_alpha(row, x) {x += 16}
			for x < surface.w && row[x * 4 + 3] == 0 {x += 1}
			if x == surface.w {continue}
			left = min(left, x)
			first = min(first, y)
			last = y + 1
			x = surface.w
			for x - 16 >= right && !overlay_has_alpha(row, x - 16) {x -= 16}
			for ; x > right; x -= 1 {
				if row[(x - 1) * 4 + 3] != 0 {
					right = x
					break
				}
			}
		}
		if first >= last {continue}
		// Keep mpv's stride times height inside the pixel buffer.
		if last == surface.h {left = 0}
		rect = {left, first, right - left, last - first}
	}
	return
}

overlay_end :: proc(ov: ^Overlay_State) {
	if ov.renderer == nil {return}
	clear_texts()
	clear_images()
	if text_engine != nil {ttf.DestroyRendererTextEngine(text_engine)}

	text_engine = ov.saved_engine
	text_cache = ov.saved_texts
	text_cache_tick = ov.saved_text_tick
	font_scale = 0
	text_presentation = ov.saved_pres
	images = ov.saved_images
	icon_textures = ov.saved_icons
	hero_fade = ov.saved_hero_fade
	player_fade_texture = ov.saved_fade
	spinner_texture = ov.saved_spinner
	async_images = ov.saved_async

	sdl.DestroyRenderer(ov.renderer)
	sdl.DestroySurface(ov.surface)
	ov^ = {}
}
