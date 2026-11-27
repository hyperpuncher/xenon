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
			x, y := catalog.items[a], catalog.items[b]
			if x.season != y.season {return x.season < y.season}
			return x.episode < y.episode
		})
	} else {sort_visible()}
	selected = clamp(selected, 0, max(0, len(visible) - 1))
	if position := position_of(keep); position >= 0 {selected = position}
}

// The owner keeps the previous catalog alive until borrowed worker paths are released.
replace_catalog :: proc(next: library.Catalog) {
	path := ""
	if len(visible) > 0 {path = catalog.items[visible[selected]].nfo_path}
	catalog = next
	refresh_items()
	for index, position in visible {
		if catalog.items[index].nfo_path == path {selected = position; break}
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
	if settings_open {finish_settings(); return}
	if resume.path != "" {cancel_resume(); return}
	if detail {detail = false; return}
	if series_index >= 0 {
		episodes_loading = false
		parent := series_index
		series_index = -1
		season, focus = -1, .Grid
		refresh_items(parent)
		return
	}
	running = false
}

handle_key :: proc(key: sdl.Keycode, repeated: bool = false) {
	if repeated &&
	   (key == sdl.K_ESCAPE ||
			   key == sdl.K_AC_BACK ||
			   key == sdl.K_RETURN ||
			   key == sdl.K_KP_ENTER) {return}
	if settings_open {settings_key(key, repeated); return}
	if resume.path != "" {resume_key(key); return}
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
			focus = sort_available() ? .Sort : .Grid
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
			select_tab(key == sdl.K_LEFT ? .Movie : .Series)
		} else {
			selected = clamp(selected + (key == sdl.K_LEFT ? -1 : 1), 0, max(0, len(visible) - 1))
		}
	case sdl.K_UP:
		if detail {return}
		if series_index >= 0 {
			focus = .Season
			return
		}
		if focus != .Tabs {focus = sort_available() ? .Sort : .Tabs}
	case sdl.K_DOWN:
		focus = focus == .Tabs && sort_available() ? .Sort : .Grid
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
			"xenon · library preview",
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
				_ = set_pointer(renderer, -1, -1, false)
				key := input_key(event.key.raw, event.key.key)
				handle_key(key, event.key.repeat)
			case .MOUSE_WHEEL:
				library_wheel(event.wheel)
			case .MOUSE_MOTION:
				library_pointer(
					renderer,
					event.motion.x,
					event.motion.y,
					.LEFT in event.motion.state,
					false,
				)
			case .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
				if event.button.button == sdl.BUTTON_LEFT {
					library_pointer(
						renderer,
						event.button.x,
						event.button.y,
						event.button.down,
						event.button.down,
					)
				}
			case .WINDOW_MOUSE_LEAVE:
				_ = set_pointer(renderer, -1, -1, false)
			}
			if !sdl.PollEvent(&event) {break}
		}
		if running && !draw(renderer) {fmt.eprintln(sdl.GetError()); return false}
	}
	return !layout_failed
}
