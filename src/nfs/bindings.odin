package nfs

import "core:c"

NFS_Context :: struct {}
NFS_File :: struct {}
NFS_Dir :: struct {}
NFS_URL :: struct {
	server:     cstring,
	port:       c.int,
	path, file: cstring,
}
// Prefix only. Entries belong to libnfs and must not be allocated by Odin.
NFS_Dirent :: struct {
	next:         ^NFS_Dirent,
	name:         cstring,
	inode:        u64,
	type, mode:   u32,
	size:         u64,
	atime, mtime: struct {
		sec, usec: c.long,
	},
}
NFS_Callback :: #type proc "c" (status: c.int, client: ^NFS_Context, data, private: rawptr)

foreign import libnfs "system:nfs"
foreign libnfs {
	nfs_get_error :: proc(_: ^NFS_Context) -> cstring ---
	nfs_init_context :: proc() -> ^NFS_Context ---
	nfs_destroy_context :: proc(_: ^NFS_Context) ---
	nfs_set_timeout :: proc(_: ^NFS_Context, _: c.int) ---
	nfs_set_autoreconnect :: proc(_: ^NFS_Context, _: c.int) ---
	nfs_set_readonly :: proc(_: ^NFS_Context, _: c.int) ---
	nfs_parse_url_full :: proc(_: ^NFS_Context, _: cstring) -> ^NFS_URL ---
	nfs_parse_url_dir :: proc(_: ^NFS_Context, _: cstring) -> ^NFS_URL ---
	nfs_destroy_url :: proc(_: ^NFS_URL) ---
	nfs_mount :: proc(_: ^NFS_Context, server, path: cstring) -> c.int ---
	nfs_open :: proc(_: ^NFS_Context, path: cstring, flags: c.int, file: ^^NFS_File) -> c.int ---
	nfs_close :: proc(_: ^NFS_Context, _: ^NFS_File) -> c.int ---
	nfs_read :: proc(_: ^NFS_Context, _: ^NFS_File, _: rawptr, _: c.size_t) -> c.int ---
	nfs_lseek :: proc(_: ^NFS_Context, _: ^NFS_File, _: i64, _: c.int, _: ^u64) -> c.int ---
	nfs_opendir :: proc(_: ^NFS_Context, _: cstring, _: ^^NFS_Dir) -> c.int ---
	nfs_readdir :: proc(_: ^NFS_Context, _: ^NFS_Dir) -> ^NFS_Dirent ---
	nfs_closedir :: proc(_: ^NFS_Context, _: ^NFS_Dir) ---
	nfs_open_async :: proc(_: ^NFS_Context, _: cstring, _: c.int, _: NFS_Callback, _: rawptr) -> c.int ---
	nfs_read_async :: proc(_: ^NFS_Context, _: ^NFS_File, _: rawptr, _: c.size_t, _: NFS_Callback, _: rawptr) -> c.int ---
	nfs_close_async :: proc(_: ^NFS_Context, _: ^NFS_File, _: NFS_Callback, _: rawptr) -> c.int ---
	nfs_get_fd :: proc(_: ^NFS_Context) -> c.int ---
	nfs_which_events :: proc(_: ^NFS_Context) -> c.int ---
	nfs_service :: proc(_: ^NFS_Context, _: c.int) -> c.int ---
}
