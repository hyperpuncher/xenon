package browser

import clay "../../vendor/clay"
import pref "../preferences"
import "core:fmt"
import "core:strings"
import sdl "vendor:sdl3"

preferences := pref.DEFAULT
settings_open, settings_dirty: bool
settings_row: int
settings_error, settings_path: string
save_settings: proc(config: pref.Config) -> bool

load_settings :: proc() {
	directory := sdl.GetPrefPath("hyperpuncher", "xenon")
	if directory == nil {fmt.eprintln("settings unavailable:", sdl.GetError()); return}
	defer sdl.free(rawptr(directory))
	settings_path = strings.concatenate({string(cstring(directory)), "settings.json"})
	ok: bool
	preferences, ok = pref.load(settings_path)
	if !ok {fmt.eprintln("invalid settings; using defaults")}
	save_settings = proc(config: pref.Config) -> bool {return pref.save(settings_path, config)}
	restore_library_view()
}

write_settings :: proc() -> bool {
	if settings_dirty && save_settings != nil && !save_settings(preferences) {
		settings_error = "Could not save settings; press Back to retry"
		return false
	}
	settings_dirty, settings_error = false, ""
	if notice == LIBRARY_SAVE_ERROR {notice = ""}
	return true
}

close_settings_store :: proc() {
	if !write_settings() {fmt.eprintln("cannot save settings")}
	delete(settings_path); settings_path = ""
	save_settings = nil
	preferences = pref.DEFAULT
	settings_open, settings_dirty, focus = false, false, .Grid
	settings_row, settings_error = 0, ""
}

open_settings :: proc() {settings_open, settings_row, settings_error = true, 0, ""}

finish_settings :: proc() {
	if !write_settings() {return}
	settings_open, focus = false, .Grid
}

cycle_setting :: proc(row, step: int) {
	if row < 0 || row >= 12 {return}
	order := &preferences.audio
	if row >= 6 {order = &preferences.subtitles}
	index := row % 6
	lang := pref.Language((int(order[index]) + step + len(pref.LANGUAGES)) % len(pref.LANGUAGES))
	pref.set_language(order, index, lang)
	settings_dirty, settings_error = true, ""
}

settings_key :: proc(key: sdl.Keycode, repeated: bool) {
	switch key {
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		if !repeated {finish_settings()}
	case sdl.K_UP:
		settings_row = max(0, settings_row - 1)
	case sdl.K_DOWN:
		settings_row = min(12, settings_row + 1)
	case sdl.K_LEFT:
		cycle_setting(settings_row, -1)
	case sdl.K_RIGHT:
		cycle_setting(settings_row, 1)
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		if !repeated {if settings_row == 12 {finish_settings()} else {cycle_setting(settings_row, 1)}}
	}
}

settings_pointer :: proc() {
	if clay.PointerOver(clay.ID("settings-done")) ||
	   clay.PointerOver(clay.ID("settings-close")) {finish_settings(); return}
	for row in 0 ..< 12 {
		for step, i in ([]int{-1, 1}) {
			if clay.PointerOver(clay.ID("settings-change", u32(row * 2 + i))) {
				settings_row = row; cycle_setting(row, step); return
			}
		}
	}
}

setting_row :: proc(renderer: ^sdl.Renderer, column, index, row: int) {
	lang := column == 0 ? preferences.audio[index] : preferences.subtitles[index]
	active := settings_row == row
	if clay.UI(clay.ID("settings-language", u32(row)))(
	{
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingFixed(56)},
			padding = {12, 12, 0, 0},
			childGap = 12,
			childAlignment = {y = .Center},
		},
		backgroundColor = active ? FOCUS : (clay.PointerOver(clay.ID("settings-language", u32(row))) ? {48, 48, 48, 140} : clay.Color{}),
		cornerRadius = clay.CornerRadiusAll(12),
	},
	) {
		label(fmt.tprintf("%d", index + 1), 0, MUTED, .None)
		if clay.UI()(
		{layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}},
		) {label(pref.LANGUAGES[lang].name, 0, lang == .None ? MUTED : TEXT, .None)}
		for step, i in ([]int{-1, 1}) {
			id := clay.ID("settings-change", u32(row * 2 + i))
			hovered, held := clay.PointerOver(id), pressed(id)
			if clay.UI(id)(
			{
				layout = {
					sizing = {clay.SizingFixed(40), clay.SizingFixed(40)},
					padding = clay.PaddingAll(8),
				},
				backgroundColor = button_background(active && focus == .Settings, hovered, held),
				cornerRadius = clay.CornerRadiusAll(10),
			},
			) {tinted_icon(renderer, step < 0 ? "app/icons/chevron-left.svg" : "app/icons/chevron-right.svg", hovered || held ? TEXT : MUTED, 24)}
		}
	}
}

