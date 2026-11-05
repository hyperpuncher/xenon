#+test
package browser

import clay "../../vendor/clay"
import "../library"
import pref "../preferences"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
library_orders_reset_selection_on_sort_changes_and_keep_episode_order :: proc(t: ^testing.T) {
	defer {
		close_settings_store()
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected, series_index, season = 0, -1, -1
		tab, detail, focus = .Movie, false, .Grid
		played_lookup = nil
	}
	append(
		&catalog.items,
		library.Item {
			title = "Zulu",
			year = "1950",
			added_at = 40,
			media_path = "/z",
			nfo_path = "/z.nfo",
		},
		library.Item {
			title = "apple",
			year = "2026",
			added_at = 20,
			media_path = "/a",
			nfo_path = "/a.nfo",
		},
		library.Item{title = "Banana", added_at = 30, media_path = "/b", nfo_path = "/b.nfo"},
		library.Item{kind = .Series, title = "A show", directory = "/tv/a", added_at = 1},
		library.Item {
			kind = .Episode,
			title = "first alphabetically",
			directory = "/tv/a/Season 1",
			season = 1,
			episode = 2,
		},
		library.Item {
			kind = .Episode,
			title = "last alphabetically",
			directory = "/tv/a/Season 1",
			season = 1,
			episode = 1,
		},
		library.Item{title = "APPLE", added_at = 20, media_path = "/a2", nfo_path = "/a2.nfo"},
		library.Item{kind = .Series, title = "Z show", directory = "/tv/z", added_at = 2},
	)
	played_lookup = proc(item: library.Item) -> i64 {
		if item.kind == .Series {return item.added_at}
		if item.media_path == "/a" {return 200}
		if item.media_path == "/b" {return 100}
		return 0
	}
	for sample in ([]struct {
			mode: pref.Sort,
			want: [4]int,
		}{{.Alphabetic, {1, 6, 2, 0}}, {.Newest, {0, 2, 1, 6}}, {.Last_Played, {1, 2, 6, 0}}}) {
		preferences.sort = sample.mode
		want := sample.want
		refresh_items()
		testing.expect(t, slice.equal(visible[:], want[:]), fmt.tprintf("mode: %v", sample.mode))
	}
	preferences.sort = .Alphabetic
	refresh_items()
	for first in ([]string{"/z", "/a", "/a"}) {
		selected = len(visible) - 1
		cycle_sort()
		testing.expect_value(t, selected, 0)
		testing.expect_value(t, catalog.items[visible[selected]].media_path, first)
	}
	preferences.sort = .Alphabetic
	select_tab(.Series)
	activate()
	for mode in pref.Sort {
		preferences.sort = mode
		refresh_items()
		testing.expect(t, slice.equal(visible[:], []int{5, 4}))
	}
	back()
	testing.expect(
		t,
		visible[selected] == 3,
		"return to the same series after its root order changes",
	)
	played_lookup = nil
	refresh_items()
	testing.expect(t, visible[0] == 3, "unknown playback history falls back to alphabetic order")
}

