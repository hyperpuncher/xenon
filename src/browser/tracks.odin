package browser

import clay "../../vendor/clay"
import "core:fmt"
import "core:strings"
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
	row, scroll:                        int,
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
TRACK_PANEL_WIDTH :: 480 // 1/4 of 1920 logical width.
TRACK_LANG_WIDTH :: 58
TRACK_CHECK_WIDTH :: 24
TRACK_TITLE_WIDTH :: TRACK_PANEL_WIDTH - 20 - 28 - TRACK_LANG_WIDTH - TRACK_CHECK_WIDTH - 24
TRACK_SURFACE :: clay.Color{24, 24, 24, 216}

track_total :: proc(menu: ^Track_Menu) -> int {return len(menu.options) + int(menu.off)}

track_sync_scroll :: proc(menu: ^Track_Menu) {
	total := track_total(menu)
	if total <= TRACK_ROWS {menu.scroll = 0; return}
	if menu.row < menu.scroll {menu.scroll = menu.row}
	if menu.row >= menu.scroll + TRACK_ROWS {menu.scroll = menu.row - TRACK_ROWS + 1}
	menu.scroll = clamp(menu.scroll, 0, total - TRACK_ROWS)
}

track_first :: proc(menu: ^Track_Menu) -> int {
	track_sync_scroll(menu)
	return menu.scroll
}

track_selected :: proc(menu: ^Track_Menu, row: int) -> bool {
	if menu.off && row == 0 {return menu.selected == -1}
	return menu.options[row - int(menu.off)].stream == menu.selected
}

clear_track_menu :: proc(menu: ^Track_Menu) {
	for option in menu.options {delete(option.label)}
	delete(menu.options); menu.options = nil
	menu.selected, menu.request, menu.row, menu.scroll = -1, nil, 0, 0
	if active_track_menu == menu {active_track_menu = nil}
}

open_track_menu :: proc(menu: ^Track_Menu) {
	if len(menu.options) == 0 {return}
	active_track_menu, menu.row, menu.scroll = menu, 0, 0
	for option, i in menu.options {if option.stream == menu.selected {menu.row = i + int(menu.off)}}
	track_sync_scroll(menu)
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
		track_sync_scroll(menu)
	case sdl.K_DOWN:
		menu.row = min(track_total(menu) - 1, menu.row + 1)
		track_sync_scroll(menu)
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
	menu.row = clamp(menu.row + wheel_steps(event), 0, track_total(menu) - 1)
	track_sync_scroll(menu)
	clear_pointer()
}

track_layout :: proc(renderer: ^sdl.Renderer) {
	if menu := active_track_menu; menu != nil {
		total := track_total(menu)
		if clay.UI(clay.ID(menu.panel_id))(
		{
			layout = {
				sizing = {clay.SizingFixed(TRACK_PANEL_WIDTH), clay.SizingFit()},
				padding = clay.PaddingAll(10),
				childGap = 2,
				layoutDirection = .TopToBottom,
			},
			backgroundColor = TRACK_SURFACE,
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
			) {
				if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}}) {
					label(menu.title, 0, MUTED, .None)
				}
				label(fmt.tprintf("%d / %d", menu.row + 1, total), 0, MUTED, .None)
			}
			start := track_first(menu)
			for row in start ..< min(start + TRACK_ROWS, total) {
				lang, title, enabled := "—", "Off", true
				if !(menu.off && row == 0) {
					option := menu.options[row - int(menu.off)]
					enabled = option.supported
					if sep := strings.index(option.label, " • "); sep > 0 && sep <= 4 {
						lang = option.label[:sep]
						title = option.label[sep + len(" • "):]
					} else {
						lang, title = "", option.label
					}
				}
				hovered := clay.PointerOver(clay.ID(menu.row_id, u32(row)))
				focused := enabled && (row == menu.row || hovered)
				if clay.UI(clay.ID(menu.row_id, u32(row)))(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFixed(52)},
						padding = {14, 14, 0, 0},
						childGap = 12,
						childAlignment = {y = .Center},
					},
					backgroundColor = focused ? FOCUS : clay.Color{},
					cornerRadius = clay.CornerRadiusAll(12),
					clip = {horizontal = true},
				},
				) {
					if clay.UI()(
					{layout = {sizing = {clay.SizingFixed(TRACK_LANG_WIDTH), clay.SizingFit()}}},
					) {
						if lang != "" {label(lang, 0, focused ? TEXT : MUTED, .None)}
					}
					if clay.UI()(
					{
						layout = {
							sizing = {clay.SizingFixed(TRACK_TITLE_WIDTH), clay.SizingFit()},
							childGap = 8,
							childAlignment = {y = .Center},
						},
						clip = {horizontal = true},
					},
					) {
						first := true
						rest := title
						for part in strings.split_iterator(&rest, " • ") {
							if !first {label("•", 0, MUTED, .None)}
							first = false
							label(part, 0, enabled ? TEXT : MUTED, .None)
						}
					}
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
