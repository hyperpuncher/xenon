#+build linux:android
package subtitles

import sdl "vendor:sdl3"

// On Android TV, Media3 SubtitleView renders embedded and external subtitles natively.
Renderer :: struct {}

close :: proc(r: ^Renderer) {
	_ = r
}

draw :: proc(r: ^Renderer, renderer: ^sdl.Renderer) -> bool {
	_ = r
	_ = renderer
	return true
}