settings_dialog :: proc(renderer: ^sdl.Renderer) {
	if !settings_open {return}
	if clay.UI(clay.ID("settings-overlay"))(
	{
		layout = {
			sizing = {clay.SizingFixed(1920), clay.SizingFixed(1080)},
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = {0, 0, 0, 190},
		floating = {attachTo = .Root, zIndex = 20},
	},
	) {
		if clay.UI(clay.ID("settings-dialog"))(
		{
			layout = {
				sizing = {clay.SizingFixed(1200), clay.SizingFit()},
				padding = clay.PaddingAll(44),
				childGap = 26,
				layoutDirection = .TopToBottom,
			},
			backgroundColor = SURFACE,
			cornerRadius = clay.CornerRadiusAll(28),
		},
		) {
			if clay.UI()(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingFit()},
					childAlignment = {y = .Center},
				},
			},
			) {
				if clay.UI()(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFit()},
						childGap = 6,
						layoutDirection = .TopToBottom,
					},
				},
				) {label("Language Settings", 1)}
				close := clay.ID("settings-close")
				hovered, held := clay.PointerOver(close), pressed(close)
				if clay.UI(close)(
				{
					layout = {
						sizing = {clay.SizingFixed(44), clay.SizingFixed(44)},
						padding = clay.PaddingAll(10),
					},
					backgroundColor = button_background(false, hovered, held),
					cornerRadius = clay.CornerRadiusAll(12),
				},
				) {tinted_icon(renderer, "app/icons/x.svg", hovered || held ? TEXT : MUTED, 24)}
			}
			if clay.UI()(
			{layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}, childGap = 20}},
			) {
				for column in 0 ..< 2 {
					if clay.UI()(
					{
						layout = {
							sizing = {clay.SizingGrow(), clay.SizingFit()},
							padding = clay.PaddingAll(18),
							childGap = 4,
							layoutDirection = .TopToBottom,
						},
						backgroundColor = {30, 30, 30, 255},
						cornerRadius = clay.CornerRadiusAll(18),
					},
					) {
						label(column == 0 ? "Audio" : "Subtitles", 1)
						label("Fallback Order", 0, MUTED, .None)
						if clay.UI()(
						{layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(8)}}},
						) {}
						for index in 0 ..< 6 {setting_row(renderer, column, index, column * 6 + index)}
					}
				}
			}
			if clay.UI()(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingFit()},
					childGap = 24,
					childAlignment = {y = .Center},
				},
			},
			) {
				if clay.UI()(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFit()},
						childGap = 4,
						layoutDirection = .TopToBottom,
					},
				},
				) {if settings_error != "" {label(settings_error, 0, MUTED)}}
				done := clay.ID("settings-done")
				active, held := settings_row == 12 || clay.PointerOver(done), pressed(done)
				if clay.UI(done)(
				{
					layout = {
						sizing = {clay.SizingFixed(168), clay.SizingFixed(52)},
						childAlignment = {x = .Center, y = .Center},
					},
					backgroundColor = held ? {214, 214, 214, 255} : (active ? {255, 255, 255, 255} : TEXT),
					cornerRadius = clay.CornerRadiusAll(14),
				},
				) {label("Done", 0, SURFACE, .None)}
			}
		}
	}
}
