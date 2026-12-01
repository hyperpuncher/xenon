#+test
package browser

import "../library"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
activate_resumes_saved_position_directly :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; tab = .Movie; detail = false; running = true
		series_index = -1; season = -1
		play_enabled = false; play_request = ""; play_start = 0
		focus = .Grid
		resume_lookup = nil
	}
	append(
		&catalog.items,
		library.Item{kind = .Movie, title = "fresh", media_path = "/fresh.mkv"},
		library.Item{kind = .Movie, title = "saved", media_path = "/saved.mkv"},
		library.Item{kind = .Series, title = "show", directory = "/show"},
		library.Item {
			kind = .Episode,
			title = "first",
			directory = "/show/Season 3",
			season = 3,
			episode = 1,
			media_path = "/first.mkv",
		},
		library.Item {
			kind = .Episode,
			title = "saved episode",
			directory = "/show/Season 3",
			season = 3,
			episode = 2,
			media_path = "/episode.mkv",
		},
	)
	play_enabled = true
	resume_lookup = proc(path: string) -> f64 {
		return path == "/saved.mkv" || path == "/episode.mkv" ? 90 : 0
	}
	refresh_items()

	activate()
	testing.expect_value(t, play_request, "/fresh.mkv")
	testing.expect_value(t, play_start, 0)

	selected = 1
	activate()
	testing.expect_value(t, play_request, "/saved.mkv")
	testing.expect_value(t, play_start, 90)

	play_request = ""
	handle_key(sdl.K_TAB)
	activate()
	handle_key(sdl.K_RIGHT)
	activate()
	testing.expect_value(t, play_request, "/episode.mkv")
	testing.expect_value(t, play_start, 90)
}
