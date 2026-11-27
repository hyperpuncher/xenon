package browser

import clay "../../vendor/clay"
import sdl "vendor:sdl3"

Track_Option :: struct {
	stream:    i32,
	label:     string,
	supported: bool,
}
Track_Menu :: struct {
	options:                            [dynamic]Track_Option, // owns labels
	selected:                           i32,
	request:                            Maybe(i32),
	row:                                int,
	off:                                bool,
	title, panel_id, row_id, button_id: string,
}
subtitle_menu := Track_Menu {
	selected  = -1,
	off       = true,
	title     = "Subtitles",
	panel_id  = "subtitle-menu",
	row_id    = "subtitle-row",
	button_id = "player-subtitles",
}
audio_menu := Track_Menu {
	selected  = -1,
	title     = "Audio",
	panel_id  = "audio-menu",
	row_id    = "audio-row",
	button_id = "player-audio",
}

active_track_menu: ^Track_Menu

TRACK_ROWS :: 5

track_first :: proc(menu: ^Track_Menu) -> int {return max(0, menu.row - TRACK_ROWS / 2)}

track_selected :: proc(menu: ^Track_Menu, row: int) -> bool {
	if menu.off && row == 0 {return menu.selected == -1}
	return menu.options[row - int(menu.off)].stream == menu.selected
}

clear_track_menu :: proc(menu: ^Track_Menu) {
	for option in menu.options {delete(option.label)}
	delete(menu.options); menu.options = nil
	menu.selected, menu.request, menu.row = -1, nil, 0
	if active_track_menu == menu {active_track_menu = nil}
}

open_track_menu :: proc(menu: ^Track_Menu) {
	if len(menu.options) == 0 {return}
	active_track_menu, menu.row = menu, 0
	for option, i in menu.options {if option.stream == menu.selected {menu.row = i + int(menu.off)}}
}

pick_track :: proc(menu: ^Track_Menu, row: int) {
	if row < 0 || row >= len(menu.options) + int(menu.off) {return}
	if menu.off && row == 0 {menu.request = -1} else {
		option := menu.options[row - int(menu.off)]
		if !option.supported {return}
		menu.request = option.stream
	}
	active_track_menu = nil
}

take_track_request :: proc(menu: ^Track_Menu) -> (stream: i32, ok: bool) {
	stream, ok = menu.request.(i32)
	menu.request = nil
	return
}

track_menu_key :: proc(menu: ^Track_Menu, key: sdl.Keycode, repeated: bool) -> bool {
	switch key {
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		if !repeated {active_track_menu = nil}
	case sdl.K_UP:
		menu.row = max(0, menu.row - 1)
	case sdl.K_DOWN:
		menu.row = min(len(menu.options) + int(menu.off) - 1, menu.row + 1)
	case sdl.K_LEFT, sdl.K_RIGHT:
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		if !repeated {pick_track(menu, menu.row)}
	case:
		return false
	}
	return true
}

track_key :: proc(key: sdl.Keycode, repeated: bool) -> bool {
	if active_track_menu != nil {return track_menu_key(active_track_menu, key, repeated)}
	menu: ^Track_Menu
	if key == sdl.K_A || key == sdl.K_UP {menu = &audio_menu}
	if key == sdl.K_DOWN || key == sdl.K_S {menu = &subtitle_menu}
	if menu == nil || len(menu.options) == 0 {return false}
	if !repeated {open_track_menu(menu)}
	return true
}

track_pointer :: proc(click: bool) -> bool {
	if menu := active_track_menu; menu != nil {
		if click {
			start := track_first(menu)
			for row in start ..< min(start + TRACK_ROWS, len(menu.options) + int(menu.off)) {
				if clay.PointerOver(clay.ID(menu.row_id, u32(row))) {pick_track(menu, row); break}
			}
		}
		return true
	}
	for menu in ([2]^Track_Menu{&audio_menu, &subtitle_menu}) {
		if clay.PointerOver(clay.ID(menu.button_id)) {
			if click {open_track_menu(menu)}
			return true
		}
	}
	return false
}

track_wheel :: proc(event: sdl.MouseWheelEvent) {
	menu := active_track_menu
	if menu == nil {return}
	menu.row = clamp(menu.row + wheel_steps(event), 0, len(menu.options) + int(menu.off) - 1)
	clay.SetPointerState({-1, -1}, false)
}

track_layout :: proc(renderer: ^sdl.Renderer) {
	if menu := active_track_menu; menu != nil {
		if clay.UI(clay.ID(menu.panel_id))(
		{
			layout = {
				sizing = {clay.SizingFit({min = 360, max = 900}), clay.SizingFit()},
				padding = clay.PaddingAll(10),
				childGap = 2,
				layoutDirection = .TopToBottom,
			},
			backgroundColor = SURFACE,
			cornerRadius = clay.CornerRadiusAll(20),
			floating = {
				attachTo = .Root,
				attachment = {element = .RightBottom, parent = .RightBottom},
				offset = {-100, -176},
				zIndex = 10,
			},
		},
		) {
			if clay.UI()(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingFixed(38)},
					padding = {14, 14, 0, 0},
					childAlignment = {y = .Center},
				},
			},
			) {label(menu.title, 0, MUTED, .None)}
			start := track_first(menu)
			for row in start ..< min(start + TRACK_ROWS, len(menu.options) + int(menu.off)) {
				text, enabled := "Off", true
				if !(menu.off && row == 0) {
					option := menu.options[row - int(menu.off)]
					text, enabled = option.label, option.supported
				}
				hovered := clay.PointerOver(clay.ID(menu.row_id, u32(row)))
				if clay.UI(clay.ID(menu.row_id, u32(row)))(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFixed(52)},
						padding = {14, 14, 0, 0},
						childGap = 12,
						childAlignment = {y = .Center},
					},
					backgroundColor = enabled && (row == menu.row || hovered) ? FOCUS : clay.Color{},
					cornerRadius = clay.CornerRadiusAll(12),
					clip = {horizontal = true},
				},
				) {
					if clay.UI()(
					{layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}},
					) {label(text, 0, enabled ? TEXT : MUTED, .None)}
					if track_selected(menu, row) {
						tinted_icon(renderer, .Check, TEXT, 24)
					} else if clay.UI()(
					{layout = {sizing = {clay.SizingFixed(24), clay.SizingFixed(24)}}},
					) {}
				}
			}
		}
	}
}
