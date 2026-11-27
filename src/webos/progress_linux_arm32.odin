package main

import "../remote"
import "core:sync"

watch_source: string // Owned separately from source, which can change before the player stops.
watch_position: f64 = -1 // Last displayed frame, not a pending seek target.

save_playback_progress :: proc() {
	finished := sent_eos && sync.atomic_load(&status.ended) != 0
	if remote.save_progress(watch_source, watch_position, finished) {library_dirty = true}
}
