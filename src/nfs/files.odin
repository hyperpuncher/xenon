package nfs

import "core:c"
import "core:net"
import "core:strings"

NFS_Dir :: struct {}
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
foreign import libnfs "system:nfs"
foreign libnfs {
	nfs_set_readonly :: proc(_: ^NFS_Context, _: c.int) ---
	nfs_parse_url_dir :: proc(_: ^NFS_Context, _: cstring) -> ^NFS_URL ---
	nfs_opendir :: proc(_: ^NFS_Context, _: cstring, _: ^^NFS_Dir) -> c.int ---
	nfs_readdir :: proc(_: ^NFS_Context, _: ^NFS_Dir) -> ^NFS_Dirent ---
	nfs_closedir :: proc(_: ^NFS_Context, _: ^NFS_Dir) ---
}

connect :: proc(source: string) -> (^NFS_Context, string) {
	client := nfs_init_context()
	if client == nil {return nil, strings.clone("cannot create NFS client")}
	text := strings.clone_to_cstring(source)
	defer delete(text)
	url := nfs_parse_url_dir(client, text)
	if url ==
	   nil {nfs_destroy_context(client); return nil, strings.clone("invalid NFS export URL")}
	defer nfs_destroy_url(url)
	nfs_set_timeout(client, 5000)
	nfs_set_autoreconnect(client, 2)
	nfs_set_readonly(client, 1)
	if nfs_mount(client, url.server, url.path) < 0 {
		message := strings.clone(string(nfs_get_error(client)))
		nfs_destroy_context(client)
		return nil, message
	}
	return client, ""
}

// A caller owns the returned bytes. Media files are not loaded through this API.
read_all :: proc(
	client: ^NFS_Context,
	path: string,
	limit: int = 32 * 1024 * 1024,
	known_size: Maybe(u64) = nil,
) -> (
	[]u8,
	bool,
) {
	name := strings.clone_to_cstring(path)
	defer delete(name)
	file: ^NFS_File
	if nfs_open(client, name, 0, &file) < 0 {return nil, false}
	defer nfs_close(client, file)
	size, supplied := known_size.(u64)
	if !supplied {
		if nfs_lseek(client, file, 0, 2, &size) < 0 {return nil, false}
		position: u64
		if nfs_lseek(client, file, 0, 0, &position) < 0 {return nil, false}
	}
	if size > u64(limit) {return nil, false}
	data := make([]u8, int(size))
	read := 0
	for read < len(data) {
		n := nfs_read(
			client,
			file,
			raw_data(data[read:]),
			c.size_t(min(len(data) - read, 1024 * 1024)),
		)
		if n <= 0 {delete(data); return nil, false}
		read += int(n)
	}
	return data, true
}

// Escape each path component, preserving separators and the export's options.
file_url :: proc(base, path: string, allocator := context.allocator) -> string {
	root, query := base, ""
	if index := strings.index_byte(base, '?');
	   index >= 0 {root, query = base[:index], base[index:]}
	path := path
	encoded := strings.builder_make(0, len(base) + len(path) + 16, allocator)
	strings.write_string(&encoded, strings.trim_right(root, "/"))
	for part in strings.split_iterator(&path, "/") {
		if part == "" {continue}
		strings.write_byte(&encoded, '/')
		segment := net.percent_encode(part, allocator)
		strings.write_string(&encoded, segment)
		delete(segment, allocator)
	}
	strings.write_string(&encoded, query)
	return strings.to_string(encoded)
}
