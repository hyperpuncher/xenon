package browser

import "../library"
import "core:fmt"
import "core:slice"
import "core:strings"
import sdl "vendor:sdl3"

catalog: library.Catalog
visible: [dynamic]int
selected: int
series_index: int = -1
tab: library.Kind = .Movie
detail: bool
Focus :: enum {
	Grid,
	Tabs,
	Sort,
	Settings,
	Season,
}
focus: Focus
running := true
layout_failed: bool

position_of :: proc(index: int) -> int {
	for value, position in visible {if value == index {return position}}
	return -1
}

// The sort control only exists above the film and show rails.
sort_available :: proc() -> bool {return series_index < 0 && !detail && len(visible) > 0}

// Keep the item at keep, when it is still visible, instead of its position.
refresh_items :: proc(keep := -1) {
	keep := keep
	if series_index >= 0 && season < 0 {
		if target, ok := last_played_episode(); ok {
			season = catalog.items[target].season
			if keep < 0 {keep = target}
		}
	}
	collect_seasons()
	clear(&visible)
	for item, i in catalog.items {
		if series_index >= 0 {
			if library.belongs_to(item, catalog.items[series_index]) &&
			   item.season == season {append(&visible, i)}
		} else if item.kind == tab {append(&visible, i)}
	}
	if series_index >= 0 {
		slice.sort_by(visible[:], proc(a, b: int) -> bool {
			return later_episode(catalog.items[b], catalog.items[a])
		})
	} else {sort_visible()}
	selected = clamp(selected, 0, max(0, len(visible) - 1))
	if position := position_of(keep); position >= 0 {selected = position}
}

// Keep selection and any open series view intact across a live catalog swap.
replace_catalog :: proc(next: library.Catalog) {
	path := ""
	if len(visible) > 0 {path = catalog.items[visible[selected]].nfo_path}
	series_dir := ""
	if series_index >= 0 && series_index < len(catalog.items) {
		series_dir = catalog.items[series_index].directory
	}
	catalog = next
	image_request_count = 0
	if series_dir != "" {
		series_index = -1
		for item, i in catalog.items {
			if item.kind == .Series && item.directory == series_dir {
				series_index = i
				break
			}
		}
		if series_index < 0 {
			season, focus = -1, .Grid
			episodes_loading = false
		}
	}
	refresh_items()
	if path != "" {
		for index, position in visible {
			if catalog.items[index].nfo_path == path {selected = position; break}
		}
	}
}

activate :: proc() {
	if len(visible) == 0 {return}
	index := visible[selected]
	if catalog.items[index].kind == .Series {
		series_index = index
		season, focus = -1, .Grid
		selected = 0
		episodes_loading =
			request_episodes != nil && request_episodes(catalog.items[index].directory)
		refresh_items()
	} else if play_enabled {request_play()} else {detail = true}
}

back :: proc() {
	if nfs_dlg.open {
		if !nfs_dlg.required && !nfs_dlg.busy {close_nfs_dialog()}
		return
	}
	if settings_open {finish_settings(); return}
	if detail {detail = false; return}
	if series_index >= 0 {
		episodes_loading = false
		if notice == "no episodes could be loaded" {notice = ""}
		parent := series_index
		series_index = -1
		season, focus = -1, .Grid
		refresh_items(parent)
		return
	}
}

@(private = "file")
focus_below_tabs :: proc() -> Focus {
	if series_index >= 0 && len(seasons) > 0 {return .Season}
	return sort_available() ? .Sort : .Grid
}

handle_text_input :: proc(text: string) {
	if nfs_dlg.open {nfs_dialog_text(text)}
}

