#+test
package library

import "core:fmt"
import "core:os"
import "core:testing"

Batch_Test :: struct {
	t:          ^testing.T,
	prefetched: bool,
	count:      int,
}

@(test)
initial_scan_skips_episodes_and_prefetches_before_reading :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-lazy-*", context.allocator)
	if !testing.expect(t, err == nil) {return}
	defer delete(root)
	defer os.remove_all(root)
	for dir in ([]string{"movies/Film", "tv/Show/Season 1"}) {
		path := fmt.aprintf("%s/%s", root, dir)
		_ = os.make_directory_all(path); delete(path)
	}
	names := [5]string {
		"movies/Film/Film.nfo",
		"movies/Film/Film.mkv",
		"tv/Show/tvshow.nfo",
		"tv/Show/Season 1/Ep.nfo",
		"tv/Show/Season 1/Ep.mkv",
	}
	values := [5]string {
		`<movie><title>Film</title></movie>`,
		"",
		`<tvshow><title>Show</title></tvshow>`,
		`<episodedetails><title>Episode</title><season>1</season><episode>2</episode></episodedetails>`,
		"",
	}
	for name, i in names {path := fmt.aprintf("%s/%s", root, name); assert(os.write_entire_file(path, values[i]) == nil); delete(path)}
	state := Batch_Test {
		t = t,
	}
	source := Source {
		data = &state,
		list = list_local,
		prefetch = proc(data: rawptr, files: []NFO_File) {
			state := cast(^Batch_Test)data
			state.prefetched, state.count = true, len(files)
		},
		read = proc(data: rawptr, path: string, size: u64) -> ([]u8, bool) {
			state := cast(^Batch_Test)data
			testing.expect(state.t, state.prefetched)
			return read_local(nil, path, size)
		},
	}
	catalog := scan(root, source, include_episodes = false)
	defer destroy(&catalog)
	testing.expect_value(t, state.count, 2)
	testing.expect_value(t, len(catalog.items), 2)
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
}
