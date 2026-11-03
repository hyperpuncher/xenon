package browser

import clay "../../vendor/clay"
import subs "../subtitles"
import sdl "vendor:sdl3"

Subtitle_Option :: struct {
	stream:    i32,
	label:     string,
	supported: bool,
}
subtitle_options: [dynamic]Subtitle_Option // Owns the labels.
subtitle_overlay: subs.Renderer
subtitle_selected: i32 = -1
subtitle_request: i32 = -2
subtitle_menu: bool
subtitle_row: int

clear_subtitles :: proc() {
	subs.close(&subtitle_overlay)
	for option in subtitle_options {delete(option.label)}
	delete(subtitle_options); subtitle_options = nil
	subtitle_selected, subtitle_request = -1, -2
	subtitle_menu, subtitle_row = false, 0
}

open_subtitle_menu :: proc() {
	if len(subtitle_options) == 0 {return}
	subtitle_menu, subtitle_row = true, 0
	for option, i in subtitle_options {if option.stream == subtitle_selected {subtitle_row = i + 1}}
}

pick_subtitle :: proc(row: int) {
	if row > 0 && !subtitle_options[row - 1].supported {return}
	subtitle_request = row == 0 ? -1 : subtitle_options[row - 1].stream
	subtitle_menu = false
}

subtitle_key :: proc(key: sdl.Keycode, repeated: bool) -> bool {
	if !subtitle_menu {
		if len(subtitle_options) > 0 && (key == sdl.K_DOWN || key == sdl.K_S) {
			if !repeated {open_subtitle_menu()}
			return true
		}
		return false
	}
	switch key {
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		if !repeated {subtitle_menu = false}
	case sdl.K_UP:
		subtitle_row = max(0, subtitle_row - 1)
	case sdl.K_DOWN:
		subtitle_row = min(len(subtitle_options), subtitle_row + 1)
	case sdl.K_LEFT, sdl.K_RIGHT:
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		if !repeated {pick_subtitle(subtitle_row)}
	case:
		return false
	}
	return true
}

subtitle_pointer :: proc(click: bool) -> bool {
	if subtitle_menu {
		if click {
			for row in subtitle_menu_start() ..< min(subtitle_menu_start() + 3, len(subtitle_options) + 1) {
				if clay.PointerOver(clay.ID("subtitle-row", u32(row))) {pick_subtitle(row); break}
			}
		}
		return true
	}
	if !clay.PointerOver(clay.ID("player-subtitles")) {return false}
	if click {open_subtitle_menu()}
	return true
}

subtitle_wheel :: proc(event: sdl.MouseWheelEvent) {
	if !subtitle_menu {return}
	subtitle_row = clamp(subtitle_row + wheel_steps(event), 0, len(subtitle_options))
	clay.SetPointerState({-1, -1}, false)
}

subtitle_menu_start :: proc() -> int {return max(0, subtitle_row - 1)}

subtitle_layout :: proc() {
	if !subtitle_menu {return}
	if clay.UI(clay.ID("subtitle-menu"))(
	{
		layout = {
			sizing = {clay.SizingFixed(760), clay.SizingFit()},
			childGap = 8,
			layoutDirection = .TopToBottom,
		},
		floating = {
			attachTo = .Root,
			attachment = {element = .RightBottom, parent = .RightBottom},
			offset = {-100, -176},
			zIndex = 10,
		},
	},
	) {
		start := subtitle_menu_start()
		for row in start ..< min(start + 3, len(subtitle_options) + 1) {
			text := row == 0 ? "off" : subtitle_options[row - 1].label
			enabled := row == 0 || subtitle_options[row - 1].supported
			hovered := clay.PointerOver(clay.ID("subtitle-row", u32(row)))
			if clay.UI(clay.ID("subtitle-row", u32(row)))(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingFixed(48)},
					padding = {16, 16, 0, 0},
					childAlignment = {y = .Center},
				},
				backgroundColor = enabled && (row == subtitle_row || hovered) ? FOCUS : clay.Color{},
				cornerRadius = clay.CornerRadiusAll(12),
				clip = {horizontal = true},
			},
			) {label(text, 0, enabled ? TEXT : MUTED, .None)}
		}
	}
}
