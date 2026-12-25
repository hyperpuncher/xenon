#+build linux:default
package player

import "../nfs"
import "base:runtime"
import "core:c"
import "core:fmt"

@(private = "file")
NFS_Stream :: struct {
	client: ^nfs.Client,
	file:   ^nfs.File,
}

@(private)
nfs_cb_open :: proc "c" (_: rawptr, uri: cstring, info: ^MPV_Stream_CB_Info) -> c.int {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	client, file, err := nfs.open_url(string(uri), timeout_ms = 10000, autoreconnect = 1)
	if err != "" {
		fmt.eprintln("mpv nfs open failed:", err)
		delete(err)
		return MPV_ERROR_LOADING_FAILED
	}
	stream := new(NFS_Stream)
	stream.client = client
	stream.file = file
	info.cookie = stream
	info.read_fn = nfs_cb_read
	info.seek_fn = nfs_cb_seek
	info.size_fn = nfs_cb_size
	info.close_fn = nfs_cb_close
	return 0
}

@(private = "file")
nfs_cb_read :: proc "c" (cookie: rawptr, buf: [^]u8, nbytes: u64) -> i64 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	stream := cast(^NFS_Stream)cookie
	if stream == nil || stream.client == nil || stream.file == nil {return -1}
	got := nfs.read(stream.client, stream.file, buf[:nbytes])
	if got < 0 {return -1}
	return i64(got)
}

@(private = "file")
nfs_cb_seek :: proc "c" (cookie: rawptr, offset: i64) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil || stream.file == nil {return MPV_ERROR_GENERIC}
	pos, ok := nfs.seek(stream.file, offset, 0)
	if !ok {return MPV_ERROR_GENERIC}
	return i64(pos)
}

@(private = "file")
nfs_cb_size :: proc "c" (cookie: rawptr) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil || stream.file == nil {return MPV_ERROR_UNSUPPORTED}
	return i64(stream.file.size)
}

@(private = "file")
nfs_cb_close :: proc "c" (cookie: rawptr) {
	context = runtime.default_context()
	stream := cast(^NFS_Stream)cookie
	if stream == nil {return}
	nfs.close(stream.file)
	nfs.destroy(stream.client)
	free(stream)
}
