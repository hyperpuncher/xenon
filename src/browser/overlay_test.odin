#+test
package browser

import "core:testing"
import sdl "vendor:sdl3"

@(test)
osd_regions_crop_transparent_pixels :: proc(t: ^testing.T) {
	// Include extra pitch and a pixel with RGB but no alpha.
	pixels: [12][148]u8
	surface := sdl.Surface {
		w      = 35,
		h      = 12,
		pitch  = 148,
		pixels = &pixels,
	}
	pixels[0][4] = 255
	pixels[1][17 * 4 + 3] = 255
	pixels[2][34 * 4 + 3] = 128
	pixels[6][3 * 4 + 3] = 255
	pixels[9][4 * 4 + 3] = 255
	pixels[11][5 * 4 + 3] = 255
	regions := overlay_regions(&surface)
	testing.expect_value(t, regions[0], sdl.Rect{17, 1, 18, 2})
	testing.expect_value(t, regions[1], sdl.Rect{3, 6, 1, 1})
	testing.expect_value(t, regions[2], sdl.Rect{0, 9, 6, 3})
	testing.expect_value(
		t,
		overlay_regions(&sdl.Surface{w = 35, h = 1, pitch = 148, pixels = &pixels}),
		[3]sdl.Rect{},
	)
}

@(test)
osd_redraw_clears_previous_controls :: proc(t: ^testing.T) {
	base := sdl.CreateSurface(1920, 1080, .BGRA32)
	assert(base != nil)
	defer sdl.DestroySurface(base)
	renderer := sdl.CreateSoftwareRenderer(base)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()

	ov, ok := overlay_begin(1920, 1080)
	assert(ok)
	defer overlay_end(&ov)
	assert(overlay_draw(&ov, {50, 100, false, false, true}))
	testing.expect(t, ov.damage[0].w > 0 && ov.damage[2].w > 0)
	assert(overlay_draw(&ov, {50, 100, false, false, false}))
	testing.expect_value(t, ov.damage, [OVERLAY_BANDS]sdl.Rect{})
}
