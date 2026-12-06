package remote

import ui "../browser"
import "../cache"
import "../nfs"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:thread"
import sdl "vendor:sdl3"

ARTWORK_WORKERS :: 4
MAX_UPLOADS_PER_FRAME :: 2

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
	reconnect_gen:               u64,
	error:                       string,
	wanted, pending:             [ui.MAX_IMAGE_REQUESTS]ui.Image_Request,
	wanted_count, pending_count: int,
	slots:                       [ARTWORK_WORKERS]Artwork_Slot,
}

artwork: Artwork_Load

@(private)
clone_request :: proc(request: ui.Image_Request) -> ui.Image_Request {
	copy := request
	copy.path = request.path != "" ? strings.clone(request.path) : ""
	return copy
}

@(private)
destroy_request :: proc(request: ^ui.Image_Request) {
	delete(request.path)
	request^ = {}
}

@(private)
reset_artwork_connection :: proc() {
	sync.atomic_add(&artwork.reconnect_gen, 1)
	sync.mutex_lock(&artwork.mutex)
	if ui.notice == artwork.error {ui.notice = ""}
	delete(artwork.error)
	artwork.error = ""
	sync.mutex_unlock(&artwork.mutex)
}

start_artwork :: proc() -> bool {
	sync.atomic_store(&artwork.cancelled, false)
	sync.atomic_store(&artwork.reconnect_gen, 0)
	artwork.wanted_count = 0
	artwork.pending_count = 0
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

@(private)
artwork_wanted :: proc(request: ui.Image_Request) -> bool {
	for want in artwork.wanted[:artwork.wanted_count] {if want == request {return true}}
	return false
}

@(private)
load_artwork :: proc(worker: ^thread.Thread) {
	client: ^nfs.NFS_Context
	worker_gen := sync.atomic_load(&artwork.reconnect_gen)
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
		artwork.pending[artwork.pending_count] = {}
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
			if request.version.size > 0 {
				data, ok = cache.get(&library_cache, request.path, version)
			}
			cached = ok
			if !ok {
				target_gen := sync.atomic_load(&artwork.reconnect_gen)
				if !attempted || (client == nil && worker_gen != target_gen) {
					attempted = true
					worker_gen = target_gen
					err: string
					client, err = nfs.connect(library_config.export_url)
					if client == nil {
						sync.mutex_lock(&artwork.mutex)
						if artwork.error == "" {artwork.error = err} else {delete(err)}
						sync.mutex_unlock(&artwork.mutex)
					}
				}
				if client != nil {
					size: Maybe(u64)
					if version.size > 0 {size = version.size}
					for retry in 0 ..< 2 {
						if client == nil {break}
						data, ok = nfs.read_all(
							client,
							request.path,
							cache.MAX_FILE,
							known_size = size,
						)
						if ok ||
						   retry > 0 ||
						   worker_gen == target_gen ||
						   sync.atomic_load(&artwork.cancelled) {
							break
						}
						worker_gen = target_gen
						nfs.nfs_destroy_context(client)
						err: string
						client, err = nfs.connect(library_config.export_url)
						delete(err)
					}
					if ok && version.size > 0 {
						_ = cache.put(&library_cache, request.path, version, data)
					}
				}
			}
		}
		read_ms := sdl.GetTicks() - start
		sync.mutex_lock(&artwork.mutex)
		if sync.atomic_load(&artwork.cancelled) ||
		   artwork.wanted_count == 0 ||
		   (request.backdrop && !artwork_wanted(request)) {
			delete(data)
			if surface != nil {sdl.DestroySurface(surface)}
			destroy_request(&slot.request)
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
	next_count := active ? ui.image_request_count : 0
	same := next_count == artwork.wanted_count
	for i := 0; same && i < next_count; i += 1 {
		if artwork.wanted[i] != ui.image_requests[i] {same = false}
	}
	if same {return}
	for &req in artwork.wanted[:artwork.wanted_count] {destroy_request(&req)}
	for &req in artwork.pending[:artwork.pending_count] {destroy_request(&req)}
	artwork.wanted_count = next_count
	for i in 0 ..< artwork.wanted_count {
		artwork.wanted[i] = clone_request(ui.image_requests[i])
	}
	artwork.pending_count = 0
	for request in artwork.wanted[:artwork.wanted_count] {
		busy := false
		for slot in artwork.slots {if slot.request == request {busy = true; break}}
		if busy {continue}
		artwork.pending[artwork.pending_count] = clone_request(request)
		artwork.pending_count += 1
	}
	sync.cond_broadcast(&artwork.changed)
}

poll_artwork :: proc(renderer: ^sdl.Renderer, playing: bool = false) -> bool {
	if !artwork.started {return false}
	dirty := false
	uploads := 0
	more_ready := false
	sync.mutex_lock(&artwork.mutex)
	err := artwork.error
	sync.mutex_unlock(&artwork.mutex)
	if err != "" && ui.notice != err {ui.notice = err; dirty = true}
	for &slot in artwork.slots {
		sync.mutex_lock(&artwork.mutex)
		ready := slot.ready
		request: ui.Image_Request
		surface: ^sdl.Surface
		wanted: bool
		if ready {
			request, surface = slot.request, slot.surface
			wanted = artwork_wanted(request)
		}
		sync.mutex_unlock(&artwork.mutex)
		if !ready {continue}
		version, current := ui.catalog.artwork[request.path]
		want_upload :=
			!playing &&
			((wanted && ui.image_wanted(request)) ||
					(!request.backdrop && current && version == request.version))
		if want_upload && surface != nil && uploads >= MAX_UPLOADS_PER_FRAME {
			more_ready = true
			continue
		}
		if want_upload {
			ui.publish_image(renderer, request, surface)
			if surface != nil {uploads += 1}
		}
		if surface != nil {sdl.DestroySurface(surface)}
		sync.mutex_lock(&artwork.mutex)
		slot.surface = nil
		destroy_request(&slot.request)
		slot.ready = false
		sync.cond_broadcast(&artwork.changed)
		sync.mutex_unlock(&artwork.mutex)
		dirty = true
	}
	if more_ready {wake_ui()}
	return dirty
}

close_artwork :: proc() {
	sync.atomic_store(&artwork.cancelled, true)
	sync.mutex_lock(&artwork.mutex)
	sync.cond_broadcast(&artwork.changed)
	sync.mutex_unlock(&artwork.mutex)
	for &slot in artwork.slots {
		if slot.worker != nil {thread.destroy(slot.worker); slot.worker = nil}
		if slot.surface != nil {sdl.DestroySurface(slot.surface); slot.surface = nil}
		destroy_request(&slot.request)
		slot.ready = false
	}
	for &req in artwork.wanted[:artwork.wanted_count] {destroy_request(&req)}
	for &req in artwork.pending[:artwork.pending_count] {destroy_request(&req)}
	if ui.notice == artwork.error {ui.notice = ""}
	delete(artwork.error)
	artwork = {}
}
