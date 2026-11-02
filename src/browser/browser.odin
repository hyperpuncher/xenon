package browser

import clay "../../vendor/clay"
import "../library"
import "core:fmt"
import vm "core:mem/virtual"
import "core:slice"
import "core:strings"
import sdl "vendor:sdl3"

catalog: library.Catalog
visible: [dynamic]int
selected: int
series_index: int = -1
series_selection: int
tab: library.Kind = .Movie
detail: bool
tabs_focused: bool
running := true
layout_failed: bool

refresh_items :: proc() {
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
	}
	selected = clamp(selected, 0, max(0, len(visible) - 1))
}

activate :: proc() {
	if len(visible) == 0 {return}
	index := visible[selected]
	if catalog.items[index].kind == .Series {
		series_selection = selected
		series_index = index
		season, season_focused = -1, false
		selected = 0
		if request_episodes != nil {loading = !request_episodes(catalog.items[index].directory)}
		refresh_items()
	} else if play_enabled {notice = ""; play_request = catalog.items[index].media_path} else {detail = true}
}

back :: proc() {
	if detail {detail = false; return}
	if series_index >= 0 {
		loading = false
		series_index = -1
		season, season_focused = -1, false
		selected = series_selection
		refresh_items()
		return
	}
	running = false
}

handle_key :: proc(key: sdl.Keycode) {
	switch key {
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		back()
	case sdl.K_TAB:
		if detail || series_index >= 0 {return}
		tab = tab == .Movie ? .Series : .Movie
		selected = 0
		refresh_items()
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		if season_focused {season_focused = false} else if tabs_focused {tabs_focused = false} else if !detail {activate()} else if play_enabled && len(visible) > 0 {notice = ""; play_request = catalog.items[visible[selected]].media_path}
	case sdl.K_LEFT, sdl.K_RIGHT:
		if detail {return}
		if season_focused && len(seasons) > 0 {
			index := clamp(season_index() + (key == sdl.K_LEFT ? -1 : 1), 0, len(seasons) - 1)
			choose_season(seasons[index])
		} else if tabs_focused {
			tab = key == sdl.K_LEFT ? .Movie : .Series
			selected = 0
			refresh_items()
		} else {
			selected = clamp(selected + (key == sdl.K_LEFT ? -1 : 1), 0, max(0, len(visible) - 1))
		}
	case sdl.K_UP:
		if !detail {if series_index < 0 {tabs_focused = true} else {season_focused = true}}
	case sdl.K_DOWN:
		tabs_focused, season_focused = false, false
	}
}

desktop :: proc(root: string, output: string = "") -> bool {
	arena: vm.Arena
	defer vm.arena_destroy(&arena)
	{
		context.allocator = vm.arena_allocator(&arena)
		catalog = library.scan(strings.trim_right(root, "/"))
	}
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
			{.RESIZABLE},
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
				if !event.key.repeat ||
				   (event.key.key != sdl.K_ESCAPE &&
						   event.key.key != sdl.K_AC_BACK &&
						   event.key.raw != 412) {
					key := event.key.raw == 412 ? sdl.K_AC_BACK : event.key.key
					handle_key(key)
				}
			case .MOUSE_BUTTON_DOWN:
				x, y: f32
				if event.button.button == sdl.BUTTON_LEFT &&
				   sdl.RenderCoordinatesFromWindow(
					   renderer,
					   event.button.x,
					   event.button.y,
					   &x,
					   &y,
				   ) {
					clay.SetPointerState({x, y}, true)
					if !detail && series_index < 0 {
						for kind in ([]library.Kind{.Movie, .Series}) {
							if clay.PointerOver(clay.ID("tab", u32(kind))) {
								tab = kind; selected = 0; tabs_focused = false; refresh_items()
							}
						}
					}
					if !detail {
						if series_index >=
						   0 {for value in seasons {if clay.PointerOver(clay.ID("season", u32(value))) {choose_season(value); season_focused = false}}}
						start := rail_start()
						for i in start ..< rail_end() {
							if clay.PointerOver(
								clay.ID("card", u32(i)),
							) {selected = i; activate(); break}
						}
					}
					clay.SetPointerState({-1, -1}, false)
				}
			}
			if !sdl.PollEvent(&event) {break}
		}
		if running && !draw(renderer) {fmt.eprintln(sdl.GetError()); return false}
	}
	return !layout_failed
}
