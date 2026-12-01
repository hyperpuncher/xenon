#+build linux:android
package main

import "base:runtime"
import "core:c"
import "core:sync"
import "core:sys/android"

@(private = "file")
runtime_started: bool

@(export, link_name = "SDL_main")
sdl_main :: proc "c" (argc: c.int, argv: [^]cstring) -> c.int {
	_ = argc
	_ = argv
	context = runtime.default_context()
	if !sync.atomic_exchange(&runtime_started, true) {
		runtime._startup_runtime()
		_ = android.redirect_stdio_to_logcat("xenon")
	}
	return run_app() ? 0 : 1
}