@(test)
remote_and_pointer_sorting_save_the_tab_and_order_and_retry_failed_writes :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-library-view-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/settings.json", root)
	defer delete(path)
	append(
		&catalog.items,
		library.Item{title = "movie"},
		library.Item{kind = .Series, title = "show"},
	)
	defer {
		delete(catalog.items); catalog = {}
		tab, selected, series_index = .Movie, 0, -1
		focus, notice = .Grid, ""
	}
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	settings_path = strings.clone(path)
	save_settings = proc(config: pref.Config) -> bool {return pref.save(settings_path, config)}
	restore_library_view()
	handle_key(sdl.K_UP)
	testing.expect(t, focus == .Sort)
	handle_key(sdl.K_UP)
	handle_key(sdl.K_RIGHT)
	testing.expect_value(t, tab, library.Kind.Series)
	handle_key(sdl.K_RIGHT)
	testing.expect(t, focus == .Settings)
	handle_key(sdl.K_DOWN)
	testing.expect(t, focus == .Sort)
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, preferences.sort, pref.Sort.Newest)
	handle_key(sdl.K_RETURN, true)
	testing.expect(t, preferences.sort == .Newest, "held OK must not cycle repeatedly")
	handle_key(sdl.K_UP)
	testing.expect(t, focus == .Tabs)
	handle_key(sdl.K_DOWN)
	handle_key(sdl.K_DOWN)
	testing.expect(t, focus == .Grid)
	assert(draw(renderer))
	summary := clay.GetElementData(clay.ID("library-summary")).boundingBox
	button := clay.GetElementData(clay.ID("sort-button")).boundingBox
	rail := clay.GetElementData(clay.ID("rail")).boundingBox
	settings := clay.GetElementData(clay.ID("settings-button")).boundingBox
	testing.expect_value(t, button.width, settings.width)
	testing.expect_value(t, button.height, settings.height)
	testing.expect_value(t, button.width, button.height)
	testing.expect_value(t, button.x, summary.x)
	testing.expect(
		t,
		button.y >= summary.y && button.y + button.height <= summary.y + summary.height,
	)
	testing.expect(t, button.y + button.height <= rail.y, "sorting belongs above the posters")
	point_at(t, renderer, clay.ID("sort-button"), true)
	testing.expect_value(t, preferences.sort, pref.Sort.Last_Played)
	saved, ok := pref.load(path)
	testing.expect(t, ok && saved.library_tab == .Series && saved.sort == .Last_Played)
	testing.expect_value(t, saved.audio, pref.DEFAULT.audio)

	staging := fmt.aprintf("%s.new", path)
	defer delete(staging)
	assert(os.make_directory(staging) == nil)
	assert(os.write_entire_file(fmt.tprintf("%s/block", staging), "occupied") == nil)
	cycle_sort()
	testing.expect(t, settings_dirty && notice != "")
	preserved, preserved_ok := pref.load(path)
	testing.expect(t, preserved_ok && preserved == saved)
	assert(os.remove_all(staging) == nil)
	assert(write_settings())
	testing.expect(t, !settings_dirty && notice == "")
	close_settings_store()
	preferences, ok = pref.load(path)
	assert(ok)
	restore_library_view()
	testing.expect_value(t, tab, library.Kind.Series)
	testing.expect_value(t, preferences.sort, pref.Sort.Alphabetic)
}

@(test)
library_icon_buttons_keep_the_backdrop_visible_when_hovered_or_pressed :: proc(t: ^testing.T) {
	append(&catalog.items, library.Item{title = "film", fanart_path = "/hover-red.jpg"})
	defer {
		delete(catalog.items); catalog = {}
		tab, selected, series_index = .Movie, 0, -1
		focus = .Grid
	}
	refresh_items()
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	backdrop := sdl.CreateSurface(2, 2, .RGBA32)
	assert(backdrop != nil)
	defer sdl.DestroySurface(backdrop)
	assert(sdl.ClearSurface(backdrop, 1, 0, 0, 1))
	width, height := backdrop_pixels()
	publish_image(
		renderer,
		{path = "/hover-red.jpg", width = width, height = height, backdrop = true},
		backdrop,
	)
	// Hover must also remain transparent after keyboard focus selected a tab.
	focus = .Tabs
	for id in ([]clay.ElementId{clay.ID("tab", u32(library.Kind.Movie)), clay.ID("tab", u32(library.Kind.Series)), clay.ID("settings-button"), clay.ID("sort-button")}) {
		for held in ([]bool{false, true}) {
			assert(draw(renderer))
			box := clay.GetElementData(id).boundingBox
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
			library_pointer(renderer, x, y, held, false)
			assert(draw(renderer))
			red, green: u8
			// Sample the button fill, outside its icon and rounded corners.
			assert(
				sdl.ReadSurfacePixel(
					surface,
					i32(box.x + 8),
					i32(box.y + box.height / 2),
					&red,
					&green,
					nil,
					nil,
				),
			)
			testing.expect(
				t,
				int(red) > int(green) + 2,
				"the red backdrop must show through the neutral button fill",
			)
		}
	}
}
