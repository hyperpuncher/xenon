#+test
package browser

import clay "../../vendor/clay"
import "../library"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
series_show_seasons_and_ok_plays_the_selected_episode :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; series_index = -1
		season = -1
		tab = .Movie; detail = false; focus = .Grid; running = true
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
			year = "2019",
			directory = "/tv/Show/Season 1",
			season = 1,
			episode = 1,
		},
	)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Next year",
			year = "2020",
			directory = "/tv/Show/Season 1",
			season = 1,
			episode = 2,
		},
	)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Second",
			year = "2021",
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
	testing.expect_value(t, len(visible), 2)
	testing.expect_value(t, count_label(), "2 episodes")
	testing.expect_value(t, season_year(), "2019")
	handle_key(sdl.K_RIGHT)
	testing.expect_value(t, catalog.items[visible[selected]].year, "2020")
	testing.expect_value(t, season_year(), "2019")
	handle_key(sdl.K_UP)
	handle_key(sdl.K_RIGHT)
	testing.expect_value(t, season, 2)
	testing.expect_value(t, season_year(), "2021")
	catalog.items[visible[0]].year = ""
	testing.expect_value(t, season_year(), "")
	handle_key(sdl.K_RETURN)
	testing.expect(t, focus == .Grid && play_request == "")
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, play_request, "/tv/Show/Season 2/Ep.mkv")
	testing.expect(t, !detail)

	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	assert(draw(renderer))
	thumbnail := clay.GetElementData(clay.ID("card-art", 0)).boundingBox
	caption := clay.GetElementData(clay.ID("episode-caption", 0)).boundingBox
	testing.expect(t, caption.y >= thumbnail.y + thumbnail.height)
	testing.expect(t, caption.height > 0 && caption.y + caption.height <= 1080)
	x, y: f32
	assert(
		sdl.RenderCoordinatesToWindow(
			renderer,
			caption.x + caption.width / 2,
			caption.y + caption.height / 2,
			&x,
			&y,
		),
	)
	play_request = ""
	library_pointer(renderer, x, y, false, false)
	testing.expect_value(t, play_request, "")
	library_pointer(renderer, x, y, true, true)
	testing.expect_value(t, play_request, "/tv/Show/Season 2/Ep.mkv")
	back()
	testing.expect_value(t, series_index, -1)
	testing.expect_value(t, selected, 0)
	testing.expect(t, running)
	handle_key(sdl.K_AC_BACK)
	testing.expect(t, running, "back at the root screen must not close the app")
}

@(test)
entering_a_series_keeps_its_backdrop_without_a_fullscreen_spinner :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; series_index = -1
		season = -1
		tab = .Movie; detail = false; focus = .Grid; running = true
		async_images = false
		catalog_loading, episodes_loading = false, false
		request_episodes = nil; notice = ""
	}
	backdrop := "/tv/Show/fanart.jpg"
	append(
		&catalog.items,
		{kind = .Series, title = "Show", directory = "/tv/Show", fanart_path = backdrop},
	)
	tab, async_images = .Series, true
	request_episodes = proc(_: string) -> bool {return true}
	refresh_items()

	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()

	art := sdl.CreateSurface(32, 18, .RGBA32)
	assert(art != nil)
	assert(sdl.ClearSurface(art, 0.2, 0.8, 0.3, 1))
	w, h := backdrop_pixels()
	publish_image(renderer, {path = backdrop, width = w, height = h, backdrop = true}, art)
	sdl.DestroySurface(art)

	handle_key(sdl.K_RETURN)
	assert(draw(renderer))
	testing.expect(t, !spinner_visible, "entering a series must not flash a fullscreen spinner")
	// A second draw verifies trim_images kept the backdrop texture cached.
	assert(draw(renderer))
	green: u8
	assert(sdl.ReadSurfacePixel(surface, 1500, 300, nil, &green, nil, nil))
	testing.expect(
		t,
		green > 120,
		"series backdrop must stay visible and cached while episodes load",
	)
}

@(test)
series_opens_on_last_played_episode_sync_and_async :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; series_index = -1
		season = -1
		tab = .Movie; detail = false; focus = .Grid; running = true
		played_lookup = nil; request_episodes = nil; episodes_loading = false
	}
	append(&catalog.items, {kind = .Series, title = "Show", directory = "/tv/Show"})
	played_lookup = proc(item: library.Item) -> i64 {
		switch item.media_path {
		case "/tv/Show/S1E1.mkv":
			return 100
		case "/tv/Show/S2E2.mkv":
			return 300
		case "/tv/Show/S2E1.mkv":
			return 200
		}
		return 0
	}
	tab = .Series
	request_episodes = proc(_: string) -> bool {return true}
	refresh_items()

	// Async load: enter series before episodes exist, then populate and refresh.
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, series_index, 0)
	testing.expect_value(t, season, -1)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Ep 1",
			directory = "/tv/Show/Season 1",
			media_path = "/tv/Show/S1E1.mkv",
			season = 1,
			episode = 1,
		},
	)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Ep 1",
			directory = "/tv/Show/Season 2",
			media_path = "/tv/Show/S2E1.mkv",
			season = 2,
			episode = 1,
		},
	)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Ep 2",
			directory = "/tv/Show/Season 2",
			media_path = "/tv/Show/S2E2.mkv",
			season = 2,
			episode = 2,
		},
	)
	episodes_loading = false
	refresh_items()
	testing.expect_value(t, season, 2)
	testing.expect_value(t, selected, 1)
	testing.expect_value(t, catalog.items[visible[selected]].media_path, "/tv/Show/S2E2.mkv")

	// Manually switching seasons must not snap back to the last played episode.
	choose_season(1)
	testing.expect_value(t, season, 1)
	testing.expect_value(t, selected, 0)

	// Backing out and re-entering with episodes already loaded jumps again.
	back()
	request_episodes = nil
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, season, 2)
	testing.expect_value(t, selected, 1)
}

