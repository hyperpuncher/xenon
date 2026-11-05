package main

import ui "../browser"
import "../cache"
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
	// Cached pixels and originals do not wait for a network connection.
	client: ^nfs.NFS_Context
	attempted: bool
	defer if client != nil {nfs.nfs_destroy_context(client)}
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
		surface := ui.read_pixels(&library_cache, request)
		pixels_hit := surface != nil
		cached := pixels_hit
		data: []u8
		ok: bool
		version := request.version
		if !pixels_hit {
			if request.version.size >
			   0 {data, ok = cache.get(&library_cache, request.path, version)}
			cached = ok
			if !ok {
				if !attempted {
					attempted = true
					err: string
					client, err = nfs.connect(library_config.export_url)
					if client == nil {
						sync.mutex_lock(&artwork.mutex)
						if artwork.error == "" {artwork.error = err} else {delete(err)}
						sync.mutex_unlock(&artwork.mutex)
					}
				}
				if client != nil {
					// The catalog already supplied the source version in this request.
					size: Maybe(u64)
					if version.size > 0 {size = version.size}
					data, ok = nfs.read_all(
						client,
						request.path,
						cache.MAX_FILE,
						known_size = size,
					)
					if ok &&
					   version.size >
						   0 {_ = cache.put(&library_cache, request.path, version, data)}
				}
			}
		}
		read_ms := sdl.GetTicks() - start
		sync.mutex_lock(&artwork.mutex)
		// Finish poster work across scrolls. Only obsolete backdrops and stopped
		// browsing are cancelled, so completed posters remain useful on return.
		if sync.atomic_load(&artwork.cancelled) ||
		   artwork.wanted_count == 0 ||
		   (request.backdrop && !artwork_wanted(request)) {
			delete(data)
			if surface != nil {sdl.DestroySurface(surface)}
			slot.request = {}
			continue
		}
		sync.mutex_unlock(&artwork.mutex)
		start = sdl.GetTicks()
		if !pixels_hit && ok {surface = ui.decode_image(data, request)}
		delete(data)
		if !pixels_hit && surface != nil {_ = ui.write_pixels(&library_cache, request, surface)}
		fmt.printf(
			"artwork worker=%d read_ms=%d process_ms=%d success=%v cache_hit=%v pixels_hit=%v path=%s\n",
			worker.user_index,
			read_ms,
			sdl.GetTicks() - start,
			surface != nil,
			cached,
			pixels_hit,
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
		version, current := ui.catalog.artwork[request.path]
		if session == nil &&
		   ((wanted && ui.image_wanted(request)) ||
				   (!request.backdrop && current && version == request.version)) {
			ui.publish_image(renderer, request, surface)
		}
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
