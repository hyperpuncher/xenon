package storage

import "core:path/filepath"

Dir_Kind :: enum {
	Config,
	State,
	Cache,
}

app_path :: proc(kind: Dir_Kind, name: string, allocator := context.allocator) -> (string, bool) {
	dir, ok := app_dir(kind, context.temp_allocator)
	if !ok {return "", false}
	path, err := filepath.join({dir, name}, allocator)
	return path, err == nil
}
