package storage

import "core:os"
import "core:strings"

// Replace app-local state only after the new contents have been written and synced.
write_atomic :: proc(path: string, data: []u8) -> bool {
	temporary := strings.concatenate({path, ".new"})
	defer delete(temporary)
	_ = os.remove(temporary)
	file, open_error := os.open(temporary, {.Create, .Write, .Excl}, {.Read_User, .Write_User})
	if open_error != nil {return false}
	defer os.remove(temporary)
	written, write_error := os.write(file, data)
	sync_error := os.sync(file)
	close_error := os.close(file)
	if write_error != nil ||
	   written != len(data) ||
	   sync_error != nil ||
	   close_error != nil {return false}
	return os.rename(temporary, path) == nil
}
