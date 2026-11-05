#+test
#+feature dynamic-literals
package library

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "core:time"

Batch_Test :: struct {
	t:          ^testing.T,
	prefetched: bool,
	count:      int,
}

@(test)
scan_hides_empty_shows_without_reading_episode_metadata_at_startup :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-lazy-*", context.allocator)
	if !testing.expect(t, err == nil) {return}
	defer delete(root)
	defer os.remove_all(root)
	files := map[string]string {
		"movies/Film/Film.nfo"             = `<movie><title>Film</title></movie>`,
		"movies/Film/Film.mkv"             = "",
		"tv/Show/tvshow.nfo"               = `<tvshow><title>Show</title></tvshow>`,
		"tv/Show/Season 1/Ep.nfo"          = `<episodedetails><title>Episode</title><season>1</season><episode>2</episode></episodedetails>`,
		"tv/Show/Season 1/Ep.mkv"          = "",
		"tv/Direct/tvshow.nfo"             = `<tvshow><title>Direct</title></tvshow>`,
		"tv/Direct/Ep.nfo"                 = `<episodedetails><title>Direct episode</title></episodedetails>`,
		"tv/Direct/Ep.mp4"                 = "",
		"tv/Nested/tvshow.nfo"             = `<tvshow><title>Nested</title></tvshow>`,
		"tv/Nested/Season 1/Disc 1/Ep.nfo" = `<episodedetails><title>Nested episode</title></episodedetails>`,
		"tv/Nested/Season 1/Disc 1/Ep.mkv" = "",
		"tv/Empty/tvshow.nfo"              = `<tvshow><title>Empty</title></tvshow>`,
		"tv/Empty/Season 1/poster.jpg"     = "",
		"tv/Missing/tvshow.nfo"            = `<tvshow><title>Missing media</title></tvshow>`,
		"tv/Missing/Season 1/Ep.nfo"       = `<episodedetails><title>Missing episode</title></episodedetails>`,
		"tv/Orphan/tvshow.nfo"             = `<tvshow><title>Missing metadata</title></tvshow>`,
		"tv/Orphan/Season 1/Ep.mkv"        = "",
	}
	defer delete(files)
	for name, value in files {
		path := fmt.aprintf("%s/%s", root, name)
		mkdir_error := os.make_directory_all(filepath.dir(path))
		assert(mkdir_error == nil || mkdir_error == .Exist)
		assert(os.write_entire_file(path, value) == nil)
		delete(path)
	}
	state := Batch_Test {
		t = t,
	}
	source := Source {
		data = &state,
		list = proc(data: rawptr, path: string) -> (entries: [dynamic]Entry, ok: bool) {
			entries, ok = list_local(data, path)
			// Folders, metadata and media get distinct times so the source of
			// the added date is visible.
			for &entry in entries {
				entry.modified_ns =
					entry.directory ? 456789012 : filepath.ext(entry.name) == ".nfo" ? 246913578 : 123456789
			}
			return
		},
		prefetch = proc(data: rawptr, files: []NFO_File) {
			state := cast(^Batch_Test)data
			state.prefetched, state.count = true, len(files)
			for file in files {testing.expect_value(state.t, file.modified_ns, i64(246913578))}
		},
		read = proc(data: rawptr, path: string, size: u64) -> ([]u8, bool) {
			state := cast(^Batch_Test)data
			testing.expect(state.t, state.prefetched)
			return read_local(nil, path, size)
		},
	}
	catalog := scan(root, source, include_episodes = false)
	defer destroy(&catalog)
	testing.expect_value(t, state.count, 4)
	testing.expect_value(t, len(catalog.items), 4)
	testing.expect_value(t, len(catalog.issues), 0)
	for item in catalog.items {
		// A film uses its media time, a show its folder time, never the NFO time.
		testing.expect_value(
			t,
			item.added_at,
			item.kind == .Movie ? i64(123456789) : i64(456789012),
		)
	}
	path := fmt.aprintf("%s/tv/Show", root)
	defer delete(path)
	state.prefetched = false
	episodes := scan_episodes(path, source)
	defer destroy(&episodes)
	testing.expect_value(t, state.count, 1)
	testing.expect_value(t, len(episodes.items), 1)
	testing.expect_value(t, len(episodes.issues), 0)
	testing.expect_value(t, episodes.items[0].episode, 2)

	full := scan(root)
	defer destroy(&full)
	testing.expect_value(t, len(full.items), 7)
	series_count: int
	for series in full.items {
		if series.kind != .Series {continue}
		series_count += 1
		found := false
		for episode in full.items {if belongs_to(episode, series) {found = true; break}}
		testing.expect(t, found, series.title)
	}
	testing.expect_value(t, series_count, 3)
}

@(test)
rewritten_metadata_cannot_move_a_title_to_the_newest_end :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-rewrite-*", context.allocator)
	if !testing.expect(t, err == nil) {return}
	defer delete(root)
	defer os.remove_all(root)
	series := fmt.aprintf("%s/tv/Show", root)
	defer delete(series)
	nfo := fmt.aprintf("%s/tvshow.nfo", series)
	defer delete(nfo)
	episode := fmt.aprintf("%s/Ep.nfo", series)
	defer delete(episode)
	assert(os.make_directory_all(series) == nil)
	assert(os.write_entire_file(nfo, `<tvshow><title>Show</title></tvshow>`) == nil)
	assert(
		os.write_entire_file(episode, `<episodedetails><title>Episode</title></episodedetails>`) ==
		nil,
	)
	assert(os.write_entire_file(fmt.tprintf("%s/Ep.mkv", series), "") == nil)
	first := scan(root, {}, include_episodes = false)
	defer destroy(&first)
	if !testing.expect_value(t, len(first.items), 1) {return}
	folder_time := first.items[0].added_at
	testing.expect(t, folder_time > 0, "the show uses its folder time")

	// A Sonarr metadata refresh rewrites the NFO and its modification time.
	assert(
		os.write_entire_file(nfo, `<tvshow><title>Show</title><plot>Changed</plot></tvshow>`) ==
		nil,
	)
	later := time.time_add(time.now(), 24 * time.Hour)
	assert(os.change_times(nfo, later, later) == nil)
	second := scan(root, {}, include_episodes = false)
	defer destroy(&second)
	testing.expect_value(t, len(second.items), 1)
	testing.expect_value(t, second.items[0].added_at, folder_time)
}
