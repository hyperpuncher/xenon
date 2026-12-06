#+test
package browser

import "../cache"
import "../library"
import "core:os"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
display_pixels_preserve_color_alpha_dimensions_and_source_versions :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-pixels-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	store: cache.Store
	defer cache.destroy(&store)
	assert(cache.init(&store, root, "server"))
	source := sdl.CreateSurface(7, 5, .RGBA32)
	assert(source != nil)
	defer sdl.DestroySurface(source)
	assert(sdl.LockSurface(source))
	pixels := (cast([^]u8)source.pixels)[:int(source.pitch) * int(source.h)]
	for y in 0 ..< int(source.h) {
		for x in 0 ..< int(source.w) {
			index := y * int(source.pitch) + x * 4
			pixels[index + 0] = u8(x * 31)
			pixels[index + 1] = u8(y * 47)
			pixels[index + 2] = u8((x + y) * 19)
			pixels[index + 3] = u8(x * 17 + y * 13)
		}
	}
	sdl.UnlockSurface(source)
	rgb := sdl.ConvertSurface(source, .RGB24)
	assert(rgb != nil)
	defer sdl.DestroySurface(rgb)
	cases := []struct {
		path:    string,
		surface: ^sdl.Surface,
	}{{"/poster.jpg", source}, {"/opaque.jpg", rgb}}
	request := Image_Request {
		path    = "/poster.jpg",
		width   = 11,
		height  = 9,
		version = {999, 123},
	}
	for sample in cases {
		next := request
		next.path = sample.path
		assert(write_pixels(&store, next, sample.surface))
	}
	cache.destroy(&store)
	assert(cache.init(&store, root, "server"))
	for sample in cases {
		next := request
		next.path = sample.path
		actual := read_pixels(&store, next)
		if !testing.expect(t, actual != nil, sample.path) {continue}
		defer sdl.DestroySurface(actual)
		testing.expect_value(t, actual.w, sample.surface.w)
		testing.expect_value(t, actual.h, sample.surface.h)
		for y in 0 ..< sample.surface.h {
			for x in 0 ..< sample.surface.w {
				expected, got: [4]u8
				assert(
					sdl.ReadSurfacePixel(
						sample.surface,
						x,
						y,
						&expected[0],
						&expected[1],
						&expected[2],
						&expected[3],
					),
				)
				assert(sdl.ReadSurfacePixel(actual, x, y, &got[0], &got[1], &got[2], &got[3]))
				testing.expect_value(t, got, expected)
			}
		}
	}
	changed := request
	changed.version.modified_ns += 1
	testing.expect(t, read_pixels(&store, changed) == nil)
	changed = request
	changed.width += 1
	testing.expect(t, read_pixels(&store, changed) == nil)

	key := pixels_key(request)
	defer delete(key)
	invalid: [8]u8
	assert(cache.put(&store, key, {999, 123}, invalid[:], replace = true))
	testing.expect(
		t,
		read_pixels(&store, request) == nil,
		"invalid pixel dimensions must not reach the renderer",
	)
	assert(write_pixels(&store, request, source))
	repaired := read_pixels(&store, request)
	testing.expect(t, repaired != nil)
	if repaired != nil {sdl.DestroySurface(repaired)}
}

@(test)
background_refresh_preserves_selection_and_replaces_changed_pixels :: proc(t: ^testing.T) {
	defer {
		catalog = {}
		delete(visible); visible = nil
		selected, series_index, tab, async_images = 0, -1, .Movie, false
	}
	old, fresh: library.Catalog
	old.items = make([dynamic]library.Item)
	fresh.items = make([dynamic]library.Item)
	old.artwork = make(map[string]library.File_Version)
	fresh.artwork = make(map[string]library.File_Version)
	defer {delete(old.items); delete(fresh.items); delete(old.artwork); delete(fresh.artwork)}
	append(
		&old.items,
		library.Item{title = "A", nfo_path = "/a.nfo"},
		library.Item{title = "B", nfo_path = "/b.nfo"},
	)
	append(
		&fresh.items,
		library.Item{title = "New", nfo_path = "/new.nfo"},
		old.items[0],
		old.items[1],
	)
	old.artwork["/poster.jpg"] = {100, 1}
	fresh.artwork["/poster.jpg"] = {100, 2}
	catalog, selected, series_index, tab, async_images = old, 1, -1, .Movie, true
	refresh_items()
	target := sdl.CreateSurface(4, 4, .RGBA32)
	assert(target != nil)
	defer sdl.DestroySurface(target)
	renderer := sdl.CreateSoftwareRenderer(target)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer clear_images()
	red := sdl.CreateSurface(4, 4, .RGBA32)
	green := sdl.CreateSurface(4, 4, .RGBA32)
	assert(red != nil && green != nil)
	defer {sdl.DestroySurface(red); sdl.DestroySurface(green)}
	assert(sdl.ClearSurface(red, 1, 0, 0, 1) && sdl.ClearSurface(green, 0, 1, 0, 1))
	old_request := Image_Request {
		path    = "/poster.jpg",
		width   = 4,
		height  = 4,
		version = {100, 1},
	}
	publish_image(renderer, old_request, red)
	old_texture := texture_for(renderer, "/poster.jpg", 4, 4)
	image_request_count = 1
	replace_catalog(fresh)
	testing.expect_value(t, image_request_count, 0)
	testing.expect_value(t, catalog.items[visible[selected]].nfo_path, "/b.nfo")
	testing.expect(
		t,
		texture_for(renderer, "/poster.jpg", 4, 4) == old_texture,
		"retain the old image until its replacement is ready",
	)
	new_request := Image_Request {
		path    = "/poster.jpg",
		width   = 4,
		height  = 4,
		version = {100, 2},
	}
	testing.expect(t, image_wanted(new_request))
	publish_image(renderer, new_request, green)
	texture := texture_for(renderer, "/poster.jpg", 4, 4)
	assert(sdl.RenderTexture(renderer, texture, nil, nil) && sdl.RenderPresent(renderer))
	pixel: [4]u8
	assert(sdl.ReadSurfacePixel(target, 0, 0, &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
	testing.expect_value(t, pixel, [4]u8{0, 255, 0, 255})
	catalog.artwork["/poster.jpg"] = {100, 3}
	failed_request := new_request
	failed_request.version.modified_ns = 3
	publish_image(renderer, failed_request, nil)
	image_request_count = 0
	testing.expect(
		t,
		texture_for(renderer, "/poster.jpg", 4, 4) == texture,
		"a failed refresh must not blank the last good image",
	)
	testing.expect_value(t, image_request_count, 0)
}
