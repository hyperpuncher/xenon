package browser

import "../library"
import "core:fmt"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"
import img "vendor:sdl3/image"

Image_Request :: struct {
	path:          string,
	width, height: i32,
	version:       library.File_Version,
	backdrop:      bool,
}
MAX_IMAGE_REQUESTS :: 24
TEXTURE_BUDGET :: 128 * 1024 * 1024
Cached_Image :: struct {
	using request: Image_Request,
	texture:       ^sdl.Texture,
	used:          bool,
	stamp:         u64,
}
images: [dynamic]Cached_Image
image_tick: u64
image_requests: [MAX_IMAGE_REQUESTS]Image_Request
image_request_count: int
async_images: bool
hero_fade: ^sdl.Texture

clear_images :: proc() {
	for entry in images {if entry.texture != nil {sdl.DestroyTexture(entry.texture)}; delete(entry.path)}
	delete(images); images = nil
	if hero_fade != nil {sdl.DestroyTexture(hero_fade); hero_fade = nil}
	if player_fade_texture !=
	   nil {sdl.DestroyTexture(player_fade_texture); player_fade_texture = nil}
	image_request_count = 0
	spinner_texture, spinner_visible = nil, false
}

image_wanted :: proc(request: Image_Request) -> bool {
	for want in image_requests[:image_request_count] {if want == request {return true}}
	return false
}

publish_image :: proc(
	renderer: ^sdl.Renderer,
	request: Image_Request,
	surface: ^sdl.Surface,
) -> ^sdl.Texture {
	texture: ^sdl.Texture
	if surface != nil {
		start := sdl.GetTicks()
		texture = sdl.CreateTextureFromSurface(renderer, surface)
		if texture != nil {_ = sdl.SetTextureBlendMode(texture, sdl.BLENDMODE_BLEND)}
		if async_images && strings.has_prefix(request.path, "/") {
			fmt.printf(
				"artwork upload_ms=%d at_ms=%d size=%dx%d path=%s\n",
				sdl.GetTicks() - start,
				sdl.GetTicks(),
				surface.w,
				surface.h,
				request.path,
			)
		}
	}
	for &entry in images {
		if entry.path != request.path ||
		   entry.width != request.width ||
		   entry.height != request.height {continue}
		entry.version, entry.backdrop, entry.used, entry.stamp =
			request.version, request.backdrop, true, image_tick
		// Keep the last good pixels if the new source cannot be decoded or uploaded.
		if texture == nil && entry.texture != nil {return entry.texture}
		if entry.texture != nil {sdl.DestroyTexture(entry.texture)}
		entry.texture = texture
		return texture
	}
	owned := request
	owned.path = strings.clone(request.path)
	append(&images, Cached_Image{owned, texture, true, image_tick})
	return texture
}

trim_images :: proc() {
	bytes: i64
	for entry in images {if entry.texture != nil {bytes += i64(entry.texture.w) * i64(entry.texture.h) * 4}}
	for {
		over_budget := bytes > TEXTURE_BUDGET || len(images) > 256
		oldest := -1
		for entry, i in images {
			if entry.used {continue}
			// Only the displayed backdrop (including its loading fallback) is retained.
			if entry.backdrop {oldest = i; break}
			if over_budget && (oldest < 0 || entry.stamp < images[oldest].stamp) {oldest = i}
		}
		if oldest < 0 {break}
		entry := images[oldest]
		if entry.texture == spinner_texture {spinner_texture = nil}
		if entry.texture !=
		   nil {bytes -= i64(entry.texture.w) * i64(entry.texture.h) * 4; sdl.DestroyTexture(entry.texture)}
		delete(entry.path); unordered_remove(&images, oldest)
	}
}

