#+test
package browser

import "core:fmt"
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

@(test)
returning_to_posters_does_not_reload_them_after_backdrop_changes :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(16, 16, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer clear_images()
	defer {async_images = false}
	poster := sdl.CreateSurface(450, 675, .RGBA32)
	assert(poster != nil)
	defer sdl.DestroySurface(poster)
	assert(sdl.ClearSurface(poster, 1, 0.2, 0.1, 1))
	backdrop := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(backdrop != nil)
	defer sdl.DestroySurface(backdrop)
	assert(sdl.ClearSurface(backdrop, 0, 0, 0, 1))

	logo := sdl.CreateSurface(680, 116, .RGBA32)
	assert(logo != nil)
	defer sdl.DestroySurface(logo)
	assert(sdl.ClearSurface(logo, 1, 1, 1, 1))
	assert(sdl.ClearSurface(surface, 0, 0, 0, 1))
	for i in 0 ..< 3 {publish_image(renderer, {fmt.tprintf("/icon-%d.png", i), 64, 64}, surface)}
	for i in 0 ..< 63 {
		image_tick += 1
		for &entry in images {entry.used = false}
		for icon in 0 ..< 3 {_ = texture_for(renderer, fmt.tprintf("/icon-%d.png", icon), 64, 64)}
		publish_image(renderer, {fmt.tprintf("/logo-%d.png", i), 680, 116}, logo)
		publish_image(renderer, {fmt.tprintf("/poster-%d.jpg", i), 450, 675}, poster)
		publish_image(renderer, {fmt.tprintf("/backdrop-%d.jpg", i), 1920, 1080}, backdrop)
		trim_images()
	}
	backdrops: int
	for entry in images {if entry.width == 1920 && entry.height == 1080 {backdrops += 1}}
	testing.expect_value(t, backdrops, 1)

	async_images = true
	image_request_count = 0
	for i in 0 ..< 63 {
		testing.expect(t, texture_for(renderer, fmt.tprintf("/logo-%d.png", i), 680, 116) != nil)
		texture := texture_for(renderer, fmt.tprintf("/poster-%d.jpg", i), 450, 675)
		if !testing.expect(t, texture != nil, "previous posters must remain cached") {return}
		assert(sdl.RenderTexture(renderer, texture, nil, nil))
		assert(sdl.RenderPresent(renderer))
		red: u8
		assert(sdl.ReadSurfacePixel(surface, 0, 0, &red, nil, nil, nil))
		testing.expect_value(t, red, u8(255))
	}
	testing.expect_value(t, image_request_count, 0)

	// A longer history must still evict old posters rather than grow without a bound.
	async_images = false
	for i in 63 ..< 180 {
		image_tick += 1
		for &entry in images {entry.used = false}
		publish_image(renderer, {fmt.tprintf("/poster-%d.jpg", i), 450, 675}, poster)
		trim_images()
	}
	bytes: i64
	for entry in images {
		if entry.texture != nil {bytes += i64(entry.texture.w) * i64(entry.texture.h) * 4}
	}
	testing.expect(t, bytes <= TEXTURE_BUDGET)
	async_images = true
	testing.expect(t, texture_for(renderer, "/poster-179.jpg", 450, 675) != nil)
	testing.expect(t, texture_for(renderer, "/poster-0.jpg", 450, 675) == nil)
}
