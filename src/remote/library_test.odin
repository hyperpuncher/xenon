#+test
package remote

import ui "../browser"
import "../library"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(private = "file")
owned_item :: proc(
	kind: library.Kind,
	title, nfo_path, directory: string,
	media_path: string = "",
	season: int = 0,
	episode: int = 0,
) -> library.Item {
	return library.Item {
		kind = kind,
		title = strings.clone(title),
		nfo_path = strings.clone(nfo_path),
		directory = strings.clone(directory),
		media_path = media_path != "" ? strings.clone(media_path) : "",
		season = season,
		episode = episode,
	}
}

@(private = "file")
reset_library_test_state :: proc() {
	close_library()
	delete(ui.visible); ui.visible = nil
	delete(ui.seasons); ui.seasons = nil
	ui.selected, ui.series_index, ui.season = 0, -1, -1
	ui.tab, ui.detail, ui.focus = .Movie, false, .Grid
	ui.catalog_loading, ui.episodes_loading = false, false
	ui.play_request, ui.notice = "", ""
	ui.image_request_count = 0
}

@(test)
refresh_cooldown_dedup_and_open_series_capture :: proc(t: ^testing.T) {
	defer reset_library_test_state()

	append(
		&library_load.active_catalog.items,
		owned_item(.Series, "Show", "/tv/Show/tvshow.nfo", "/tv/Show"),
	)
	library_load.has_catalog = true
	ui.replace_catalog(library_load.active_catalog)
	ui.tab = .Series
	ui.refresh_items()
	ui.series_index = 0

	library_load.last_refresh_ms = 10_000
	testing.expect(t, !queue_refresh(12_000), "cooldown must skip rapid refreshes")
	testing.expect(t, !library_load.refresh_requested)

	testing.expect(t, queue_refresh(15_000), "refresh succeeds once cooldown elapses")
	testing.expect(t, library_load.refresh_requested)
	testing.expect_value(t, library_load.refresh_series, "/tv/Show")

	testing.expect(t, !queue_refresh(20_000), "duplicate refresh must be skipped")

	library_load.refresh_requested = false
	library_load.refresh_in_flight = true
	testing.expect(t, !queue_refresh(20_000), "in-flight refresh must block duplicate refresh")
	library_load.refresh_in_flight = false

	testing.expect(t, queue_refresh(20_000), "refresh queues again once idle")
	testing.expect(t, library_load.refresh_requested)
}

