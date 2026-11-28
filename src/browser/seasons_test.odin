#+test
package browser

import clay "../../vendor/clay"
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
