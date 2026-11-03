package browser

import clay "../../vendor/clay"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

layout_memory: []u8
play_enabled: bool
play_request: string
notice: string

init :: proc(renderer: ^sdl.Renderer) -> bool {
	layout_failed = false
	if !sdl.SetRenderLogicalPresentation(renderer, 1920, 1080, .LETTERBOX) ||
	   !ttf.Init() {return false}
	// Player numbers use a separate font, opened only when playback starts.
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
	return true
}

close :: proc() {
	clear_subtitles()
	cancel_resume()
	resume_lookup = nil
	play_start = 0
	clear_images()
	if text_engine != nil {ttf.DestroyRendererTextEngine(text_engine); text_engine = nil}
	for &font in fonts {if font != nil {ttf.CloseFont(font); font = nil}}
	ttf.Quit()
	clay.SetCurrentContext(nil)
	delete(layout_memory); layout_memory = nil
	delete(visible); visible = nil
	delete(seasons); seasons = nil
}