@(test)
poll_library_swaps_catalogs_preserves_notices_and_handles_open_series :: proc(t: ^testing.T) {
	defer reset_library_test_state()

	surface := sdl.CreateSurface(64, 64, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)

	// Initial successful refresh.
	first: library.Catalog
	append(
		&first.items,
		owned_item(
			.Movie,
			"Alpha",
			"/movies/Alpha/Alpha.nfo",
			"/movies/Alpha",
			"/movies/Alpha/Alpha.mkv",
		),
		owned_item(.Series, "Show", "/tv/Show/tvshow.nfo", "/tv/Show"),
	)
	library_load.pending_catalog = first
	library_load.refresh_ok = true
	library_load.ready = true

	testing.expect(t, poll_library(renderer))
	testing.expect_value(t, len(ui.catalog.items), 2)
	testing.expect_value(t, ui.notice, "")
	testing.expect_value(t, library_load.active_generation, u64(1))
	append_loaded_series("/tv/Show")

	// Failed refresh keeps the active catalog and displays the refresh error.
	broken: library.Catalog
	append(&broken.issues, strings.clone("timeout"))
	library_load.pending_catalog = broken
	library_load.pending_error = strings.clone("library refresh failed")
	library_load.refresh_ok = false
	library_load.ready = true

	testing.expect(t, poll_library(renderer))
	testing.expect_value(t, len(ui.catalog.items), 2)
	testing.expect_value(t, ui.notice, "library refresh failed")
	testing.expect_value(t, len(loaded_series), 1)

	// Subsequent successful refresh clears the old library error but preserves unrelated playback errors.
	ui.notice = "unsupported audio"
	second: library.Catalog
	append(
		&second.items,
		owned_item(
			.Movie,
			"Alpha",
			"/movies/Alpha/Alpha.nfo",
			"/movies/Alpha",
			"/movies/Alpha/Alpha.mkv",
		),
		owned_item(
			.Movie,
			"Beta",
			"/movies/Beta/Beta.nfo",
			"/movies/Beta",
			"/movies/Beta/Beta.mkv",
		),
		owned_item(.Series, "Show", "/tv/Show/tvshow.nfo", "/tv/Show"),
	)
	library_load.pending_catalog = second
	library_load.refresh_ok = true
	library_load.ready = true

	testing.expect(t, poll_library(renderer))
	testing.expect_value(t, len(ui.catalog.items), 3)
	testing.expect_value(t, ui.notice, "unsupported audio")
	testing.expect_value(t, len(loaded_series), 0)
	testing.expect_value(t, library_load.active_generation, u64(2))

	// Stale episodes from an earlier generation must be discarded without merging.
	stale: library.Catalog
	append(
		&stale.items,
		owned_item(
			.Episode,
			"Old Ep",
			"/tv/Show/Season 1/S01E01.nfo",
			"/tv/Show/Season 1",
			"/tv/Show/Season 1/S01E01.mkv",
			1,
			1,
		),
	)
	library_load.episodes = stale
	library_load.episode_directory = strings.clone("/tv/Show")
	library_load.episodes_gen = 1
	library_load.episodes_ready = true

	testing.expect(t, !poll_library(renderer))
	testing.expect_value(t, len(ui.catalog.items), 3)
	testing.expect_value(t, len(loaded_series), 0)

	// Open series view: refresh without matching series defers until back.
	ui.tab = .Series
	ui.refresh_items()
	ui.series_index = 2

	deferred: library.Catalog
	append(&deferred.items, owned_item(.Series, "Show", "/tv/Show/tvshow.nfo", "/tv/Show"))
	library_load.pending_catalog = deferred
	library_load.pending_series_dir = strings.clone("/tv/Other")
	library_load.refresh_ok = true
	library_load.ready = true

	testing.expect(t, !poll_library(renderer), "mismatched open series must defer catalog swap")
	testing.expect(t, library_load.ready)

	// Matching open series attaches immediately and preserves series view, season, and selected episode.
	library.destroy(&library_load.pending_catalog)
	delete(library_load.pending_series_dir)
	with_episodes: library.Catalog
	append(
		&with_episodes.items,
		owned_item(
			.Movie,
			"New Film",
			"/movies/New/New.nfo",
			"/movies/New",
			"/movies/New/New.mkv",
		),
		owned_item(.Series, "Show", "/tv/Show/tvshow.nfo", "/tv/Show"),
		owned_item(
			.Episode,
			"Ep 1",
			"/tv/Show/Season 1/S01E01.nfo",
			"/tv/Show/Season 1",
			"/tv/Show/Season 1/S01E01.mkv",
			1,
			1,
		),
		owned_item(
			.Episode,
			"Ep 2",
			"/tv/Show/Season 1/S01E02.nfo",
			"/tv/Show/Season 1",
			"/tv/Show/Season 1/S01E02.mkv",
			1,
			2,
		),
	)
	library_load.pending_catalog = with_episodes
	library_load.pending_series_dir = strings.clone("/tv/Show")
	library_load.refresh_ok = true
	library_load.ready = true

	testing.expect(t, poll_library(renderer))
	testing.expect_value(t, ui.series_index, 1)
	testing.expect_value(t, ui.season, 1)
	testing.expect_value(t, len(ui.visible), 2)
	testing.expect_value(t, len(loaded_series), 1)
	testing.expect_value(t, loaded_series[0], "/tv/Show")
	ui.selected = 1

	with_three: library.Catalog
	append(
		&with_three.items,
		owned_item(.Series, "Show", "/tv/Show/tvshow.nfo", "/tv/Show"),
		owned_item(
			.Episode,
			"Ep 1",
			"/tv/Show/Season 1/S01E01.nfo",
			"/tv/Show/Season 1",
			"/tv/Show/Season 1/S01E01.mkv",
			1,
			1,
		),
		owned_item(
			.Episode,
			"Ep 2",
			"/tv/Show/Season 1/S01E02.nfo",
			"/tv/Show/Season 1",
			"/tv/Show/Season 1/S01E02.mkv",
			1,
			2,
		),
		owned_item(
			.Episode,
			"Ep 3",
			"/tv/Show/Season 1/S01E03.nfo",
			"/tv/Show/Season 1",
			"/tv/Show/Season 1/S01E03.mkv",
			1,
			3,
		),
	)
	library_load.pending_catalog = with_three
	library_load.pending_series_dir = strings.clone("/tv/Show")
	library_load.refresh_ok = true
	library_load.ready = true

	testing.expect(t, poll_library(renderer))
	testing.expect_value(t, ui.series_index, 0)
	testing.expect_value(t, ui.season, 1)
	testing.expect_value(
		t,
		ui.catalog.items[ui.visible[ui.selected]].nfo_path,
		"/tv/Show/Season 1/S01E02.nfo",
	)

	// Deleted open series attaches immediately and exits back to the root rail cleanly.
	ui.episodes_loading = true
	without_show: library.Catalog
	append(
		&without_show.items,
		owned_item(
			.Movie,
			"New Film",
			"/movies/New/New.nfo",
			"/movies/New",
			"/movies/New/New.mkv",
		),
	)
	library_load.pending_catalog = without_show
	library_load.pending_series_dir = strings.clone("/tv/Show")
	library_load.refresh_ok = true
	library_load.ready = true

	testing.expect(t, poll_library(renderer))
	testing.expect_value(t, ui.series_index, -1)
	testing.expect_value(t, ui.season, -1)
	testing.expect(t, !ui.episodes_loading)
	testing.expect_value(t, len(loaded_series), 0)
}

@(test)
artwork_requests_own_paths_across_catalog_destruction :: proc(t: ^testing.T) {
	defer {
		close_artwork()
		ui.image_request_count = 0
	}

	path := strings.clone("/movies/Alpha/poster.jpg")
	ui.image_requests[0] = ui.Image_Request {
		path    = path,
		width   = 220,
		height  = 330,
		version = {42, 99},
	}
	ui.image_request_count = 1
	artwork.started = true
	submit_artwork(true)

	// Unchanged resubmission must keep the existing cloned allocation without churning.
	owned_ptr := raw_data(artwork.wanted[0].path)
	submit_artwork(true)
	testing.expect(t, raw_data(artwork.wanted[0].path) == owned_ptr)

	// Destroy the source string as a catalog swap would; queued artwork requests must stay valid.
	delete(path)
	ui.image_request_count = 0

	testing.expect_value(t, artwork.wanted_count, 1)
	testing.expect_value(t, artwork.pending_count, 1)
	testing.expect_value(t, artwork.wanted[0].path, "/movies/Alpha/poster.jpg")
	testing.expect_value(t, artwork.pending[0].path, "/movies/Alpha/poster.jpg")

	submit_artwork(false)
	testing.expect_value(t, artwork.wanted_count, 0)
	testing.expect_value(t, artwork.pending_count, 0)
}
