package browser

import clay "../../vendor/clay"
import "core:c"
import "core:math"
import "core:strings"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

Text_Slot :: struct {
	text:   ^ttf.Text,
	source: string, // owned; Clay and frame strings are borrowed.
	font:   ^ttf.Font,
	width:  c.int,
}
text_slots: [dynamic]Text_Slot
text_used: int
font_scale: f32 = 1
text_presentation: sdl.FRect
plot_source, plot_display: string // owned, replaced with the selected plot or scale.

clear_texts :: proc() {
	for slot in text_slots {ttf.DestroyText(slot.text); delete(slot.source)}
	delete(text_slots); text_slots = nil
	text_used = 0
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

retained_text :: proc(font: ^ttf.Font, source: string, width: c.int) -> ^ttf.Text {
	index := text_used
	text_used += 1
	if index == len(text_slots) {append(&text_slots, Text_Slot{})}
	slot := &text_slots[index]
	if slot.text != nil && slot.font == font && slot.source == source && slot.width == width {
		return slot.text
	}
	display, owned := fit_text(font, source, width)
	defer if owned {delete(display)}
	if slot.text == nil {
		slot.text = ttf.CreateText(text_engine, font, raw_data(display), c.size_t(len(display)))
		if slot.text == nil {return nil}
	} else if (slot.font != font && !ttf.SetTextFont(slot.text, font)) ||
	   !ttf.SetTextString(slot.text, raw_data(display), c.size_t(len(display))) {return nil}
	delete(slot.source)
	slot.source, slot.font, slot.width = strings.clone(source), font, width
	return slot.text
}

finish_texts :: proc() {
	for slot in text_slots[text_used:] {ttf.DestroyText(slot.text); delete(slot.source)}
	resize(&text_slots, text_used)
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
