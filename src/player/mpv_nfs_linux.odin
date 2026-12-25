#+build linux:default
package player

import "../nfs"
import "base:runtime"
import "core:c"
import "core:fmt"

@(private = "file")
NFS_Stream :: struct {
	client: ^nfs.NFS_Context,
	file:   ^nfs.NFS_File,
	size:   i64,
}

@(private)
nfs_cb_open :: proc "c" (_: rawptr, uri: cstring, info: ^MPV_Stream_CB_Info) -> c.int {
	context = runtime.default_context()
	client := nfs.nfs_init_context()
	if client == nil {return MPV_ERROR_LOADING_FAILED}
	nfs.nfs_set_timeout(client, 10000)
	nfs.nfs_set_autoreconnect(client, 1)
	nfs.nfs_set_readonly(client, 1)
	url := nfs.nfs_parse_url_full(client, uri)
	if url == nil {
		nfs.nfs_destroy_context(client)
		return MPV_ERROR_LOADING_FAILED
	}
	defer nfs.nfs_destroy_url(url)
	if nfs.nfs_mount(client, url.server, url.path) < 0 {
		fmt.eprintln("mpv nfs mount failed:", nfs.nfs_get_error(client))
		nfs.nfs_destroy_context(client)
		return MPV_ERROR_LOADING_FAILED
	}
	file: ^nfs.NFS_File
	if nfs.nfs_open(client, url.file, 0, &file) < 0 {
		fmt.eprintln("mpv nfs open failed:", nfs.nfs_get_error(client))
		nfs.nfs_destroy_context(client)
		return MPV_ERROR_LOADING_FAILED
	}
	end_pos: u64
	size: i64 = MPV_ERROR_UNSUPPORTED
	if nfs.nfs_lseek(client, file, 0, 2, &end_pos) >= 0 {
		size = i64(end_pos)
		_ = nfs.nfs_lseek(client, file, 0, 0, &end_pos)
	}
	stream := new(NFS_Stream)
	stream.client = client
	stream.file = file
	stream.size = size
	info.cookie = stream
	info.read_fn = nfs_cb_read
	info.seek_fn = nfs_cb_seek
	info.size_fn = nfs_cb_size
	info.close_fn = nfs_cb_close
	return 0
}

@(private = "file")
nfs_cb_read :: proc "c" (cookie: rawptr, buf: [^]u8, nbytes: u64) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil || stream.client == nil || stream.file == nil {return -1}
	got := nfs.nfs_read(stream.client, stream.file, buf, c.size_t(nbytes))
	if got < 0 {return -1}
	return i64(got)
}

@(private = "file")
nfs_cb_seek :: proc "c" (cookie: rawptr, offset: i64) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil || stream.client == nil || stream.file == nil {return MPV_ERROR_GENERIC}
	pos: u64
	if nfs.nfs_lseek(stream.client, stream.file, offset, 0, &pos) < 0 {
		return MPV_ERROR_GENERIC
	}
	return i64(pos)
}

@(private = "file")
nfs_cb_size :: proc "c" (cookie: rawptr) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil {return MPV_ERROR_UNSUPPORTED}
	return stream.size
}

@(private = "file")
nfs_cb_close :: proc "c" (cookie: rawptr) {
	context = runtime.default_context()
	stream := cast(^NFS_Stream)cookie
	if stream == nil {return}
	if stream.client != nil && stream.file != nil {
		_ = nfs.nfs_close(stream.client, stream.file)
	}
	if stream.client != nil {
		nfs.nfs_destroy_context(stream.client)
	}
	free(stream)
}
