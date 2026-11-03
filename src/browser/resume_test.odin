#+test
package browser

import clay "../../vendor/clay"
import "../library"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
resume_choice_requires_confirmation_and_preserves_library_selection :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		selected = 0; tab = .Movie; detail = false; running = true
		series_index = -1; series_selection = 0; season = -1
		play_enabled = false; play_request = ""; play_start = 0
		tabs_focused, season_focused = false, false
		resume_lookup = nil; cancel_resume()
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
	resume_lookup = proc(path: string) -> f64 {return(
			path == "/saved.mkv" || path == "/episode.mkv" ? 90 : 0 \
		)}
	refresh_items()
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer close()
	assert(init(renderer))
	activate()
	testing.expect_value(t, play_request, "/fresh.mkv")
	testing.expect_value(t, play_start, 0)
	// A new prompt must suppress an earlier request in the same event batch.
	selected = 1
	activate()
	testing.expect_value(t, resume.path, "/saved.mkv")
	testing.expect_value(t, play_request, "")
	assert(draw(renderer))
	handle_key(sdl.K_RETURN, true)
	testing.expect_value(t, play_request, "")
	point_at(t, renderer, clay.ID("card", 0), true)
	library_wheel({integer_y = 1})
	testing.expect_value(t, selected, 1)
	testing.expect_value(t, play_request, "")
	handle_key(sdl.K_ESCAPE)
	testing.expect(t, resume.path == "" && running && selected == 1)

	activate()
	assert(draw(renderer))
	point_at(t, renderer, clay.ID("resume-choice", 0), false)
	testing.expect_value(t, play_request, "")
	point_at(t, renderer, clay.ID("resume-choice", 0), true)
	testing.expect_value(t, play_request, "/saved.mkv")
	testing.expect_value(t, play_start, 90)
	testing.expect_value(t, resume.path, "")
	play_request = ""

	activate()
	handle_key(sdl.K_RIGHT)
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, play_request, "/saved.mkv")
	testing.expect_value(t, play_start, 0)
	play_request = ""
	activate()
	assert(draw(renderer))
	point_at(t, renderer, clay.ID("resume-choice", 1), true)
	testing.expect_value(t, play_start, 0)
	testing.expect_value(t, play_request, "/saved.mkv")
	testing.expect_value(t, selected, 1)
	_ = set_pointer(renderer, -1, -1, false)

	play_request = ""
	handle_key(sdl.K_TAB)
	activate()
	handle_key(sdl.K_RIGHT)
	activate()
	testing.expect_value(t, resume.path, "/episode.mkv")
	handle_key(sdl.K_ESCAPE, true)
	testing.expect_value(t, resume.path, "/episode.mkv")
	back()
	testing.expect(t, resume.path == "" && running)
	testing.expect_value(t, series_index, 2)
	testing.expect_value(t, season, 3)
	testing.expect_value(t, selected, 1)
	activate()
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, play_request, "/episode.mkv")
	testing.expect_value(t, play_start, 90)
}
