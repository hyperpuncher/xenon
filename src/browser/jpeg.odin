#+build linux:default
package browser

import "core:c"
import "core:fmt"
import sdl "vendor:sdl3"

// TurboJPEG 3.x. Each call owns its decoder; workers share no codec state.
foreign import turbojpeg "system:turbojpeg"
JPEG_Scale :: struct {
	num, denom: c.int,
}
JPEG_Param :: enum c.int {
	Width      = 5,
	Height     = 6,
	Lossless   = 15,
	Max_Memory = 23,
}
foreign turbojpeg {
	tj3Init :: proc "c" (kind: c.int) -> rawptr ---
	tj3Destroy :: proc "c" (handle: rawptr) ---
	tj3Get :: proc "c" (handle: rawptr, param: JPEG_Param) -> c.int ---
	tj3Set :: proc "c" (handle: rawptr, param: JPEG_Param, value: c.int) -> c.int ---
	tj3GetErrorStr :: proc "c" (handle: rawptr) -> cstring ---
	tj3DecompressHeader :: proc "c" (handle: rawptr, bytes: [^]u8, size: c.size_t) -> c.int ---
	tj3SetScalingFactor :: proc "c" (handle: rawptr, scale: JPEG_Scale) -> c.int ---
	tj3Decompress8 :: proc "c" (handle: rawptr, bytes: [^]u8, size: c.size_t, pixels: rawptr, pitch, format: c.int) -> c.int ---
}

// Keep enough pixels for the requested size. Half and quarter IDCT support SIMD.
jpeg_divisor :: proc(width, height, target_w, target_h: i32) -> i32 {
	divisor := i32(1)
	for next in ([3]i32{2, 4, 8}) {
		if (width + next - 1) / next >= target_w &&
		   (height + next - 1) / next >= target_h {divisor = next}
	}
	return divisor
}

decode_jpeg :: proc(bytes: []u8, request: Image_Request) -> ^sdl.Surface {
	handle := tj3Init(1) // TJINIT_DECOMPRESS
	if handle == nil {return nil}
	defer tj3Destroy(handle)
	if tj3Set(handle, .Max_Memory, 64) < 0 ||
	   tj3DecompressHeader(handle, raw_data(bytes), c.size_t(len(bytes))) < 0 {return nil}
	width, height := tj3Get(handle, .Width), tj3Get(handle, .Height)
	if width <= 0 || height <= 0 || i64(width) * i64(height) > 16 * 1024 * 1024 {return nil}
	divisor :=
		tj3Get(handle, .Lossless) != 0 ? 1 : jpeg_divisor(width, height, request.width, request.height)
	if tj3SetScalingFactor(handle, {1, divisor}) < 0 {return nil}
	surface := sdl.CreateSurface(
		(width + divisor - 1) / divisor,
		(height + divisor - 1) / divisor,
		.RGBA32,
	)
	if surface == nil {return nil}
	// TJPF_RGBA supplies opaque alpha directly, without a full-size conversion.
	if tj3Decompress8(
		   handle,
		   raw_data(bytes),
		   c.size_t(len(bytes)),
		   surface.pixels,
		   surface.pitch,
		   7,
	   ) <
	   0 {
		fmt.eprintln("jpeg:", string(tj3GetErrorStr(handle)))
		sdl.DestroySurface(surface)
		return nil
	}
	return surface
}
