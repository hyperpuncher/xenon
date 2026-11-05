#+test
#+feature dynamic-literals
package library

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:testing"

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
			// Check source-version propagation without depending on filesystem timestamps.
			for &entry in entries {entry.modified_ns = 123456789}
			return
		},
		prefetch = proc(data: rawptr, files: []NFO_File) {
			state := cast(^Batch_Test)data
			state.prefetched, state.count = true, len(files)
			for file in files {testing.expect_value(state.t, file.modified_ns, i64(123456789))}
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
