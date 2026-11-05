#+test
package browser

import "../library"
import "core:fmt"
import "core:os"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
png_artwork_uses_its_content_not_its_filename :: proc(t: ^testing.T) {
	source := sdl.CreateSurface(32, 48, .RGBA32)
	assert(source != nil)
	defer sdl.DestroySurface(source)
	assert(sdl.ClearSurface(source, 1, 0, 0, 0.5))
	expected: [4]u8
	assert(
		sdl.ReadSurfacePixel(source, 0, 0, &expected[0], &expected[1], &expected[2], &expected[3]),
	)
	stream := sdl.IOFromDynamicMem()
	assert(stream != nil)
	defer sdl.CloseIO(stream)
	assert(sdl.SavePNG_IO(source, stream, false))
	size := sdl.GetIOSize(stream)
	assert(size > 8)
	data := sdl.GetPointerProperty(
		sdl.GetIOProperties(stream),
		sdl.PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER,
		nil,
	)
	assert(data != nil)
	bytes := (cast([^]u8)data)[:int(size)]
	for filename in ([]string{"/poster.jpg", "/fanart.jpg", "/poster.png", "/poster.webp", "/poster"}) {
		surface := decode_image(bytes, {path = filename, width = 16, height = 24})
		if !testing.expect(t, surface != nil, filename) {continue}
		defer sdl.DestroySurface(surface)
		testing.expect_value(t, surface.w, 16)
		testing.expect_value(t, surface.h, 24)
		actual: [4]u8
		assert(sdl.ReadSurfacePixel(surface, 0, 0, &actual[0], &actual[1], &actual[2], &actual[3]))
		testing.expect_value(t, actual, expected)
	}
	testing.expect(
		t,
		decode_image(bytes[:8], {path = "/poster.jpg", width = 16, height = 24}) == nil,
	)
}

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
	backdrop := sdl.CreateSurface(640, 360, .RGBA32)
	assert(backdrop != nil)
	defer sdl.DestroySurface(backdrop)

	logo := sdl.CreateSurface(680, 116, .RGBA32)
	assert(logo != nil)
	defer sdl.DestroySurface(logo)
	// An ordinary image at the logical canvas size is not a backdrop.
	publish_image(renderer, {path = "/wide-poster.jpg", width = 1920, height = 1080}, poster)
	for i in 0 ..< 3 {publish_image(renderer, {path = fmt.tprintf("/icon-%d.png", i), width = 64, height = 64}, surface)}
	for i in 0 ..< 63 {
		image_tick += 1
		for &entry in images {entry.used = false}
		for icon in 0 ..< 3 {_ = texture_for(renderer, fmt.tprintf("/icon-%d.png", icon), 64, 64)}
		publish_image(
			renderer,
			{path = fmt.tprintf("/logo-%d.png", i), width = 680, height = 116},
			logo,
		)
		publish_image(
			renderer,
			{path = fmt.tprintf("/poster-%d.jpg", i), width = 450, height = 675},
			poster,
		)
		publish_image(
			renderer,
			{
				path = fmt.tprintf("/backdrop-%d.jpg", i),
				width = 640,
				height = 360,
				backdrop = true,
			},
			backdrop,
		)
		trim_images()
	}
	backdrops: int
	for entry in images {if entry.backdrop {backdrops += 1}}
	testing.expect_value(t, backdrops, 1)

	async_images = true
	image_request_count = 0
	for i in 0 ..< 63 {
		testing.expect(t, texture_for(renderer, fmt.tprintf("/logo-%d.png", i), 680, 116) != nil)
		texture := texture_for(renderer, fmt.tprintf("/poster-%d.jpg", i), 450, 675)
		if !testing.expect(t, texture != nil, "previous posters must remain cached") {return}
	}
	testing.expect(t, texture_for(renderer, "/wide-poster.jpg", 1920, 1080) != nil)
	testing.expect_value(t, image_request_count, 0)
	testing.expect(t, texture_for(renderer, "/backdrop-0.jpg", 640, 360, backdrop = true) == nil)

	// A longer history must still evict old posters rather than grow without a bound.
	async_images = false
	for i in 63 ..< 180 {
		image_tick += 1
		for &entry in images {entry.used = false}
		publish_image(
			renderer,
			{path = fmt.tprintf("/poster-%d.jpg", i), width = 450, height = 675},
			poster,
		)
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

@(test)
local_refresh_returns_the_updated_texture_not_the_last_cache_entry :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-local-artwork-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.caprintf("%s/poster.png", root)
	defer delete(path)
	source := sdl.CreateSurface(4, 4, .RGBA32)
	assert(source != nil)
	defer sdl.DestroySurface(source)
	target := sdl.CreateSurface(4, 4, .RGBA32)
	assert(target != nil)
	defer sdl.DestroySurface(target)
	renderer := sdl.CreateSoftwareRenderer(target)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	catalog.artwork = make(map[string]library.File_Version)
	async_images = false
	defer {clear_images(); delete(catalog.artwork); catalog = {}}
	for version in 0 ..< 2 {
		assert(sdl.ClearSurface(source, version == 0 ? 1 : 0, version == 1 ? 1 : 0, 0, 1))
		stream := sdl.IOFromFile(path, "wb")
		assert(stream != nil)
		assert(sdl.SavePNG_IO(source, stream, true))
		catalog.artwork[string(path)] = {100, i64(version)}
		texture := texture_for(renderer, string(path), 4, 4)
		if !testing.expect(t, texture != nil) {return}
		assert(sdl.RenderTexture(renderer, texture, nil, nil) && sdl.RenderPresent(renderer))
		pixel: [4]u8
		assert(sdl.ReadSurfacePixel(target, 0, 0, &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
		testing.expect_value(
			t,
			pixel,
			version == 0 ? [4]u8{255, 0, 0, 255} : [4]u8{0, 255, 0, 255},
		)
		// Replacing the first entry must not return this unrelated last entry.
		publish_image(renderer, {path = "/other.jpg"}, nil)
	}
}

@(test)
posters_preload_before_scrolling_and_visible_requests_have_priority :: proc(t: ^testing.T) {
	async_images = true
	defer {
		clear_images()
		for item in catalog.items {delete(item.poster_path)}
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		selected = 0; series_index = -1; tab = .Movie; async_images = false; font_scale = 1
	}
	for i in 0 ..< 85 {
		append(
			&catalog.items,
			library.Item {
				kind = i < 63 ? .Movie : .Series,
				poster_path = fmt.aprintf("/poster-%d.jpg", i),
			},
		)
		if i < 63 {append(&visible, i)}
	}
	surface := sdl.CreateSurface(4, 4, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	cases := []struct {
		episodes:      bool,
		scale:         f32,
		width, height: i32,
	}{{false, 1, 220, 330}, {false, 2, 440, 660}, {true, 1, 336, 189}, {true, 2, 672, 378}}
	for sample in cases {
		clear_images()
		series_index, font_scale, selected = sample.episodes ? 0 : -1, sample.scale, 12
		image_request_count = 0
		request_visible_posters(renderer)
		testing.expect_value(
			t,
			image_requests[0],
			Image_Request{path = "/poster-12.jpg", width = sample.width, height = sample.height},
		)
		for i in rail_start() ..< rail_end() {
			testing.expect(
				t,
				image_wanted(
					{path = item_poster(visible[i]), width = sample.width, height = sample.height},
				),
			)
		}
		// Simulate worker batches while the movie tab stays open. Both root
		// tabs must preload before navigation; episode views stay independent.
		for _ in 0 ..< len(catalog.items) {
			image_request_count = 0
			for &entry in images {entry.used = false}
			request_visible_posters(renderer)
			_ = texture_for(renderer, "/fanart.jpg", 1920, 1080, backdrop = true)
			_ = texture_for(renderer, "/clearlogo.png", 680, 116)
			priority, count := image_requests, image_request_count
			prefetch_posters(renderer)
			for i in 0 ..< count {testing.expect_value(t, image_requests[i], priority[i])}
			loaded := 0
			for request in image_requests[:image_request_count] {
				if request.path == "/fanart.jpg" || request.path == "/clearlogo.png" {continue}
				publish_image(renderer, request, surface)
				loaded += 1
			}
			trim_images()
			if loaded == 0 {break}
		}
		image_request_count = 0
		for i in 0 ..< len(visible) {
			testing.expect(t, rail_poster(renderer, i) != nil, item_poster(visible[i]))
		}
		// Jump straight to the far end: no poster read should start on arrival.
		selected = len(visible) - 1
		request_visible_posters(renderer)
		testing.expect_value(t, image_request_count, 0)
		if !sample.episodes {
			handle_key(sdl.K_TAB)
			assert(tab == .Series && len(visible) == 22)
			for i in 0 ..< len(visible) {
				testing.expect(
					t,
					rail_poster(renderer, i) != nil,
					"series posters must be ready before switching tabs",
				)
			}
			testing.expect_value(t, image_request_count, 0)
			handle_key(sdl.K_TAB)
		}
	}
}
