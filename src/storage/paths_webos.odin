#+build linux arm32
#+build !linux:android
package storage

import "core:path/filepath"

@(private)
app_dir :: proc(kind: Dir_Kind, allocator := context.allocator) -> (string, bool) {
	sub := kind == .State ? "state" : (kind == .Cache ? "cache" : "")
	path, err := filepath.join({"/media/developer/xenon", sub}, allocator)
	return path, err == nil
}
