package main

import ui "../browser"
import "../nfs"
import "core:fmt"
import "core:sync"
import "core:thread"
import sdl "vendor:sdl3"

ARTWORK_WORKERS :: 4
Artwork_Slot :: struct {
	worker:  ^thread.Thread,
	request: ui.Image_Request,
	surface: ^sdl.Surface,
	ready:   bool,
}
Artwork_Load :: struct {
	mutex:                       sync.Mutex,
	changed:                     sync.Cond,
	started, cancelled:          bool,
	error:                       string,
	wanted, pending:             [ui.MAX_IMAGE_REQUESTS]ui.Image_Request,
	wanted_count, pending_count: int,
	slots:                       [ARTWORK_WORKERS]Artwork_Slot,
}
artwork: Artwork_Load

start_artwork :: proc() -> bool {
	artwork.started = true
	fmt.printf("artwork start_ms=%d workers=%d\n", sdl.GetTicks(), ARTWORK_WORKERS)
	for &slot, index in artwork.slots {
		slot.worker = thread.create(load_artwork)
		if slot.worker == nil {close_artwork(); return false}
		slot.worker.user_index = index
		thread.start(slot.worker)
	}
	return true
}

// Call with the mutex held. Catalog paths remain valid until all workers stop.
artwork_wanted :: proc(request: ui.Image_Request) -> bool {
	for want in artwork.wanted[:artwork.wanted_count] {if want == request {return true}}
	return false
}

load_artwork :: proc(worker: ^thread.Thread) {
	// libnfs contexts are not shared between threads.
	client, err := nfs.connect(library_config.export_url)
	if client == nil {
		sync.mutex_lock(&artwork.mutex)
		if artwork.error == "" {artwork.error = err} else {delete(err)}
		sync.mutex_unlock(&artwork.mutex)
		wake_ui()
		return
	}
	defer nfs.nfs_destroy_context(client)
	slot := &artwork.slots[worker.user_index]
	sync.mutex_lock(&artwork.mutex)
	for !sync.atomic_load(&artwork.cancelled) {
		for !sync.atomic_load(&artwork.cancelled) && (slot.ready || artwork.pending_count == 0) {
			sync.cond_wait(&artwork.changed, &artwork.mutex)
		}
		if sync.atomic_load(&artwork.cancelled) {break}
		request := artwork.pending[0]
		copy(artwork.pending[:artwork.pending_count - 1], artwork.pending[1:artwork.pending_count])
		artwork.pending_count -= 1
		slot.request = request
		sync.mutex_unlock(&artwork.mutex)

		start := sdl.GetTicks()
		data, ok := nfs.read_all(client, request.path, limit = 8 * 1024 * 1024)
		read_ms := sdl.GetTicks() - start
		sync.mutex_lock(&artwork.mutex)
		if !artwork_wanted(request) || sync.atomic_load(&artwork.cancelled) {
			delete(data)
			slot.request = {}
			continue
		}
		sync.mutex_unlock(&artwork.mutex)
		start = sdl.GetTicks()
		surface: ^sdl.Surface
		if ok {surface = ui.decode_image(data, request)}
		delete(data)
		fmt.printf(
			"artwork worker=%d read_ms=%d process_ms=%d success=%v path=%s\n",
			worker.user_index,
			read_ms,
			sdl.GetTicks() - start,
			surface != nil,
			request.path,
		)

		sync.mutex_lock(&artwork.mutex)
		slot.surface, slot.ready = surface, true
		sync.mutex_unlock(&artwork.mutex)
		wake_ui()
		sync.mutex_lock(&artwork.mutex)
	}
	sync.mutex_unlock(&artwork.mutex)
}

submit_artwork :: proc(active: bool = true) {
	if !artwork.started {return}
	sync.mutex_lock(&artwork.mutex)
	defer sync.mutex_unlock(&artwork.mutex)
	artwork.wanted_count = active ? ui.image_request_count : 0
	copy(artwork.wanted[:artwork.wanted_count], ui.image_requests[:artwork.wanted_count])
	// Rebuild from the current view. Never queue work behind an obsolete view.
	artwork.pending_count = 0
	for request in artwork.wanted[:artwork.wanted_count] {
		busy := false
		for slot in artwork.slots {if slot.request == request {busy = true; break}}
		if busy {continue}
		artwork.pending[artwork.pending_count] = request
		artwork.pending_count += 1
	}
	if len(ui.visible) > 0 {
		selected_path := ui.item_poster(ui.visible[ui.selected])
		for request, index in artwork.pending[:artwork.pending_count] {
			if request.path != selected_path {continue}
			copy(artwork.pending[1:index + 1], artwork.pending[:index])
			artwork.pending[0] = request
			break
		}
	}
	sync.cond_broadcast(&artwork.changed)
}

poll_artwork :: proc(renderer: ^sdl.Renderer) {
	if !artwork.started {return}
	sync.mutex_lock(&artwork.mutex)
	err := artwork.error
	sync.mutex_unlock(&artwork.mutex)
	if err != "" && ui.notice != err {ui.notice = err; library_dirty = true}
	for &slot in artwork.slots {
		sync.mutex_lock(&artwork.mutex)
		ready, request, surface := slot.ready, slot.request, slot.surface
		wanted := artwork_wanted(request)
		sync.mutex_unlock(&artwork.mutex)
		if !ready {continue}
		if wanted && ui.image_wanted(request) {ui.publish_image(renderer, request, surface)}
		if surface != nil {sdl.DestroySurface(surface)}
		// Keep the request through upload to prevent duplicate work.
		sync.mutex_lock(&artwork.mutex)
		slot.surface, slot.request, slot.ready = nil, {}, false
		sync.mutex_unlock(&artwork.mutex)
		library_dirty = true
	}
	// submit_artwork wakes workers after the next draw updates wanted requests.
}

close_artwork :: proc() {
	sync.atomic_store(&artwork.cancelled, true)
	sync.mutex_lock(&artwork.mutex)
	sync.cond_broadcast(&artwork.changed)
	sync.mutex_unlock(&artwork.mutex)
	for &slot in artwork.slots {
		if slot.worker != nil {thread.destroy(slot.worker); slot.worker = nil}
		if slot.surface != nil {sdl.DestroySurface(slot.surface); slot.surface = nil}
	}
	delete(artwork.error)
	artwork.error = ""
	artwork.started = false
}
