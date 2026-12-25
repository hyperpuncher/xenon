package browser

import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

// Offscreen software renderer used by GPU OSD layout while KMS owns the display.
Overlay_State :: struct {
	surface:         ^sdl.Surface,
	renderer:        ^sdl.Renderer,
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
