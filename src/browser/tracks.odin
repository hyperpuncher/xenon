package browser

import clay "../../vendor/clay"
import "core:c"
import "core:fmt"
import "core:math"
import "core:strings"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

Track_Option :: struct {
	stream:    i32,
	label:     string,
	supported: bool,
	badge:     string,
}
Track_Menu :: struct {
	options:                            [dynamic]Track_Option, // owns labels and badges
	selected:                           i32,
	request:                            Maybe(i32),
	row, scroll:                        int,
	off:                                bool,
	panel_width, panel_scale:           f32,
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
TRACK_PANEL_MIN_WIDTH :: 320
TRACK_PANEL_MAX_WIDTH :: 720
TRACK_PANEL_PAD :: 10
TRACK_ROW_PAD_X :: 14
TRACK_ROW_GAP :: 14
TRACK_CHECK_WIDTH :: 24
TRACK_BADGE_PAD_X :: 10
TRACK_SURFACE :: clay.Color{24, 24, 24, 216}
TRACK_BADGE_SURFACE :: clay.Color{255, 255, 255, 18}
TRACK_BADGE_FOCUS :: clay.Color{255, 255, 255, 34}

@(private = "file")
track_text_width :: proc(text: string) -> f32 {
	if text == "" || fonts[0] == nil || font_scale <= 0 {return 0}
	w: c.int
	if !ttf.GetStringSize(fonts[0], raw_data(text), c.size_t(len(text)), &w, nil) {return 0}
	return math.ceil(f32(w) / font_scale)
}

// Compute a stable width across every track in the menu so scrolling never shifts the panel.
@(private = "file")
track_panel_width :: proc(menu: ^Track_Menu) -> f32 {
	if menu.panel_width > 0 && menu.panel_scale == font_scale {return menu.panel_width}
	dot_w := track_text_width("•") + 16
	max_label: f32 = menu.off ? track_text_width("Off") : 0
	max_badge: f32 = 0
	for option in menu.options {
		w: f32 = 0
		rest := option.label
		first := true
		for part in strings.split_iterator(&rest, " • ") {
			if !first {w += dot_w}
			first = false
			w += track_text_width(part)
		}
		max_label = max(max_label, w)
		if option.badge != "" {
			max_badge = max(max_badge, track_text_width(option.badge) + 2 * TRACK_BADGE_PAD_X)
		}
	}
	chrome: f32 =
		2 * TRACK_PANEL_PAD + 2 * TRACK_ROW_PAD_X + TRACK_CHECK_WIDTH + TRACK_ROW_GAP + 16
	if max_badge > 0 {chrome += max_badge + TRACK_ROW_GAP + 4}
	menu.panel_width = clamp(max_label + chrome, TRACK_PANEL_MIN_WIDTH, TRACK_PANEL_MAX_WIDTH)
	menu.panel_scale = font_scale
	return menu.panel_width
}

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
	for option in menu.options {
		delete(option.label)
		delete(option.badge)
	}
	delete(menu.options); menu.options = nil
	menu.selected, menu.request, menu.row, menu.scroll = -1, nil, 0, 0
	menu.panel_width, menu.panel_scale = 0, 0
	if active_track_menu == menu {active_track_menu = nil}
}

open_track_menu :: proc(menu: ^Track_Menu) {
	if len(menu.options) == 0 {return}
	active_track_menu, menu.row, menu.scroll = menu, 0, 0
	menu.panel_width = 0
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
		panel_width := track_panel_width(menu)
		if clay.UI(clay.ID(menu.panel_id))(
		{
			layout = {
				sizing = {clay.SizingFixed(panel_width), clay.SizingFit()},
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
			row_inner := panel_width - 2 * TRACK_PANEL_PAD - 2 * TRACK_ROW_PAD_X
			for row in start ..< min(start + TRACK_ROWS, total) {
				text, badge, enabled := "Off", "", true
				if !(menu.off && row == 0) {
					option := menu.options[row - int(menu.off)]
					text, badge, enabled = option.label, option.badge, option.supported
				}
				badge_w := badge != "" ? track_text_width(badge) + 2 * TRACK_BADGE_PAD_X : 0
				title_w := max(
					f32(0),
					row_inner -
					TRACK_CHECK_WIDTH -
					TRACK_ROW_GAP -
					(badge_w > 0 ? badge_w + TRACK_ROW_GAP : 0),
				)
				hovered := clay.PointerOver(clay.ID(menu.row_id, u32(row)))
				focused := enabled && (row == menu.row || hovered)
				if clay.UI(clay.ID(menu.row_id, u32(row)))(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFixed(52)},
						padding = {TRACK_ROW_PAD_X, TRACK_ROW_PAD_X, 0, 0},
						childGap = TRACK_ROW_GAP,
						childAlignment = {y = .Center},
					},
					backgroundColor = focused ? FOCUS : clay.Color{},
					cornerRadius = clay.CornerRadiusAll(12),
					clip = {horizontal = true},
				},
				) {
					if clay.UI()(
					{
						layout = {
							sizing = {clay.SizingFixed(title_w), clay.SizingFit()},
							childGap = 8,
							childAlignment = {y = .Center},
						},
						clip = {horizontal = true},
					},
					) {
						first := true
						rest := text
						for part in strings.split_iterator(&rest, " • ") {
							if !first {label("•", 0, MUTED, .None)}
							color := !enabled ? MUTED : (first || focused ? TEXT : MUTED)
							first = false
							label(part, 0, color, .None)
						}
					}
					if badge != "" {
						if clay.UI(clay.ID("track-badge", u32(row)))(
						{
							layout = {
								sizing = {clay.SizingFixed(badge_w), clay.SizingFit()},
								padding = {TRACK_BADGE_PAD_X, TRACK_BADGE_PAD_X, 4, 4},
								childAlignment = {x = .Center, y = .Center},
							},
							backgroundColor = focused ? TRACK_BADGE_FOCUS : TRACK_BADGE_SURFACE,
							cornerRadius = clay.CornerRadiusAll(8),
						},
						) {
							label(badge, 0, focused && enabled ? TEXT : MUTED, .None)
						}
					}
					if track_selected(menu, row) {
						tinted_icon(renderer, .Check, TEXT, TRACK_CHECK_WIDTH)
					} else if clay.UI()(
					{
						layout = {
							sizing = {
								clay.SizingFixed(TRACK_CHECK_WIDTH),
								clay.SizingFixed(TRACK_CHECK_WIDTH),
							},
						},
					},
					) {}
				}
			}
		}
	}
}
