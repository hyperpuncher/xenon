package storage

import "core:os"
import "core:path/filepath"
import "core:strings"

// Create directory and missing parents bottom-up so traverse-only ancestors (e.g. Android /data) succeed.
ensure_dir :: proc(path: string, perm := os.Permissions_Default_Directory) -> bool {
	if path == "" || path == "." || path == "/" {return true}
	err := os.make_directory(path, perm)
	if err == nil || err == .Exist {return true}
	if err != .Not_Exist {return false}
	parent := filepath.dir(path)
	if parent == "" || parent == "." || parent == "/" || parent == path {return false}
	if !ensure_dir(parent, perm) {return false}
	err = os.make_directory(path, perm)
	return err == nil || err == .Exist
}

// Keep durable writes for user state. Rebuildable caches only need atomic replacement.
write_atomic :: proc(path: string, data: []u8, durable: bool = true) -> bool {
	if dir := filepath.dir(path); dir != "" && dir != "." {
		_ = ensure_dir(dir)
	}
	temporary := strings.concatenate({path, ".new"})
	defer delete(temporary)
	_ = os.remove(temporary)
	file, open_error := os.open(temporary, {.Create, .Write, .Excl}, {.Read_User, .Write_User})
	if open_error != nil {return false}
	defer os.remove(temporary)
	written, write_error := os.write(file, data)
	sync_error: os.Error
	if durable {sync_error = os.sync(file)}
	close_error := os.close(file)
	if write_error != nil ||
	   written != len(data) ||
	   sync_error != nil ||
	   close_error != nil {return false}
	return os.rename(temporary, path) == nil
}
