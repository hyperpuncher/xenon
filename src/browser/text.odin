package browser

import clay "../../vendor/clay"
import "core:c"
import "core:hash"
import "core:math"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

TEXT_CACHE_LIMIT :: 256

Text_Cache_Key :: struct {
	font: ^ttf.Font,
	hash: u64,
}
Text_Cache_Entry :: struct {
	text: ^ttf.Text,
	used: u64,
}
text_cache: map[Text_Cache_Key]Text_Cache_Entry
text_cache_tick: u64
font_scale: f32 = 1
text_presentation: sdl.FRect
plot_source, plot_display: string // owned, replaced with the selected plot or scale.

clear_texts :: proc() {
	for _, entry in text_cache {ttf.DestroyText(entry.text)}
	delete(text_cache); text_cache = nil
	text_cache_tick = 0
	delete(plot_source); plot_source = ""
	delete(plot_display); plot_display = ""
}

update_text_scale :: proc(renderer: ^sdl.Renderer) -> bool {
	if !sdl.GetRenderLogicalPresentationRect(renderer, &text_presentation) {return false}
	scale := text_presentation.w / 1920
	if scale <= 0 {return false}
	if scale == font_scale {return true}
	clear_texts()
	for font, i in fonts {
		if font != nil && !ttf.SetFontSize(font, f32(FONT_SIZES[i]) * scale) {return false}
	}
	font_scale = scale
	clay.ResetMeasureTextCache()
	return true
}

// Reuse shaped text by content so scrolling and focus shifts keep cached glyphs.
retained_text :: proc(font: ^ttf.Font, display: string) -> ^ttf.Text {
	key := Text_Cache_Key{font, hash.fnv64a(transmute([]u8)display)}
	if entry, found := &text_cache[key]; found {
		if string(cstring(entry.text.text)) != display &&
		   !ttf.SetTextString(entry.text, raw_data(display), c.size_t(len(display))) {return nil}
		text_cache_tick += 1
		entry.used = text_cache_tick
		return entry.text
	}
	if len(text_cache) >= TEXT_CACHE_LIMIT {
		oldest: Text_Cache_Key
		stamp := max(u64)
		for id, entry in text_cache {
			if entry.used < stamp {oldest, stamp = id, entry.used}
		}
		ttf.DestroyText(text_cache[oldest].text)
		delete_key(&text_cache, oldest)
	}
	value := ttf.CreateText(text_engine, font, raw_data(display), c.size_t(len(display)))
	if value == nil {return nil}
	text_cache_tick += 1
	text_cache[key] = {value, text_cache_tick}
	return value
}

presentation_pixels :: proc(rect: sdl.FRect) -> sdl.FRect {
	return {
		text_presentation.x + rect.x * font_scale,
		text_presentation.y + rect.y * font_scale,
		rect.w * font_scale,
		rect.h * font_scale,
	}
}

// Round the final translation, after logical scaling and letterboxing.
text_pixel_origin :: proc(x, y: f32) -> sdl.FPoint {
	origin := presentation_pixels({x, y, 0, 0})
	return {math.round(origin.x), math.round(origin.y)}
}

draw_text :: proc(renderer: ^sdl.Renderer, text: ^ttf.Text, x, y: f32, clip: sdl.Rect) -> bool {
	origin := text_pixel_origin(x, y)
	if text_presentation == (sdl.FRect{0, 0, 1920, 1080}) {
		return ttf.DrawRendererText(text, origin.x, origin.y)
	}
	if !sdl.SetRenderLogicalPresentation(renderer, 0, 0, .DISABLED) {return false}
	clip := clip
	defer {
		_ = sdl.SetRenderLogicalPresentation(renderer, 1920, 1080, .LETTERBOX)
		_ = sdl.SetRenderClipRect(renderer, &clip)
	}
	left := math.floor(text_presentation.x + f32(clip.x) * font_scale)
	top := math.floor(text_presentation.y + f32(clip.y) * font_scale)
	right := math.ceil(text_presentation.x + f32(clip.x + clip.w) * font_scale)
	bottom := math.ceil(text_presentation.y + f32(clip.y + clip.h) * font_scale)
	physical_clip := sdl.Rect{i32(left), i32(top), i32(right - left), i32(bottom - top)}
	return(
		sdl.SetRenderClipRect(renderer, &physical_clip) &&
		ttf.DrawRendererText(text, origin.x, origin.y) \
	)
}
