package playback

import nf "../nfs"
import "base:runtime"
import "core:c"
import "core:sync"

open_nfs :: proc(r: ^Reader, source: cstring) -> i32 {
	r.stage = 1
	r.nfs = nf.nfs_init_context()
	if r.nfs == nil {return ERROR_MEMORY}
	url := nf.nfs_parse_url_full(r.nfs, source)
	if url == nil {return ERROR_ARGUMENT}
	defer nf.nfs_destroy_url(url)
	nf.nfs_set_timeout(r.nfs, 5000)
	nf.nfs_set_autoreconnect(r.nfs, 0)
	r.stage = 2
	result := nf.nfs_mount(r.nfs, url.server, url.path)
	if result < 0 {return result}
	r.stage = 3
	result = nf.nfs_open(r.nfs, url.file, 0, &r.file)
	if result < 0 {return result}
	r.stage = 4
	size: u64
	result = nf.nfs_lseek(r.nfs, r.file, 0, 2, &size)
	if result < 0 {return result}
	r.size = i64(size)
	result = nf.nfs_lseek(r.nfs, r.file, 0, 0, &size)
	if result < 0 {return result}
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
	r := cast(^Reader)opaque
	if sync.atomic_load(&r.cancelled) {return ERROR_EXIT}
	result := nf.nfs_read(r.nfs, r.file, data, c.size_t(size))
	return result == 0 ? ERROR_EOF : result
}

seek_nfs :: proc "c" (opaque: rawptr, offset: i64, whence: c.int) -> i64 {
	context = runtime.default_context()
	r := cast(^Reader)opaque
	if sync.atomic_load(&r.cancelled) {return i64(ERROR_EXIT)}
	if whence == SEEK_SIZE {return r.size}
	position: u64
	result := nf.nfs_lseek(r.nfs, r.file, offset, whence & ~c.int(SEEK_FORCE), &position)
	return result < 0 ? i64(result) : i64(position)
}
