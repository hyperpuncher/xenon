package library

import "core:os"
import "core:strings"
import "core:time"

Entry :: struct {
	name:        string,
	directory:   bool,
	size:        u64,
	modified_ns: i64,
}
Source :: struct {
	data:     rawptr,
	prefetch: proc(data: rawptr, files: []NFO_File),
	list:     proc(data: rawptr, path: string) -> ([dynamic]Entry, bool),
	read:     proc(data: rawptr, path: string, size: u64) -> ([]u8, bool),
}

list_local :: proc(_: rawptr, path: string) -> (result: [dynamic]Entry, ok: bool) {
	files, err := os.read_all_directory_by_path(path, context.allocator)
	if err != nil {return}
	defer delete(files)
	for info in files {
		if info.type == .Directory ||
		   info.type ==
			   .Regular {append(&result, Entry{strings.clone(info.name), info.type == .Directory, u64(info.size), time.to_unix_nanoseconds(info.modification_time)})}
		os.file_info_delete(info, context.allocator)
	}
	return result, true
}

read_local :: proc(_: rawptr, path: string, _: u64) -> ([]u8, bool) {
	data, err := os.read_entire_file(path, context.allocator)
	return data, err == nil
}

contains :: proc(entries: []Entry, name: string) -> bool {
	for entry in entries {if !entry.directory && entry.name == name {return true}}
	return false
}
