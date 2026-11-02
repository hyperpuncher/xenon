#+test
package browser

import clay "../../vendor/clay"
import "../library"
import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

@(test)
runtime_uses_hours_and_minutes :: proc(t: ^testing.T) {
	testing.expect_value(t, runtime_label("161"), "2 hr 41 min")
	testing.expect_value(t, runtime_label("60"), "1 hr")
	testing.expect_value(t, runtime_label("45"), "45 min")
	testing.expect_value(t, runtime_label("0"), "")
	testing.expect_value(t, runtime_label(""), "")
	testing.expect_value(t, runtime_label("invalid"), "")
}

@(test)
browser_navigation_and_artwork_render_without_a_tv :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil; season = -1; season_focused = false
		selected = 0; series_index = -1; series_selection = 0
		tab = .Movie; detail = false; tabs_focused = false; running = true
	}
	root, err := os.make_directory_temp("/tmp", "xenon-ui-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/poster.png", root)
	defer delete(path)
	cpath := strings.clone_to_cstring(path)
	defer delete(cpath)
	source := sdl.CreateSurface(800, 1200, .RGBA32)
	assert(source != nil)
	assert(sdl.ClearSurface(source, 0.8, 0.1, 0.1, 1))
	assert(sdl.SavePNG(source, cpath))
	sdl.DestroySurface(source)
	for _ in 0 ..< 12 {
		append(
			&catalog.items,
			library.Item {
				kind = .Movie,
				title = "movie",
				plot = "a description",
				poster_path = path,
			},
		)
	}
	append(&catalog.items, library.Item{kind = .Series, title = "show", directory = "/tv/show"})
	append(
		&catalog.items,
		library.Item {
			kind = .Episode,
			title = "later",
			directory = "/tv/show/Season 10",
			season = 10,
			episode = 1,
		},
	)
	append(
		&catalog.items,
		library.Item {
			kind = .Episode,
			title = "earlier",
			directory = "/tv/show/Season 2",
			season = 2,
			episode = 1,
		},
	)
	refresh_items()
	handle_key(sdl.K_LEFT)
	testing.expect_value(t, selected, 0)
	for _ in 0 ..< 20 {handle_key(sdl.K_RIGHT)}
	testing.expect_value(t, selected, 11)
	handle_key(sdl.K_RETURN)
	testing.expect(t, detail)
	handle_key(sdl.K_ESCAPE)
	testing.expect(t, !detail && running)
	handle_key(sdl.K_UP)
	handle_key(sdl.K_RIGHT)
	handle_key(sdl.K_DOWN)
	testing.expect_value(t, tab, .Series)
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, len(visible), 1)
	testing.expect_value(t, len(seasons), 2)
	testing.expect_value(t, catalog.items[visible[0]].season, 2)
	handle_key(sdl.K_UP)
	handle_key(sdl.K_RIGHT)
	handle_key(sdl.K_DOWN)
	testing.expect_value(t, catalog.items[visible[0]].season, 10)
	handle_key(sdl.K_ESCAPE)
	testing.expect_value(t, series_index, -1)
	handle_key(sdl.K_TAB)
	selected = 0

	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	testing.expect(t, draw(renderer))
	peek := clay.GetElementData(clay.ID("card", 7)).boundingBox
	testing.expect(
		t,
		peek.x < 1920 && peek.x + peek.width > 1920,
		"the next poster must remain partly visible at the screen edge",
	)
	red, green: u8
	assert(sdl.ReadSurfacePixel(surface, 180, 800, &red, &green, nil, nil))
	testing.expect(
		t,
		red > 180 && green < 60,
		"server artwork must remain visible, not covered by a layout rectangle",
	)
	selected = 1
	testing.expect(t, draw(renderer))
	previous := clay.GetElementData(clay.ID("card", 0)).boundingBox
	testing.expect(t, previous.x < 0 && previous.x + previous.width > 0)
	assert(
		sdl.ReadSurfacePixel(
			surface,
			0,
			i32(previous.y + previous.height / 2),
			&red,
			&green,
			nil,
			nil,
		),
	)
	testing.expect(
		t,
		red > 180 && green < 60,
		"the partial previous poster must reach the left screen edge",
	)
	selected = 0
	fitted, owned := fit_text(fonts[0], "a long café title that does not fit", 140)
	defer if owned {delete(fitted)}
	testing.expect(t, owned && strings.has_suffix(fitted, "…"))
	width: c.int
	assert(ttf.GetStringSize(fonts[0], raw_data(fitted), c.size_t(len(fitted)), &width, nil))
	testing.expect(t, width <= 140)

	// Reopening must not use the previous layout arena or text engine.
	close()
	if testing.expect(t, init(renderer)) {
		refresh_items()
		testing.expect(t, draw(renderer))
	}
}
