package browser

import clay "../../vendor/clay"
import "../library"
import sdl "vendor:sdl3"

// LG's XKB keycodes include an offset of 8 that Wayland does not send.
input_key :: proc(raw: u16, logical: sdl.Keycode) -> sdl.Keycode {
	switch raw {
	case 420 - 8:
		return sdl.K_AC_BACK
	case 215 - 8:
		return sdl.K_MEDIA_PLAY
	case 127 - 8:
		return sdl.K_MEDIA_PAUSE
	}
	return logical
}

set_pointer :: proc(renderer: ^sdl.Renderer, x, y: f32, down: bool) -> bool {
	point: clay.Vector2
	if !sdl.RenderCoordinatesFromWindow(renderer, x, y, &point[0], &point[1]) {return false}
	clay.SetPointerState(point, down)
	return true
}

pressed :: proc(id: clay.ElementId) -> bool {
	state := clay.GetPointerState().state
	return clay.PointerOver(id) && (state == .Pressed || state == .PressedThisFrame)
}

wheel_steps :: proc(event: sdl.MouseWheelEvent) -> int {
	steps := int(event.integer_x)
	if steps == 0 {steps = -int(event.integer_y)}
	return event.direction == .FLIPPED ? -steps : steps
}

library_wheel :: proc(event: sdl.MouseWheelEvent) {
	if settings_open {settings_row = clamp(settings_row + wheel_steps(event), 0, 12); clay.SetPointerState({-1, -1}, false); return}
	if resume.path != "" || detail || len(visible) == 0 {return}
	steps := wheel_steps(event)
	if steps == 0 {return}
	selected = clamp(selected + steps, 0, len(visible) - 1)
	tabs_focused, season_focused = false, false
	clay.SetPointerState({-1, -1}, false)
}

library_pointer :: proc(renderer: ^sdl.Renderer, x, y: f32, down, click: bool) {
	if !set_pointer(renderer, x, y, down) || !click {return}
	if settings_open {settings_pointer(); return}
	if clay.PointerOver(clay.ID("settings-button")) {open_settings(); return}
	if resume.path != "" {
		for start_over, i in ([]bool{false, true}) {
			if clay.PointerOver(
				clay.ID("resume-choice", u32(i)),
			) {choose_resume(start_over); return}
		}
		return
	}
	if detail {return}
	for kind in ([]library.Kind{.Movie, .Series}) {
		if !clay.PointerOver(clay.ID("tab", u32(kind))) {continue}
		if series_index >= 0 {back()}
		if tab != kind {tab = kind; selected = 0; refresh_items()}
		tabs_focused = false
		return
	}
	if series_index >= 0 {
		for value in seasons {
			if !clay.PointerOver(clay.ID("season", u32(value))) {continue}
			choose_season(value)
			season_focused = false
			return
		}
	}
	for i in rail_start() ..< rail_end() {
		if !clay.PointerOver(clay.ID("card", u32(i))) {continue}
		selected = i
		tabs_focused, season_focused = false, false
		activate()
		return
	}
}
