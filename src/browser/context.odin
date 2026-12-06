package browser

import clay "../../vendor/clay"
import "core:c"
import "core:fmt"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

window_hidden :: proc(window: ^sdl.Window) -> bool {
	if window == nil {return false}
	flags := sdl.GetWindowFlags(window)
	return .HIDDEN in flags || .MINIMIZED in flags || .OCCLUDED in flags
}

enable_vsync :: proc(renderer: ^sdl.Renderer) -> bool {
	if !sdl.SetRenderVSync(
		renderer,
		1,
	) {fmt.eprintln("cannot enable vsync:", sdl.GetError()); return false}
	interval: c.int
	if !sdl.GetRenderVSync(
		renderer,
		&interval,
	) {fmt.eprintln("cannot query vsync:", sdl.GetError()); return false}
	fmt.printf("renderer=%s vsync_interval=%d\n", string(sdl.GetRendererName(renderer)), interval)
	return interval == 1
}

layout_memory: []u8
play_enabled: bool
play_request: string
notice: string

init :: proc(renderer: ^sdl.Renderer) -> bool {
	layout_failed = false
	if !sdl.SetRenderLogicalPresentation(renderer, 1920, 1080, .LETTERBOX) ||
	   !ttf.Init() {return false}
	// Geist is bundled once; the player reuses the existing 32 px face.
	for i in 0 ..< 3 {fonts[i] = open_font(i); if fonts[i] == nil {return false}}
	text_engine = ttf.CreateRendererTextEngine(renderer)
	if text_engine == nil {return false}
	clay.SetMaxElementCount(1024)
	layout_memory = make([]u8, int(clay.MinMemorySize()))
	clay.Initialize(
		clay.CreateArenaWithCapacityAndMemory(uint(len(layout_memory)), raw_data(layout_memory)),
		{1920, 1080},
		{handler = layout_error},
	)
	clay.SetMeasureTextFunction(measure_text, nil)
	return update_text_scale(renderer)
}

close :: proc() {
	close_settings_store()
	clear_subtitles()
	clear_track_menu(&audio_menu)
	resume_lookup, played_lookup = nil, nil
	request_episodes = nil
	play_start = 0
	clear_images()
	clear_texts()
	font_scale = 1
	text_presentation = {}
	if text_engine != nil {ttf.DestroyRendererTextEngine(text_engine); text_engine = nil}
	for &font in fonts {if font != nil {ttf.CloseFont(font); font = nil}}
	ttf.Quit()
	clay.SetCurrentContext(nil)
	delete(layout_memory); layout_memory = nil
	delete(visible); visible = nil
	delete(seasons); seasons = nil
}
