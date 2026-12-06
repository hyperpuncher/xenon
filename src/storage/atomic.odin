package storage

import "core:os"
import "core:path/filepath"
import "core:strings"

// Keep durable writes for user state. Rebuildable caches only need atomic replacement.
write_atomic :: proc(path: string, data: []u8, durable: bool = true) -> bool {
	if dir := filepath.dir(path); dir != "" && dir != "." {
		_ = os.make_directory_all(dir)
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
