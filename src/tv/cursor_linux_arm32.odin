package main

import sdl "vendor:sdl3"

tv_cursor: ^sdl.Cursor

// Use the firmware arrow and the current small-pointer setting, as in LeanTube.
open_tv_cursor :: proc() -> bool {
	surface := sdl.LoadPNG("/usr/share/im/cursorTypeAszSstN.png")
	if surface == nil {return false}
	defer sdl.DestroySurface(surface)
	// Match LeanTube's correction for Wayland cursor alpha blending.
	// Keep the firmware image and its opacity unchanged.
	for y in 0 ..< surface.h {
		for x in 0 ..< surface.w {
			r, g, b, a: u8
			if !sdl.ReadSurfacePixel(surface, x, y, &r, &g, &b, &a) {return false}
			if r > a || g > a || b > a {
				if !sdl.WriteSurfacePixel(
					surface,
					x,
					y,
					min(r, a),
					min(g, a),
					min(b, a),
					a,
				) {return false}
			}
		}
	}
	tv_cursor = sdl.CreateColorCursor(surface, 0, 0)
	return tv_cursor != nil && sdl.SetCursor(tv_cursor)
}

close_tv_cursor :: proc() {
	if tv_cursor != nil {sdl.DestroyCursor(tv_cursor); tv_cursor = nil}
}
