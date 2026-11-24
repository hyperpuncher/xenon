package browser

import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

Overlay_State :: struct {
	surface:         ^sdl.Surface,
	renderer:        ^sdl.Renderer,
	saved_engine:    ^ttf.TextEngine,
	saved_slots:     [dynamic]Text_Slot,
	saved_used:      int,
	saved_scale:     f32,
	saved_pres:      sdl.FRect,
	saved_images:    [dynamic]Cached_Image,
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
	ov.saved_slots = text_slots
	ov.saved_used = text_used
	ov.saved_scale = font_scale
	ov.saved_pres = text_presentation
	ov.saved_images = images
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
	text_slots = nil
	text_used = 0
	font_scale = 0
	text_presentation = {}
	images = nil
	hero_fade = nil
	player_fade_texture = nil
	spinner_texture = nil
	async_images = false
	return ov, true
}

overlay_draw :: proc(ov: ^Overlay_State, view: Player_View) -> bool {
	if ov.renderer == nil {return false}
	return draw_player(ov.renderer, view)
}

overlay_end :: proc(ov: ^Overlay_State) {
	if ov.renderer == nil {return}
	clear_texts()
	clear_images()
	if player_fade_texture !=
	   nil {sdl.DestroyTexture(player_fade_texture); player_fade_texture = nil}
	if spinner_texture != nil {sdl.DestroyTexture(spinner_texture); spinner_texture = nil}
	if text_engine != nil {ttf.DestroyRendererTextEngine(text_engine)}

	text_engine = ov.saved_engine
	text_slots = ov.saved_slots
	text_used = ov.saved_used
	font_scale = 0
	text_presentation = ov.saved_pres
	images = ov.saved_images
	hero_fade = ov.saved_hero_fade
	player_fade_texture = ov.saved_fade
	spinner_texture = ov.saved_spinner
	async_images = ov.saved_async

	sdl.DestroyRenderer(ov.renderer)
	sdl.DestroySurface(ov.surface)
	ov^ = {}
}
