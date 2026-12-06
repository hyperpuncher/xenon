#+build !linux:android
#+build !arm32
package storage

import "core:os"
import "core:path/filepath"

@(private)
app_dir :: proc(kind: Dir_Kind, allocator := context.allocator) -> (string, bool) {
	base: string
	err: os.Error
	switch kind {
	case .Config:
		base, err = os.user_config_dir(context.temp_allocator)
	case .State:
		base, err = os.user_state_dir(context.temp_allocator)
	case .Cache:
		base, err = os.user_cache_dir(context.temp_allocator)
	}
	if err != nil || base == "" {return "", false}
	path, jerr := filepath.join({base, "xenon"}, allocator)
	return path, jerr == nil
}