handle_key :: proc(key: sdl.Keycode, repeated: bool = false, ctrl: bool = false) {
	if nfs_dlg.open {nfs_dialog_key(key, repeated, ctrl); return}
	if repeated &&
	   (key == sdl.K_ESCAPE ||
			   key == sdl.K_AC_BACK ||
			   key == sdl.K_RETURN ||
			   key == sdl.K_KP_ENTER) {return}
	if settings_open {settings_key(key, repeated); return}
	if key == sdl.K_S || key == sdl.K_COMMA {if !repeated {open_settings()}; return}
	// A focused control owns the key until it is left.
	if focus == .Sort {
		switch key {
		case sdl.K_RETURN, sdl.K_KP_ENTER:
			cycle_sort()
		case sdl.K_UP:
			focus = .Tabs
		case sdl.K_DOWN, sdl.K_ESCAPE, sdl.K_AC_BACK:
			focus = .Grid
		}
		return
	}
	if focus == .Settings {
		switch key {
		case sdl.K_RETURN, sdl.K_KP_ENTER:
			open_settings()
		case sdl.K_LEFT:
			focus = .Tabs
		case sdl.K_DOWN, sdl.K_ESCAPE, sdl.K_AC_BACK:
			focus = focus_below_tabs()
		}
		return
	}
	switch key {
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		back()
	case sdl.K_TAB:
		if repeated || detail || series_index >= 0 {return}
		focus = .Grid
		select_tab(tab == .Movie ? .Series : .Movie)
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		if focus == .Season || focus == .Tabs {
			focus = .Grid
			return
		}
		if !detail {activate()} else if play_enabled && len(visible) > 0 {request_play()}
	case sdl.K_LEFT, sdl.K_RIGHT:
		if detail {return}
		if focus == .Season && len(seasons) > 0 {
			index := clamp(season_index() + (key == sdl.K_LEFT ? -1 : 1), 0, len(seasons) - 1)
			choose_season(seasons[index])
		} else if focus == .Tabs {
			if key == sdl.K_RIGHT && tab == .Series {focus = .Settings; return}
			next := key == sdl.K_LEFT ? library.Kind.Movie : library.Kind.Series
			if series_index >= 0 && next != tab {
				back()
				focus = .Tabs
			}
			select_tab(next)
		} else {
			selected = clamp(selected + (key == sdl.K_LEFT ? -1 : 1), 0, max(0, len(visible) - 1))
		}
	case sdl.K_UP:
		if detail {return}
		if series_index >= 0 {
			focus = focus == .Grid && len(seasons) > 0 ? .Season : .Tabs
			return
		}
		if focus != .Tabs {focus = sort_available() ? .Sort : .Tabs}
	case sdl.K_DOWN:
		focus = focus == .Tabs ? focus_below_tabs() : .Grid
	}
}

desktop :: proc(root: string, output: string = "") -> bool {
	catalog = library.scan(strings.trim_right(root, "/"))
	defer library.destroy(&catalog)
	for issue in catalog.issues {fmt.eprintln(issue)}
	if len(catalog.items) == 0 {fmt.eprintln("no library items found"); return false}
	refresh_items()
	snapshot := output != ""
	window: ^sdl.Window
	surface: ^sdl.Surface
	renderer: ^sdl.Renderer
	if !snapshot && !sdl.Init({.VIDEO}) {fmt.eprintln(sdl.GetError()); return false}
	defer sdl.Quit()
	if snapshot {
		surface = sdl.CreateSurface(1920, 1080, .RGBA32)
		if surface == nil {return false}
		renderer = sdl.CreateSoftwareRenderer(surface)
	} else {
		if !sdl.CreateWindowAndRenderer(
			"xenon • library preview",
			1280,
			720,
			{.RESIZABLE, .HIGH_PIXEL_DENSITY},
			&window,
			&renderer,
		) {
			fmt.eprintln(sdl.GetError()); return false
		}
		_ = sdl.SetWindowMinimumSize(window, 960, 540)
	}
	defer if window != nil {sdl.DestroyWindow(window)}
	defer if surface != nil {sdl.DestroySurface(surface)}
	if renderer == nil {fmt.eprintln(sdl.GetError()); return false}
	defer sdl.DestroyRenderer(renderer)
	defer close()
	if !snapshot && !enable_vsync(renderer) {return false}
	load_settings()
	if !init(renderer) {return false}
	if !draw(renderer) {fmt.eprintln(sdl.GetError()); return false}
	if snapshot {
		path := strings.clone_to_cstring(output)
		defer delete(path)
		return sdl.SavePNG(surface, path)
	}
	for running {
		event: sdl.Event
		if !sdl.WaitEvent(&event) {fmt.eprintln(sdl.GetError()); return false}
		for {
			#partial switch event.type {
			case .QUIT:
				running = false
			case .KEY_DOWN:
				clear_pointer()
				key := input_key(event.key.raw, event.key.key)
				handle_key(key, event.key.repeat)
			case .MOUSE_WHEEL:
				library_wheel(event.wheel)
			case .MOUSE_MOTION, .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
				if x, y, down, click, ok := pointer_event(&event); ok {
					library_pointer(renderer, x, y, down, click)
				}
			case .WINDOW_MOUSE_LEAVE:
				clear_pointer()
			}
			if !sdl.PollEvent(&event) {break}
		}
		if running && !draw(renderer) {fmt.eprintln(sdl.GetError()); return false}
	}
	return !layout_failed
}
