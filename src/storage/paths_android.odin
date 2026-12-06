#+build linux:android
package storage

import "core:strings"
import sdl "vendor:sdl3"

@(private)
app_dir :: proc(kind: Dir_Kind, allocator := context.allocator) -> (string, bool) {
	if kind == .Config {
		if ext := sdl.GetAndroidExternalStoragePath(); ext != nil {
			return strings.clone(strings.trim_right(string(ext), "/"), allocator), true
		}
	}
	raw := sdl.GetPrefPath("hyperpuncher", "xenon")
	if raw == nil {return "", false}
	defer sdl.free(rawptr(raw))
	return strings.clone(strings.trim_right(string(cstring(raw)), "/"), allocator), true
}
