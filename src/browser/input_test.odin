#+test
package browser

import clay "../../vendor/clay"
import "../library"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
remote_media_keys_use_the_lg_keymap :: proc(t: ^testing.T) {
	for logical in ([2]sdl.Keycode{sdl.K_UNKNOWN, sdl.Keycode(0x200003)}) {
		testing.expect_value(t, input_key(207, logical), sdl.Keycode(sdl.K_MEDIA_PLAY))
		testing.expect_value(t, input_key(119, logical), sdl.Keycode(sdl.K_MEDIA_PAUSE))
		testing.expect_value(t, input_key(412, logical), sdl.Keycode(sdl.K_AC_BACK))
	}
	testing.expect_value(
		t,
		input_key(0, sdl.K_MEDIA_PLAY_PAUSE),
		sdl.Keycode(sdl.K_MEDIA_PLAY_PAUSE),
	)
	testing.expect_value(t, input_key(105, sdl.K_LEFT), sdl.Keycode(sdl.K_LEFT))
}

dispatch_library_pointer :: proc(renderer: ^sdl.Renderer, event: ^sdl.Event) {
	if x, y, down, click, ok := pointer_event(event); ok {
		library_pointer(renderer, x, y, down, click)
	}
}

point_at :: proc(
	t: ^testing.T,
	renderer: ^sdl.Renderer,
	id: clay.ElementId,
	click: bool,
	button: u8 = sdl.BUTTON_LEFT,
) {
	element := clay.GetElementData(id)
	if !testing.expect(t, element.found) {return}
	box := element.boundingBox
	x, y: f32
	assert(
		sdl.RenderCoordinatesToWindow(
			renderer,
			box.x + box.width / 2,
			box.y + box.height / 2,
			&x,
			&y,
		),
	)
	event: sdl.Event
	if click {
		event.button = {
			type   = .MOUSE_BUTTON_DOWN,
			button = button,
			down   = true,
			x      = x,
			y      = y,
		}
		dispatch_library_pointer(renderer, &event)
		event.button.type, event.button.down = .MOUSE_BUTTON_UP, false
	} else {
		event.motion = {
			type = .MOUSE_MOTION,
			x    = x,
			y    = y,
		}
	}
	dispatch_library_pointer(renderer, &event)
}

@(test)
library_pointer_and_wheel_navigation :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		selected = 0; series_index = -1
		tab = .Movie; detail = false; focus = .Grid
		season = -1; catalog_loading, episodes_loading = false, false
		play_enabled = false; play_request = ""
	}
	append(
		&catalog.items,
		library.Item{kind = .Movie, title = "first", media_path = "/movies/first.mkv"},
		library.Item{kind = .Movie, title = "second", media_path = "/movies/second.mkv"},
		library.Item{kind = .Series, title = "show", directory = "/tv/show"},
		library.Item {
			kind = .Episode,
			title = "early",
			directory = "/tv/show/Season 2",
			season = 2,
			episode = 1,
			media_path = "/tv/show/early.mkv",
		},
		library.Item {
			kind = .Episode,
			title = "late",
			directory = "/tv/show/Season 10",
			season = 10,
			episode = 1,
			media_path = "/tv/show/late.mkv",
		},
	)
	play_enabled = true
	refresh_items()

	// Exercise the same input path with scaled, letterboxed coordinates.
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer close()
	assert(init(renderer))
	assert(draw(renderer))
	point_at(t, renderer, clay.ID("card", 1), false)
	testing.expect(t, selected == 0, "hover must not move the rail")
	testing.expect_value(t, play_request, "")
	point_at(t, renderer, clay.ID("card", 1), true, sdl.BUTTON_RIGHT)
	testing.expect_value(t, play_request, "")
	point_at(t, renderer, clay.ID("card", 1), true)
	testing.expect_value(t, selected, 1)
	testing.expect_value(t, play_request, "/movies/second.mkv")
	play_request = ""

	point_at(t, renderer, clay.ID("tab", u32(library.Kind.Series)), true)
	testing.expect_value(t, tab, library.Kind.Series)
	assert(draw(renderer))
	point_at(t, renderer, clay.ID("card", 0), true)
	testing.expect_value(t, series_index, 2)
	testing.expect_value(t, season, 2)
	assert(draw(renderer))
	point_at(t, renderer, clay.ID("season", 10), true)
	testing.expect_value(t, season, 10)
	assert(draw(renderer))
	point_at(t, renderer, clay.ID("card", 0), true)
	testing.expect_value(t, play_request, "/tv/show/late.mkv")
	play_request = ""

	episodes_loading = true
	testing.expect(t, current_view_loading())
	catalog_loading = true
	point_at(t, renderer, clay.ID("tab", u32(library.Kind.Movie)), true)
	testing.expect_value(t, tab, library.Kind.Movie)
	testing.expect_value(t, series_index, -1)
	testing.expect(t, current_view_loading() && !episodes_loading)
	catalog_loading = false
	assert(draw(renderer))
	library_pointer(renderer, -1, -1, true, true)
	testing.expect_value(t, play_request, "")
	_ = set_pointer(renderer, -1, -1, false)

	// Wheel input moves the rail, not the tabs, seasons, or playback.
	focus = .Season
	library_wheel({integer_y = -1})
	testing.expect_value(t, selected, 1)
	testing.expect(t, focus == .Grid)
	library_wheel({integer_y = -100})
	testing.expect_value(t, selected, 1)
	library_wheel({integer_y = 100})
	testing.expect_value(t, selected, 0)
	library_wheel({integer_x = 1})
	testing.expect_value(t, selected, 1)
	library_wheel({integer_x = 1, direction = .FLIPPED})
	testing.expect_value(t, selected, 0)
	library_wheel({integer_y = 1, direction = .FLIPPED})
	testing.expect_value(t, selected, 1)
	library_wheel({x = 0.25, y = -0.25})
	testing.expect_value(t, selected, 1)
	detail = true
	library_wheel({integer_y = 1})
	testing.expect_value(t, selected, 1)
	detail = false
	library_wheel({integer_x = -100})
	testing.expect_value(t, selected, 0)
	testing.expect_value(t, tab, library.Kind.Movie)
	testing.expect_value(t, play_request, "")
	clear(&visible)
	library_wheel({integer_y = -1})
	testing.expect_value(t, selected, 0)
}
