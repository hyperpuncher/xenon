package playback

import nf "../nfs"
import "base:runtime"
import "core:c"
import "core:sync"

open_nfs :: proc(r: ^Reader, source: cstring) -> i32 {
	r.stage = 1
	client, file, err := nf.open_url(string(source), timeout_ms = 5000, autoreconnect = 0)
	if err != "" {
		delete(err)
		return ERROR_ARGUMENT
	}
	r.nfs = client
	r.file = file
	r.size = i64(file.size)
	r.stage = 4
	buffer := av_malloc(1024 * 1024)
	if buffer == nil {return ERROR_MEMORY}
	r.io = avio_alloc_context(buffer, 1024 * 1024, 0, r, read_nfs, nil, seek_nfs)
	if r.io == nil {av_freep(&buffer); return ERROR_MEMORY}
	r.io.seekable = 1
	r.format.pb = r.io
	r.format.flags |= 0x80 // AVFMT_FLAG_CUSTOM_IO
	return 0
}

read_nfs :: proc "c" (opaque: rawptr, data: [^]u8, size: c.int) -> c.int {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	r := cast(^Reader)opaque
	if sync.atomic_load(&r.cancelled) {return ERROR_EXIT}
	if size <= 0 {return 0}
	result := nf.read(r.nfs, r.file, data[:size])
	return result == 0 ? ERROR_EOF : c.int(result)
}

seek_nfs :: proc "c" (opaque: rawptr, offset: i64, whence: c.int) -> i64 {
	r := cast(^Reader)opaque
	if sync.atomic_load(&r.cancelled) {return i64(ERROR_EXIT)}
	if whence == SEEK_SIZE {return r.size}
	pos, ok := nf.seek(r.file, offset, int(whence & ~c.int(SEEK_FORCE)))
	return ok ? i64(pos) : -1
}
