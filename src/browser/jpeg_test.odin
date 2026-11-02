#+test
package browser

import "core:c"
import "core:testing"
import sdl "vendor:sdl3"

foreign import encoder "system:turbojpeg"
foreign encoder {
	tj3Compress8 :: proc "c" (handle: rawptr, pixels: rawptr, width, pitch, height, format: c.int, bytes: ^^u8, size: ^c.size_t) -> c.int ---
	tj3Free :: proc "c" (bytes: rawptr) ---
}

jpeg_fixture :: proc(width, height: i32, progressive: bool) -> []u8 {
	surface := sdl.CreateSurface(width, height, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	assert(sdl.ClearSurface(surface, 1, 0, 0, 1))
	handle := tj3Init(0)
	assert(handle != nil)
	defer tj3Destroy(handle)
	assert(tj3Set(handle, JPEG_Param(3), 95) == 0) // quality
	assert(tj3Set(handle, JPEG_Param(4), 2) == 0) // 4:2:0
	assert(tj3Set(handle, JPEG_Param(12), progressive ? 1 : 0) == 0)
	bytes: ^u8
	size: c.size_t
	assert(
		tj3Compress8(handle, surface.pixels, width, surface.pitch, height, 7, &bytes, &size) == 0,
	)
	defer tj3Free(bytes)
	result := make([]u8, int(size))
	copy(result, (cast([^]u8)bytes)[:int(size)])
	return result
}

@(test)
jpeg_decode_preserves_color_and_requested_size :: proc(t: ^testing.T) {
	for progressive in ([2]bool{false, true}) {
		bytes := jpeg_fixture(2048, 3072, progressive)
		defer delete(bytes)
		request := Image_Request {
			path   = "/poster.jpg",
			width  = 450,
			height = 675,
		}
		surface := decode_image(bytes, request)
		if !testing.expect(t, surface != nil) {continue}
		testing.expect_value(t, surface.w, 450)
		testing.expect_value(t, surface.h, 675)
		testing.expect_value(t, surface.format, sdl.PixelFormat.RGBA32)
		pixel: [4]u8
		assert(sdl.ReadSurfacePixel(surface, 225, 337, &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
		testing.expect(t, pixel[0] >= 250 && pixel[1] <= 3 && pixel[2] <= 3 && pixel[3] == 255)
		sdl.DestroySurface(surface)
	}
}

@(test)
jpeg_decode_handles_small_odd_and_invalid_images :: proc(t: ^testing.T) {
	for size in ([2][2]i32{{31, 47}, {2001, 3001}}) {
		bytes := jpeg_fixture(size[0], size[1], true)
		defer delete(bytes)
		surface := decode_image(bytes, {path = "/poster.jpg", width = 450, height = 675})
		if !testing.expect(t, surface != nil) {continue}
		testing.expect(t, surface.w > 0 && surface.w <= min(size[0], 450))
		testing.expect(t, surface.h > 0 && surface.h <= min(size[1], 675))
		sdl.DestroySurface(surface)
		for length in ([3]int{0, 2, 20}) {
			surface = decode_image(bytes[:length], {width = 450, height = 675})
			testing.expect(t, surface == nil)
			if surface != nil {sdl.DestroySurface(surface)}
		}
		testing.expect(t, decode_image(bytes, {width = 0, height = 675}) == nil)
	}
}

@(test)
jpeg_header_cannot_request_an_unbounded_surface :: proc(t: ^testing.T) {
	bytes := jpeg_fixture(31, 47, false)
	defer delete(bytes)
	changed := false
	for i in 0 ..< len(bytes) - 8 {
		if bytes[i] == 0xff && bytes[i + 1] == 0xc0 {
			// SOF0: change only width and height to 8192, without decoding pixels.
			bytes[i + 5], bytes[i + 6], bytes[i + 7], bytes[i + 8] = 0x20, 0, 0x20, 0
			changed = true
			break
		}
	}
	testing.expect(t, changed)
	surface := decode_image(bytes, {width = 450, height = 675})
	testing.expect(t, surface == nil)
	if surface != nil {sdl.DestroySurface(surface)}
}
