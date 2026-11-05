package browser

import "../cache"
import "core:fmt"
import sdl "vendor:sdl3"

pixels_key :: proc(request: Image_Request) -> string {
	return fmt.aprintf("rgba-v1:%dx%d:%s", request.width, request.height, request.path)
}

// Store tightly packed, lossless display pixels, not another compressed image.
read_pixels :: proc(store: ^cache.Store, request: Image_Request) -> ^sdl.Surface {
	if request.version.size == 0 {return nil}
	key := pixels_key(request)
	defer delete(key)
	data, found := cache.get(store, key, request.version)
	if !found {return nil}
	defer delete(data)
	if len(data) < 8 {return nil}
	header: [8]u8
	copy(header[:], data[:8])
	dimensions := transmute([2]u32le)header
	w, h := i64(dimensions[0]), i64(dimensions[1])
	if w <= 0 ||
	   h <= 0 ||
	   w > i64(request.width) ||
	   h > i64(request.height) ||
	   8 + w * h * 4 != i64(len(data)) {return nil}
	surface := sdl.CreateSurface(i32(w), i32(h), .RGBA32)
	if surface == nil {return nil}
	if !sdl.LockSurface(surface) {sdl.DestroySurface(surface); return nil}
	ok := sdl.ConvertPixels(
		i32(w),
		i32(h),
		.RGBA32,
		raw_data(data[8:]),
		i32(w) * 4,
		.RGBA32,
		surface.pixels,
		surface.pitch,
	)
	sdl.UnlockSurface(surface)
	if !ok {sdl.DestroySurface(surface); return nil}
	return surface
}

write_pixels :: proc(store: ^cache.Store, request: Image_Request, surface: ^sdl.Surface) -> bool {
	if !store.enabled ||
	   request.version.size == 0 ||
	   surface == nil ||
	   sdl.GetSurfaceColorspace(surface) != .SRGB {return false}
	size := 8 + i64(surface.w) * i64(surface.h) * 4
	if surface.w <= 0 ||
	   surface.h <= 0 ||
	   surface.w > request.width ||
	   surface.h > request.height ||
	   size > cache.MAX_FILE {return false}
	if !sdl.LockSurface(surface) {return false}
	defer sdl.UnlockSurface(surface)
	data := make([]u8, int(size))
	defer delete(data)
	header := transmute([8]u8)[2]u32le{u32le(surface.w), u32le(surface.h)}
	copy(data[:8], header[:])
	if !sdl.ConvertPixels(
		surface.w,
		surface.h,
		surface.format,
		surface.pixels,
		surface.pitch,
		.RGBA32,
		raw_data(data[8:]),
		surface.w * 4,
	) {return false}
	key := pixels_key(request)
	defer delete(key)
	return cache.put(store, key, request.version, data, replace = true)
}
