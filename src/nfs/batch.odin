package nfs

import "base:runtime"
import "core:c"
import "core:strings"
import "core:sync"
import "core:sys/posix"

NFS_Callback :: #type proc "c" (status: c.int, client: ^NFS_Context, data, private: rawptr)
foreign import libnfs "system:nfs"
foreign libnfs {
	nfs_open_async :: proc(_: ^NFS_Context, _: cstring, _: c.int, _: NFS_Callback, _: rawptr) -> c.int ---
	nfs_read_async :: proc(_: ^NFS_Context, _: ^NFS_File, _: rawptr, _: c.size_t, _: NFS_Callback, _: rawptr) -> c.int ---
	nfs_close_async :: proc(_: ^NFS_Context, _: ^NFS_File, _: NFS_Callback, _: rawptr) -> c.int ---
	nfs_get_fd :: proc(_: ^NFS_Context) -> c.int ---
	nfs_which_events :: proc(_: ^NFS_Context) -> c.int ---
	nfs_service :: proc(_: ^NFS_Context, _: c.int) -> c.int ---
}

Read_Request :: struct {
	path:  string,
	size:  u64,
	data:  []u8,
	error: i32,
}
Read_Slot :: struct {
	request: ^Read_Request,
	file:    ^NFS_File,
	offset:  int,
	done:    bool,
}

batch_closed :: proc "c" (status: c.int, _: ^NFS_Context, _, private: rawptr) {
	context = runtime.default_context()
	slot := cast(^Read_Slot)private
	if status < 0 && slot.request.error == 0 {slot.request.error = status}
	slot.file = nil
	slot.done = true
}

batch_close :: proc(client: ^NFS_Context, slot: ^Read_Slot) {
	if result := nfs_close_async(client, slot.file, batch_closed, slot);
	   result < 0 {slot.request.error = result; slot.done = true}
}

batch_read_done :: proc "c" (status: c.int, client: ^NFS_Context, _, private: rawptr) {
	context = runtime.default_context()
	slot := cast(^Read_Slot)private
	if status <=
	   0 {slot.request.error = status == 0 ? -5 : status; batch_close(client, slot); return}
	slot.offset += int(status)
	if slot.offset == len(slot.request.data) {batch_close(client, slot); return}
	if result := nfs_read_async(
		client,
		slot.file,
		raw_data(slot.request.data[slot.offset:]),
		c.size_t(int(len(slot.request.data)) - slot.offset),
		batch_read_done,
		slot,
	); result < 0 {
		slot.request.error = result; batch_close(client, slot)
	}
}

batch_opened :: proc "c" (status: c.int, client: ^NFS_Context, data, private: rawptr) {
	context = runtime.default_context()
	slot := cast(^Read_Slot)private
	if status < 0 {slot.request.error = status; slot.done = true; return}
	slot.file = cast(^NFS_File)data
	if len(slot.request.data) == 0 {batch_close(client, slot); return}
	if result := nfs_read_async(
		client,
		slot.file,
		raw_data(slot.request.data),
		c.size_t(len(slot.request.data)),
		batch_read_done,
		slot,
	); result < 0 {
		slot.request.error = result; batch_close(client, slot)
	}
}

// Eight independent open/read/close chains share one connection and event loop.
// No callback owns Odin allocations; the caller owns every result buffer.
read_many :: proc(client: ^NFS_Context, requests: []Read_Request, cancelled: ^bool) {
	slots: [8]Read_Slot
	next, active := 0, 0
	for next < len(requests) || active > 0 {
		stopping := sync.atomic_load(cancelled)
		for &slot in slots {
			if slot.request != nil && slot.done {
				if slot.file != nil {_ = nfs_close(client, slot.file)}
				slot = {}; active -= 1
			}
			if slot.request != nil || stopping || next >= len(requests) {continue}
			request := &requests[next]; next += 1
			if request.data != nil {continue} 	// Already supplied by the local cache.
			if request.size > 2 * 1024 * 1024 {request.error = -27; continue}
			request.data = make([]u8, int(request.size))
			slot.request = request
			name := strings.clone_to_cstring(request.path)
			result := nfs_open_async(client, name, 0, batch_opened, &slot)
			delete(name)
			active += 1
			if result < 0 {request.error = result; slot.done = true}
		}
		if stopping && active == 0 {break}
		if active == 0 {continue}
		fd := posix.pollfd {
			fd     = posix.FD(nfs_get_fd(client)),
			events = transmute(posix.Poll_Event)i16(nfs_which_events(client)),
		}
		if posix.poll(&fd, 1, 100) < 0 {continue}
		if nfs_service(client, c.int(transmute(i16)fd.revents)) < 0 {
			for &slot in slots {if slot.request != nil {slot.request.error = -5; slot.done = true}}
		}
	}
	for &request in requests {if stopping := sync.atomic_load(cancelled); stopping && request.data == nil {request.error = -125}}
}
