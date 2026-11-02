package nfs

import "core:c"

NFS_Context :: struct {}
NFS_File :: struct {}
NFS_URL :: struct {
	server:     cstring,
	port:       c.int,
	path, file: cstring,
}
foreign import libnfs "system:nfs"
foreign libnfs {
	nfs_get_error :: proc(_: ^NFS_Context) -> cstring ---
	nfs_init_context :: proc() -> ^NFS_Context ---
	nfs_destroy_context :: proc(_: ^NFS_Context) ---
	nfs_set_timeout :: proc(_: ^NFS_Context, _: c.int) ---
	nfs_set_autoreconnect :: proc(_: ^NFS_Context, _: c.int) ---
	nfs_parse_url_full :: proc(_: ^NFS_Context, _: cstring) -> ^NFS_URL ---
	nfs_destroy_url :: proc(_: ^NFS_URL) ---
	nfs_mount :: proc(_: ^NFS_Context, server, path: cstring) -> c.int ---
	nfs_open :: proc(_: ^NFS_Context, path: cstring, flags: c.int, file: ^^NFS_File) -> c.int ---
	nfs_close :: proc(_: ^NFS_Context, _: ^NFS_File) -> c.int ---
	nfs_read :: proc(_: ^NFS_Context, _: ^NFS_File, _: rawptr, _: c.size_t) -> c.int ---
	nfs_lseek :: proc(_: ^NFS_Context, _: ^NFS_File, _: i64, _: c.int, _: ^u64) -> c.int ---
}
