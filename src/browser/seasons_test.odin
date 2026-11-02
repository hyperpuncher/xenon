#+test
package browser

import "core:testing"
import sdl "vendor:sdl3"

@(test)
series_show_seasons_and_ok_plays_the_selected_episode :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; series_index = -1; series_selection = 0
		season = -1; season_focused = false
		tab = .Movie; detail = false; tabs_focused = false; running = true
		play_enabled = false; play_request = ""; notice = ""
	}
	append(&catalog.items, {kind = .Series, title = "Show", directory = "/tv/Show"})
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Special",
			directory = "/tv/Show/Specials",
			season = 0,
			episode = 1,
		},
	)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "First",
			directory = "/tv/Show/Season 1",
			season = 1,
			episode = 1,
		},
	)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Second",
			directory = "/tv/Show/Season 2",
			media_path = "/tv/Show/Season 2/Ep.mkv",
			season = 2,
			episode = 1,
		},
	)
	tab, play_enabled = .Series, true
	refresh_items()
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, len(seasons), 3)
	testing.expect_value(t, season, 1)
	testing.expect_value(t, len(visible), 1)
	testing.expect_value(t, count_label(), "1 episode")
	handle_key(sdl.K_UP)
	handle_key(sdl.K_RIGHT)
	testing.expect_value(t, season, 2)
	handle_key(sdl.K_RETURN)
	testing.expect(t, !season_focused && play_request == "")
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, play_request, "/tv/Show/Season 2/Ep.mkv")
	testing.expect(t, !detail)
	back()
	testing.expect_value(t, series_index, -1)
	testing.expect_value(t, selected, 0)
	testing.expect(t, running)
}