@(test)
card_progress_badges_render_for_movies_and_episodes_only :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; series_index = -1
		season = -1
		tab = .Movie; detail = false; focus = .Grid; running = true
		resume_lookup = nil; played_lookup = nil
	}
	append(&catalog.items, {kind = .Movie, title = "A", media_path = "/m/in-progress.mkv"})
	append(&catalog.items, {kind = .Movie, title = "B", media_path = "/m/watched.mkv"})
	append(&catalog.items, {kind = .Movie, title = "C", media_path = "/m/unplayed.mkv"})
	append(&catalog.items, {kind = .Series, title = "Show", directory = "/tv/Show"})
	resume_lookup = proc(path: string) -> f64 {
		return path == "/m/in-progress.mkv" ? 420 : 0
	}
	played_lookup = proc(item: library.Item) -> i64 {
		if item.kind == .Series {return 500}
		if item.media_path == "/m/in-progress.mkv" ||
		   item.media_path == "/m/watched.mkv" {return 500}
		return 0
	}
	testing.expect_value(t, card_progress(catalog.items[0]), Progress_State.In_Progress)
	testing.expect_value(t, card_progress(catalog.items[1]), Progress_State.Watched)
	testing.expect_value(t, card_progress(catalog.items[2]), Progress_State.None)
	testing.expect_value(t, card_progress(catalog.items[3]), Progress_State.None)

	tab = .Movie
	refresh_items()
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	assert(draw(renderer))

	badge0 := clay.GetElementData(clay.ID("card-progress", 0))
	badge1 := clay.GetElementData(clay.ID("card-progress", 1))
	badge2 := clay.GetElementData(clay.ID("card-progress", 2))
	testing.expect(t, badge0.found, "in-progress movie must have a progress badge")
	testing.expect(t, badge1.found, "watched movie must have a progress badge")
	testing.expect(t, !badge2.found, "unplayed movie must not have a progress badge")

	// Verify the selected card's badge outer ring uses the focus color seamlessly.
	r, g, b: u8
	box := badge0.boundingBox
	assert(
		sdl.ReadSurfacePixel(surface, i32(box.x + box.width / 2), i32(box.y + 3), &r, &g, &b, nil),
	)
	testing.expect(
		t,
		r > 220 && g > 220 && b > 220,
		"selected card badge ring must match focus border",
	)

	// Series cards on the root rail must not show a progress badge.
	tab = .Series
	refresh_items()
	assert(draw(renderer))
	testing.expect(
		t,
		!clay.GetElementData(clay.ID("card-progress", 0)).found,
		"series card must not have a progress badge",
	)
}

@(test)
episodes_can_navigate_up_to_tabs_and_settings :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; series_index = -1
		season = -1
		tab = .Movie; detail = false; focus = .Grid; running = true
		play_enabled = false; play_request = ""; notice = ""
	}
	append(&catalog.items, {kind = .Movie, title = "Film", media_path = "/m/film.mkv"})
	append(&catalog.items, {kind = .Series, title = "Show", directory = "/tv/Show"})
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "Ep 1",
			directory = "/tv/Show/Season 1",
			season = 1,
			episode = 1,
		},
	)
	tab = .Series
	refresh_items()
	activate()
	testing.expect_value(t, series_index, 1)
	testing.expect_value(t, focus, Focus.Grid)

	handle_key(sdl.K_UP)
	testing.expect_value(t, focus, Focus.Season)
	handle_key(sdl.K_UP)
	testing.expect_value(t, focus, Focus.Tabs)
	handle_key(sdl.K_RIGHT)
	testing.expect_value(t, focus, Focus.Settings)
	handle_key(sdl.K_DOWN)
	testing.expect_value(t, focus, Focus.Season)
	handle_key(sdl.K_DOWN)
	testing.expect_value(t, focus, Focus.Grid)

	// Switching to Movies tab from inside a series exits the series view.
	handle_key(sdl.K_UP)
	handle_key(sdl.K_UP)
	handle_key(sdl.K_LEFT)
	testing.expect_value(t, series_index, -1)
	testing.expect_value(t, tab, library.Kind.Movie)
	testing.expect_value(t, focus, Focus.Tabs)
}

@(test)
multi_episode_items_format_range_and_count_all_episodes :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil
		selected = 0; series_index = -1
		season = -1
		tab = .Movie; detail = false; focus = .Grid; running = true
	}
	append(&catalog.items, {kind = .Series, title = "Mr. Robot", directory = "/tv/Mr. Robot"})
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "eps2.0_unm4sk-pt1.tc / eps2.0_unm4sk-pt2.tc",
			directory = "/tv/Mr. Robot/Season 2",
			season = 2,
			episode = 1,
			episode_end = 2,
		},
	)
	append(
		&catalog.items,
		{
			kind = .Episode,
			title = "eps2.1_k3rnel-pan1c.ksd",
			directory = "/tv/Mr. Robot/Season 2",
			season = 2,
			episode = 3,
		},
	)
	testing.expect_value(t, episode_label(catalog.items[1]), "S02 E01-E02")
	testing.expect_value(t, episode_label(catalog.items[2]), "S02 E03")
	tab = .Series
	refresh_items()
	activate()
	testing.expect_value(t, len(visible), 2)
	testing.expect_value(t, count_label(), "3 episodes")
}
