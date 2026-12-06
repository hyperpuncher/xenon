package remote

import ui "../browser"
import "../library"
import "../nfs"
import "../progress"
import "core:fmt"
import "core:strings"
import "core:time"
import sdl "vendor:sdl3"

watch_store: progress.Store
watch_path: string

start_progress :: proc() {
	directory := sdl.GetPrefPath("hyperpuncher", "xenon")
	if directory == nil {fmt.eprintln("playback positions unavailable:", sdl.GetError()); return}
	defer sdl.free(rawptr(directory))
	watch_path = strings.concatenate({string(cstring(directory)), "resume.json"})
	ok: bool
	watch_store, ok = progress.load(watch_path)
	if !ok {fmt.eprintln("cannot load playback positions:", watch_path)}
	ui.resume_lookup = saved_position
	ui.played_lookup = saved_last_played
}

saved_position :: proc(path: string) -> f64 {
	if len(watch_store.entries) == 0 {return 0}
	url := nfs.file_url(library_config.export_url, path, context.temp_allocator)
	return progress.get(&watch_store, url)
}

saved_last_played :: proc(item: library.Item) -> i64 {
	if len(watch_store.entries) == 0 {return 0}
	path := item.media_path
	series := item.kind == .Series
	if series {
		path = strings.concatenate(
			{strings.trim_right(item.directory, "/"), "/"},
			context.temp_allocator,
		)
	}
	prefix := nfs.file_url(library_config.export_url, path, context.temp_allocator)
	if series {
		if query := strings.index_byte(prefix, '?'); query >= 0 {prefix = prefix[:query]}
	}
	return progress.last_played(&watch_store, prefix, descendants = series)
}

// Returns true if saving progress changed the order of the visible library.
save_progress :: proc(url: string, position: f64, finished: bool) -> bool {
	if watch_path == "" || url == "" {return false}
	played_at: i64
	if finished ||
	   (position >= progress.MIN_RESUME_SEC && position != progress.get(&watch_store, url)) {
		played_at = time.to_unix_nanoseconds(time.now())
	}
	progress.record(&watch_store, url, position, finished, played_at)
	reordered :=
		watch_store.dirty &&
		ui.preferences.sort == .Last_Played &&
		ui.series_index < 0 &&
		len(ui.visible) > 0
	if reordered {ui.refresh_items(ui.visible[ui.selected])}
	if !progress.save(&watch_store, watch_path) {
		fmt.eprintln("cannot save playback positions:", watch_path)
	}
	return reordered
}

close_progress :: proc() {
	progress.destroy(&watch_store)
	delete(watch_path)
	watch_path = ""
}
