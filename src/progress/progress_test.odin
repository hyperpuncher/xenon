#+test
package progress

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
positions_round_trip_and_finished_items_are_removed :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-progress-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/resume.json", root)
	defer delete(path)
	store, ok := load(path)
	defer destroy(&store)
	testing.expect(t, ok && len(store.entries) == 0)
	source := strings.clone("nfs://server/media/café.mkv")
	record(&store, source, 123.5)
	delete(source)
	record(&store, "nfs://server/media/episode.mkv", 42)
	assert(save(&store, path))
	testing.expect(t, !store.dirty)
	record(&store, "nfs://server/media/café.mkv", 123.5)
	testing.expect(t, !store.dirty, "an unchanged position must not cause another write")
	loaded, loaded_ok := load(path)
	defer destroy(&loaded)
	testing.expect(t, loaded_ok)
	testing.expect_value(t, get(&loaded, "nfs://server/media/café.mkv"), 123.5)
	testing.expect_value(t, get(&loaded, "nfs://server/media/episode.mkv"), 42)
	testing.expect_value(t, get(&loaded, "nfs://other/media/café.mkv"), 0)
	record(&loaded, "nfs://server/media/café.mkv", -1, true)
	record(&loaded, "nfs://server/media/episode.mkv", 0)
	assert(save(&loaded, path))
	cleared, cleared_ok := load(path)
	defer destroy(&cleared)
	testing.expect(t, cleared_ok && len(cleared.entries) == 0)
}

@(test)
completed_playback_keeps_history_across_restart_without_a_resume_prompt :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-history-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/resume.json", root)
	defer delete(path)
	store: Store
	defer destroy(&store)
	movie := "nfs://server/media/movie.mkv?version=4.2"
	episode := "nfs://server/media/tv/show/Season%201/episode.mkv?version=4.2"
	record(&store, movie, 45, played_at = 100)
	record(&store, episode, 60, played_at = 200)
	record(&store, "nfs://server/media/tv/show2/episode.mkv?version=4.2", 90, played_at = 900)
	record(&store, "nfs://other/media/tv/show/episode.mkv", 90, played_at = 800)
	record(&store, episode, 80, finished = true, played_at = 300)
	record(&store, movie, 0, finished = true)
	assert(save(&store, path))
	loaded, ok := load(path)
	defer destroy(&loaded)
	assert(ok)
	testing.expect_value(t, get(&loaded, episode), 0)
	testing.expect_value(t, get(&loaded, movie), 0)
	testing.expect_value(t, last_played(&loaded, movie), 100)
	testing.expect_value(
		t,
		last_played(&loaded, "nfs://server/media/tv/show/", descendants = true),
		300,
	)
	testing.expect_value(t, last_played(&loaded, "never played"), 0)
	// A paused save must not change the history or cause another write.
	record(&loaded, episode, 0)
	testing.expect(t, !loaded.dirty)
	// Old files have no history timestamp. Loading must not invent one.
	assert(os.write_entire_file(path, `[{"source":"legacy","position":42}]`) == nil)
	legacy, legacy_ok := load(path)
	defer destroy(&legacy)
	testing.expect(t, legacy_ok && get(&legacy, "legacy") == 42)
	testing.expect_value(t, last_played(&legacy, "legacy"), 0)
}

@(test)
invalid_positions_do_not_replace_saved_progress :: proc(t: ^testing.T) {
	store: Store
	defer destroy(&store)
	record(&store, "movie", 90)
	store.dirty = false
	for position in ([]f64{-1, math.nan_f64(), math.inf_f64(1)}) {record(&store, "movie", position)}
	record(&store, "", 50)
	testing.expect_value(t, get(&store, "movie"), 90)
	testing.expect(t, !store.dirty && len(store.entries) == 1)
	record(&store, "movie", 45)
	testing.expect_value(t, get(&store, "movie"), 45)
	testing.expect_value(t, len(store.entries), 1)
}

@(test)
failed_saves_preserve_the_previous_file_and_can_be_retried :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-progress-failure-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/resume.json", root)
	defer delete(path)
	store: Store
	defer destroy(&store)
	record(&store, "movie", 40)
	assert(save(&store, path))
	record(&store, "movie", 80)
	staging := fmt.aprintf("%s.new", path)
	defer delete(staging)
	assert(os.make_directory(staging) == nil)
	assert(os.write_entire_file(fmt.tprintf("%s/block", staging), "occupied") == nil)
	testing.expect(t, !save(&store, path) && store.dirty)
	previous, ok := load(path)
	defer destroy(&previous)
	testing.expect(t, ok)
	testing.expect_value(t, get(&previous, "movie"), 40)
	assert(os.remove_all(staging) == nil)
	assert(save(&store, path))
	updated, updated_ok := load(path)
	defer destroy(&updated)
	testing.expect(t, updated_ok)
	testing.expect_value(t, get(&updated, "movie"), 80)

	// A type error after a valid row must not leave partial state or leaked strings.
	assert(
		os.write_entire_file(
			path,
			`[{"source":"movie","position":40},{"source":"episode","position":false}]`,
		) ==
		nil,
	)
	invalid, invalid_ok := load(path)
	defer destroy(&invalid)
	testing.expect(t, !invalid_ok && len(invalid.entries) == 0)
	assert(os.write_entire_file(path, `[{"source":`) == nil)
	broken, broken_ok := load(path)
	defer destroy(&broken)
	testing.expect(t, !broken_ok && len(broken.entries) == 0)
}

@(test)
finished_threshold_handles_eof_near_end_and_unknown_duration :: proc(t: ^testing.T) {
	testing.expect(t, is_finished(10, 1000, eof = true))
	testing.expect(t, is_finished(950, 1000))
	testing.expect(t, !is_finished(949.9, 1000))
	testing.expect(t, !is_finished(500, 0))
	testing.expect(t, is_finished(-1, 0, eof = true))
}

@(test)
short_playback_under_min_resume_does_not_mark_in_progress_and_resets_rewound_items :: proc(
	t: ^testing.T,
) {
	store: Store
	defer destroy(&store)

	// Unwatched item exited at 4s stays unwatched and does not dirty the store.
	record(&store, "fresh", 4, played_at = 100)
	testing.expect(t, !store.dirty && len(store.entries) == 0)
	testing.expect_value(t, get(&store, "fresh"), 0)
	testing.expect_value(t, last_played(&store, "fresh"), 0)

	// Watched item accidentally opened and exited at 4s stays watched with original history.
	record(&store, "watched", 0, finished = true, played_at = 200)
	store.dirty = false
	record(&store, "watched", 4, played_at = 300)
	testing.expect(t, !store.dirty)
	testing.expect_value(t, get(&store, "watched"), 0)
	testing.expect_value(t, last_played(&store, "watched"), 200)

	// In-progress item rewound to 4s resets to unwatched instead of falsely marking watched.
	record(&store, "in_progress", 600, played_at = 400)
	store.dirty = false
	record(&store, "in_progress", 4, played_at = 500)
	testing.expect(t, store.dirty)
	testing.expect_value(t, get(&store, "in_progress"), 0)
	testing.expect_value(t, last_played(&store, "in_progress"), 0)

	// Short clip that reaches EOF still marks watched.
	record(&store, "short_clip", 12, finished = true, played_at = 600)
	testing.expect_value(t, get(&store, "short_clip"), 0)
	testing.expect_value(t, last_played(&store, "short_clip"), 600)
}
