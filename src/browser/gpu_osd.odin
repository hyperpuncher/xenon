package browser

import clay "../../vendor/clay"
import "core:math"
import "core:strings"
import sdl "vendor:sdl3"
import img "vendor:sdl3/image"
import ttf "vendor:sdl3/ttf"

GPU_OSD_MAX_ASSETS :: 255
GPU_OSD_MAX_ITEMS :: 128

// Matches the mpv_xenon_set_overlay_cb hook in slate's patched libmpv.
GPU_OSD_Item :: struct {
	box:    sdl.FRect,
	radius: f32,
	angle:  f32,
	color:  [4]f32,
	asset:  i32,
}

GPU_OSD_Asset :: struct {
	key:       string,
	font:      ^ttf.Font,
	surface:   ^sdl.Surface,
	gen:       u32,
	last_used: u64,
	dirty:     bool,
}

GPU_OSD_State :: struct {
	items:       [dynamic]GPU_OSD_Item,
	assets:      [GPU_OSD_MAX_ASSETS]GPU_OSD_Asset,
	asset_count: int,
	frame:       u64,
	is_pq:       bool,
}

gpu_osd_destroy :: proc(state: ^GPU_OSD_State) {
	for &a in state.assets[:state.asset_count] {
		delete(a.key)
		if a.surface != nil {sdl.DestroySurface(a.surface)}
	}
	delete(state.items)
	state^ = {}
}

// Convert sRGB channel [0, 1] to ST 2084 PQ at ITU-R BT.2408 203-nit SDR white.
gpu_osd_srgb_to_pq :: proc(v: f32) -> f32 {
	if v <= 0 {return 0}
	c := min(v, 1)
	lin := c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4)
	y := f64(lin) * (203.0 / 10000.0)
	m1 :: 2610.0 / 16384.0
	m2 :: 2523.0 / 32.0
	c1 :: 3424.0 / 4096.0
	c2 :: 2413.0 / 128.0
	c3 :: 2392.0 / 128.0
	ym := math.pow(y, m1)
	return f32(math.pow((c1 + c2 * ym) / (1.0 + c3 * ym), m2))
}

@(private)
gpu_osd_encode_color :: proc(state: ^GPU_OSD_State, color: clay.Color) -> [4]f32 {
	out := [4]f32{color[0] / 255, color[1] / 255, color[2] / 255, color[3] / 255}
	if state.is_pq {
		out[0] = gpu_osd_srgb_to_pq(out[0])
		out[1] = gpu_osd_srgb_to_pq(out[1])
		out[2] = gpu_osd_srgb_to_pq(out[2])
	}
	return out
}

@(private)
gpu_osd_asset :: proc(state: ^GPU_OSD_State, font: ^ttf.Font, key: string) -> i32 {
	for &a, i in state.assets[:state.asset_count] {
		if a.font == font && a.key == key {
			a.last_used = state.frame
			return i32(i + 1)
		}
	}
	slot := -1
	if state.asset_count < GPU_OSD_MAX_ASSETS {
		slot = state.asset_count
		state.asset_count += 1
	} else {
		oldest := max(u64)
		for a, i in state.assets {
			if a.last_used < state.frame && a.last_used < oldest {
				oldest = a.last_used
				slot = i
			}
		}
		if slot < 0 {return 0}
	}
	source: ^sdl.Surface
	if font != nil {
		source = ttf.RenderText_Blended(font, raw_data(key), len(key), {255, 255, 255, 255})
	} else {
		io := sdl.IOFromConstMem(raw_data(key), uint(len(key)))
		if io == nil {return 0}
		defer sdl.CloseIO(io)
		source = img.LoadSizedSVG_IO(io, 96, 96)
	}
	if source == nil {return 0}
	defer sdl.DestroySurface(source)
	rgba := sdl.ConvertSurface(source, .RGBA32)
	if rgba == nil {return 0}
	if rgba.pitch != rgba.w * 4 {
		sdl.DestroySurface(rgba)
		return 0
	}
	a := &state.assets[slot]
	delete(a.key)
	if a.surface != nil {sdl.DestroySurface(a.surface)}
	a.key = strings.clone(key)
	a.font = font
	a.surface = rgba
	a.gen += 1
	a.last_used = state.frame
	a.dirty = true
	return i32(slot + 1)
}

gpu_osd_build :: proc(state: ^GPU_OSD_State, renderer: ^sdl.Renderer, view: Player_View) -> bool {
	defer free_all(context.temp_allocator)
	clear(&state.items)
	if !view.visible && !view.loading {return true}
	if !update_text_scale(renderer) {return false}
	state.frame += 1

	if view.visible {
		append(
			&state.items,
			GPU_OSD_Item {
				box = presentation_pixels(
					{0, 1080 - PLAYER_FADE_HEIGHT, 1920, PLAYER_FADE_HEIGHT},
				),
				radius = -2,
				color = {0, 0, 0, PLAYER_FADE_ALPHA / 255.0},
			},
		)
	}

	commands := player_layout(renderer, view)
	clips: [dynamic]i32
	defer delete(clips)
	append(&clips, 1920)

	for i in 0 ..< commands.length {
		if len(state.items) >= GPU_OSD_MAX_ITEMS {break}
		cmd := clay.RenderCommandArray_Get(&commands, i)
		b := cmd.boundingBox
		item := GPU_OSD_Item {
			box = presentation_pixels({b.x, b.y, b.width, b.height}),
		}
		color: clay.Color
		#partial switch cmd.commandType {
		case .Rectangle:
			data := cmd.renderData.rectangle
			if data.backgroundColor[3] <= 0 {continue}
			item.radius = data.cornerRadius.topLeft * font_scale
			color = data.backgroundColor
		case .Text:
			data := cmd.renderData.text
			font := fonts[data.fontId]
			raw := string(data.stringContents.chars[:data.stringContents.length])
			display, owned := fit_clipped_text(
				font,
				raw,
				b.width,
				clips[len(clips) - 1] - i32(b.x),
			)
			defer if owned {delete(display)}
			if display == "" {continue}
			item.asset = gpu_osd_asset(state, font, display)
			if item.asset == 0 {return false}
			tex := state.assets[item.asset - 1].surface
			origin := text_pixel_origin(b.x, b.y)
			item.box = {origin.x, origin.y, f32(tex.w), f32(tex.h)}
			color = data.textColor
		case .Image:
			texture := cast(^sdl.Texture)cmd.renderData.image.imageData
			if texture == nil {continue}
			found := false
			for tex, icon in icon_textures {
				if tex == texture {
					item.asset = gpu_osd_asset(state, nil, ICON_DATA[icon])
					found = true
					break
				}
			}
			if !found || item.asset == 0 {return false}
			if texture == spinner_texture {
				item.angle = f32(sdl.GetTicks() % 1000) * (2 * math.PI / 1000.0)
			}
			r, g, bl: u8
			if !sdl.GetTextureColorMod(texture, &r, &g, &bl) {return false}
			color = {f32(r), f32(g), f32(bl), 255}
		case .ScissorStart:
			append(&clips, min(clips[len(clips) - 1], i32(b.x + b.width)))
			continue
		case .ScissorEnd:
			if len(clips) > 1 {resize(&clips, len(clips) - 1)}
			continue
		case:
			continue
		}
		item.color = gpu_osd_encode_color(state, color)
		append(&state.items, item)
	}
	return true
}