texture_for :: proc(
	renderer: ^sdl.Renderer,
	path: string,
	width: i32 = 450,
	height: i32 = 675,
	backdrop: bool = false,
) -> ^sdl.Texture {
	if path == "" {return nil}
	request := Image_Request{path, width, height, catalog.artwork[path], backdrop}
	previous := -1
	for &entry, index in images {
		if entry.path != path || entry.width != width || entry.height != height {continue}
		if entry.version == request.version {
			entry.used, entry.stamp = true, image_tick
			return entry.texture
		}
		if entry.texture != nil {previous = index}
	}
	if async_images && path[0] == '/' {
		if !image_wanted(request) && image_request_count < MAX_IMAGE_REQUESTS {
			image_requests[image_request_count] = request
			image_request_count += 1
		}
		// Keep the old pixels visible while a changed source version loads.
		if previous >= 0 {
			images[previous].used, images[previous].stamp = true, image_tick
			return images[previous].texture
		}
		return nil
	}
	name := strings.clone_to_cstring(path)
	defer delete(name)
	surface: ^sdl.Surface
	if strings.has_suffix(path, ".svg") {
		io: ^sdl.IOStream
		if data := embedded_icon(path); len(data) > 0 {
			io = sdl.IOFromConstMem(raw_data(data), uint(len(data)))
		} else {
			io = sdl.IOFromFile(name, "rb")
		}
		if io != nil {surface = img.LoadSizedSVG_IO(io, width, height); _ = sdl.CloseIO(io)}
		surface = prepare_image(surface, request)
	} else {
		data, err := os.read_entire_file(path, context.allocator)
		if err == nil {surface = decode_image(data, request)}
		delete(data)
	}
	defer if surface != nil {sdl.DestroySurface(surface)}
	if surface == nil {fmt.eprintln("image:", path, sdl.GetError())}
	return publish_image(renderer, request, surface)
}

// This runs on the worker for remote artwork. Only texture upload uses the UI.
decode_image :: proc(data: []u8, request: Image_Request) -> ^sdl.Surface {
	if len(data) == 0 || request.width <= 0 || request.height <= 0 {return nil}
	surface: ^sdl.Surface
	if len(data) >= 2 && data[0] == 0xff && data[1] == 0xd8 {
		surface = decode_jpeg(data, request)
	} else {
		io := sdl.IOFromConstMem(raw_data(data), uint(len(data)))
		if io == nil {return nil}
		if strings.has_prefix(string(data), "\x89PNG\r\n\x1a\n") {
			surface = sdl.LoadPNG_IO(io, true)
		} else {surface = img.Load_IO(io, true)}
	}
	return prepare_image(surface, request)
}

prepare_image :: proc(surface: ^sdl.Surface, request: Image_Request) -> ^sdl.Surface {
	surface := surface
	if surface == nil {return nil}
	if strings.has_suffix(request.path, "clearlogo.png") {surface = trim_logo(surface)}
	if surface == nil {return nil}
	scale := min(
		1.0,
		min(f32(request.width) / f32(surface.w), f32(request.height) / f32(surface.h)),
	)
	if scale < 1 {
		next := sdl.ScaleSurface(
			surface,
			max(1, i32(f32(surface.w) * scale)),
			max(1, i32(f32(surface.h) * scale)),
			.LINEAR,
		)
		sdl.DestroySurface(surface)
		surface = next
	}
	return surface
}

// Crop transparent padding, not artwork pixels. RGBA32 fixes the byte order.
trim_logo :: proc(source: ^sdl.Surface) -> ^sdl.Surface {
	rgba := sdl.ConvertSurface(source, .RGBA32)
	if rgba == nil {return source}
	defer sdl.DestroySurface(rgba)
	if !sdl.LockSurface(rgba) {return source}
	left, top, right, bottom := rgba.w, rgba.h, i32(-1), i32(-1)
	pixels := cast([^]u8)rgba.pixels
	for y in 0 ..< rgba.h {
		for x in 0 ..< rgba.w {
			if pixels[int(y) * int(rgba.pitch) + int(x) * 4 + 3] == 0 {continue}
			left, top = min(left, x), min(top, y)
			right, bottom = max(right, x), max(bottom, y)
		}
	}
	sdl.UnlockSurface(rgba)
	if right < left {sdl.DestroySurface(source); return nil}
	if left == 0 && top == 0 && right == source.w - 1 && bottom == source.h - 1 {return source}
	bounds := sdl.Rect{left, top, right - left + 1, bottom - top + 1}
	cropped := sdl.CreateSurface(bounds.w, bounds.h, .RGBA32)
	if cropped == nil {return source}
	_ = sdl.SetSurfaceBlendMode(rgba, sdl.BLENDMODE_NONE)
	if !sdl.BlitSurface(rgba, &bounds, cropped, nil) {sdl.DestroySurface(cropped); return source}
	sdl.DestroySurface(source)
	return cropped
}
