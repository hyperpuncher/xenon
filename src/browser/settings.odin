package browser

import clay "../../vendor/clay"
import pref "../preferences"
import "../storage"
import "core:fmt"
import "core:strings"
import sdl "vendor:sdl3"

SETTINGS_NFS_ROW :: 12
SETTINGS_DONE_ROW :: 13

preferences := pref.DEFAULT
view_state := pref.DEFAULT_STATE
settings_open, settings_dirty, view_state_dirty: bool
settings_row: int
settings_error, settings_path, state_path: string
save_settings: proc(config: pref.Config) -> bool
save_view_state: proc(state: pref.View_State) -> bool

load_settings :: proc(explicit_path: string = "") {
	delete(settings_path); settings_path = ""
	if explicit_path != "" {
		settings_path = strings.clone(explicit_path)
	} else if path, ok := storage.app_path(.Config, "config.json"); ok {
		settings_path = path
	} else {
		fmt.eprintln("config directory unavailable")
	}
	pref.destroy(&preferences)
	if settings_path != "" {
		ok: bool
		preferences, ok = pref.load(settings_path)
		if !ok {fmt.eprintln("invalid config; using defaults")}
		save_settings = proc(config: pref.Config) -> bool {return pref.save(settings_path, config)}
	} else {
		preferences = pref.DEFAULT
		save_settings = nil
	}

	delete(state_path); state_path = ""
	if path, ok := storage.app_path(.State, "state.json"); ok {
		state_path = path
		loaded, ok_state := pref.load_state(state_path)
		if !ok_state {fmt.eprintln("invalid state; using defaults")}
		view_state = loaded
		save_view_state = proc(state: pref.View_State) -> bool {return pref.save_state(
				state_path,
				state,
			)}
	} else {
		view_state = pref.DEFAULT_STATE
		save_view_state = nil
	}
	restore_library_view()
}

write_settings :: proc() -> bool {
	if settings_dirty && save_settings != nil && !save_settings(preferences) {
		settings_error = "Could not save config; press Back to retry"
		return false
	}
	settings_dirty, settings_error = false, ""
	return true
}

write_view_state :: proc() -> bool {
	if view_state_dirty && save_view_state != nil && !save_view_state(view_state) {
		return false
	}
	view_state_dirty = false
	if notice == LIBRARY_SAVE_ERROR {notice = ""}
	return true
}

close_settings_store :: proc() {
	if !write_settings() {fmt.eprintln("cannot save config")}
	if !write_view_state() {fmt.eprintln("cannot save view state")}
	close_nfs_dialog()
	delete(settings_path); settings_path = ""
	delete(state_path); state_path = ""
	save_settings = nil
	save_view_state = nil
	pref.destroy(&preferences)
	preferences = pref.DEFAULT
	view_state = pref.DEFAULT_STATE
	settings_open, settings_dirty, view_state_dirty, focus = false, false, false, .Grid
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
		settings_row = min(SETTINGS_DONE_ROW, settings_row + 1)
	case sdl.K_LEFT:
		if settings_row < SETTINGS_NFS_ROW {cycle_setting(settings_row, -1)}
	case sdl.K_RIGHT:
		if settings_row < SETTINGS_NFS_ROW {cycle_setting(settings_row, 1)}
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		if !repeated {
			if settings_row == SETTINGS_DONE_ROW {
				finish_settings()
			} else if settings_row == SETTINGS_NFS_ROW {
				open_nfs_dialog(false)
			} else {
				cycle_setting(settings_row, 1)
			}
		}
	}
}

settings_pointer :: proc() {
	if clay.PointerOver(clay.ID("settings-done")) ||
	   clay.PointerOver(clay.ID("settings-close")) {finish_settings(); return}
	if clay.PointerOver(clay.ID("settings-nfs")) {
		settings_row = SETTINGS_NFS_ROW
		open_nfs_dialog(false)
		return
	}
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
			) {tinted_icon(renderer, step < 0 ? .Chevron_left : .Chevron_right, hovered || held ? TEXT : MUTED, 24)}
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
				) {label("Settings", 1)}
				dialog_close_button(renderer, clay.ID("settings-close"))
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
			nfs_id := clay.ID("settings-nfs")
			nfs_active := settings_row == SETTINGS_NFS_ROW
			nfs_hovered := clay.PointerOver(nfs_id)
			if clay.UI(nfs_id)(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingFixed(64)},
					padding = {20, 20, 0, 0},
					childGap = 16,
					childAlignment = {y = .Center},
				},
				backgroundColor = nfs_active ? FOCUS : (nfs_hovered ? {48, 48, 48, 180} : {30, 30, 30, 255}),
				cornerRadius = clay.CornerRadiusAll(16),
			},
			) {
				label("NFS Library", 0, TEXT, .None)
				if clay.UI()(
				{
					layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}},
					clip = {horizontal = true},
				},
				) {
					summary :=
						pref.has_nfs(preferences) ? fmt.tprintf("%s • %s", preferences.export_url, preferences.media_root) : "Not configured"
					label(summary, 0, MUTED, .None)
				}
				if clay.UI()(
				{
					layout = {
						sizing = {clay.SizingFit(), clay.SizingFit()},
						padding = {14, 14, 6, 6},
						childAlignment = {y = .Center},
					},
					backgroundColor = nfs_active || nfs_hovered ? {255, 255, 255, 28} : {255, 255, 255, 16},
					cornerRadius = clay.CornerRadiusAll(10),
				},
				) {label("Edit", 0, nfs_active || nfs_hovered ? TEXT : MUTED, .None)}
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
				dialog_button(
					clay.ID("settings-done"),
					"Done",
					168,
					true,
					settings_row == SETTINGS_DONE_ROW,
					false,
				)
			}
		}
	}
}
