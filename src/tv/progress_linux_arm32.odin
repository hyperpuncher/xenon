package main

import ui "../browser"
import "../progress"
import "core:fmt"
import "core:strings"
import "core:sync"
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
}

saved_position :: proc(path: string) -> f64 {
	url := nfs_media_url(path)
	defer delete(url)
	return progress.get(&watch_store, url)
}

save_playback_progress :: proc() {
	if watch_path == "" {return}
	finished := sent_eos && sync.atomic_load(&status.ended) != 0
	progress.record(&watch_store, watch_source, watch_position, finished)
	if !progress.save(
		&watch_store,
		watch_path,
	) {fmt.eprintln("cannot save playback positions:", watch_path)}
}

close_progress :: proc() {
	progress.destroy(&watch_store)
	delete(watch_path); watch_path = ""
}
