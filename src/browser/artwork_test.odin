#+test
package browser

import "core:testing"
import sdl "vendor:sdl3"

@(test)
transparent_logo_padding_is_removed :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(100, 60, .RGBA32)
	if !testing.expect(t, surface != nil) {return}
	assert(sdl.ClearSurface(surface, 0, 0, 0, 0))
	bounds := sdl.Rect{20, 10, 40, 20}
	assert(sdl.FillSurfaceRect(surface, &bounds, 0xffffffff))
	cropped := prepare_image(surface, {path = "/clearlogo.png", width = 680, height = 116})
	if !testing.expect(t, cropped != nil) {return}
	defer sdl.DestroySurface(cropped)
	testing.expect_value(t, cropped.w, 40)
	testing.expect_value(t, cropped.h, 20)
	alpha: u8
	assert(sdl.ReadSurfacePixel(cropped, 0, 0, nil, nil, nil, &alpha))
	testing.expect_value(t, alpha, u8(255))
}
