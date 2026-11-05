package main

import ui "../browser"
import "../library"
import "../progress"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:time"
import sdl "vendor:sdl3"

watch_store: progress.Store
watch_path: string
watch_source: string // Owned separately from source, which can change before the player stops.
watch_position: f64 = -1 // Last displayed frame, not a pending seek target.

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
	url := nfs_media_url(path)
	defer delete(url)
	return progress.get(&watch_store, url)
}

saved_last_played :: proc(item: library.Item) -> i64 {
	path := item.media_path
	series := item.kind == .Series
	if series {path = strings.concatenate({strings.trim_right(item.directory, "/"), "/"})}
	defer if series {delete(path)}
	url := nfs_media_url(path)
	defer delete(url)
	prefix := url
	if series {
		// The URL query follows the file path, so it cannot be part of a directory prefix.
		if query := strings.index_byte(prefix, '?'); query >= 0 {prefix = prefix[:query]}
	}
	return progress.last_played(&watch_store, prefix, descendants = series)
}

save_playback_progress :: proc() {
	if watch_path == "" {return}
	finished := sent_eos && sync.atomic_load(&status.ended) != 0
	played_at: i64
	if watch_position >= 0 && watch_position != progress.get(&watch_store, watch_source) {
		played_at = time.to_unix_nanoseconds(time.now())
	}
	progress.record(&watch_store, watch_source, watch_position, finished, played_at)
	if played_at > 0 &&
	   ui.preferences.sort == .Last_Played &&
	   ui.series_index < 0 &&
	   len(ui.visible) > 0 {
		ui.refresh_items(ui.visible[ui.selected])
		library_dirty = true
	}
	if !progress.save(
		&watch_store,
		watch_path,
	) {fmt.eprintln("cannot save playback positions:", watch_path)}
}

close_progress :: proc() {
	progress.destroy(&watch_store)
	delete(watch_path); watch_path = ""
}
