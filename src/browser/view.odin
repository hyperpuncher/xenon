package browser

import clay "../../vendor/clay"
import "../library"
import "base:runtime"
import "core:c"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

GEIST_TTF :: #load("../../app/fonts/Geist.ttf")

FONT_SIZES := [3]u16{26, 32, 76}
fonts: [3]^ttf.Font
text_engine: ^ttf.TextEngine

open_font :: proc(style: int) -> ^ttf.Font {
	size := f32(FONT_SIZES[style]) * font_scale
	io := sdl.IOFromConstMem(raw_data(GEIST_TTF), len(GEIST_TTF))
	if io == nil {return nil}
	if style != 2 {return ttf.OpenFontIO(io, true, size)}
	properties := sdl.CreateProperties()
	if properties == 0 {_ = sdl.CloseIO(io); return nil}
	defer sdl.DestroyProperties(properties)
	// Geist's sixth named instance is SemiBold (600).
	if !sdl.SetPointerProperty(properties, ttf.PROP_FONT_CREATE_IOSTREAM_POINTER, io) ||
	   !sdl.SetBooleanProperty(
			   properties,
			   ttf.PROP_FONT_CREATE_IOSTREAM_AUTOCLOSE_BOOLEAN,
			   true,
		   ) ||
	   !sdl.SetFloatProperty(properties, ttf.PROP_FONT_CREATE_SIZE_FLOAT, size) ||
	   !sdl.SetNumberProperty(properties, ttf.PROP_FONT_CREATE_FACE_NUMBER, 6 << 16) {
		_ = sdl.CloseIO(io)
		return nil
	}
	return ttf.OpenFontWithProperties(properties)
}
TEXT :: clay.Color{236, 236, 236, 255}
MUTED :: clay.Color{170, 170, 170, 255}
SURFACE :: clay.Color{24, 24, 24, 255}
FOCUS :: clay.Color{64, 64, 64, 168}

layout_error :: proc "c" (error: clay.ErrorData) {
	context = runtime.default_context()
	fmt.eprintln("layout:", string(error.errorText.chars[:error.errorText.length]))
	layout_failed = true
}

measure_text :: proc "c" (
	text: clay.StringSlice,
	config: ^clay.TextElementConfig,
	_: rawptr,
) -> clay.Dimensions {
	context = runtime.default_context()
	width, height: c.int
	if !ttf.GetStringSize(
		fonts[config.fontId],
		text.chars,
		c.size_t(text.length),
		&width,
		&height,
	) {return {}}
	return {f32(width) / font_scale, f32(height) / font_scale}
}

label :: proc(
	text: string,
	style: int = 0,
	color: clay.Color = TEXT,
	wrap: clay.TextWrapMode = .Words,
) {
	clay.Text(
		text,
		{fontId = u16(style), fontSize = FONT_SIZES[style], textColor = color, wrapMode = wrap},
	)
}

art :: proc(texture: ^sdl.Texture, width, height: f32, radius: f32 = 0) {
	if clay.UI()(
	{
		layout = {sizing = {clay.SizingFixed(width), clay.SizingFixed(height)}},
		backgroundColor = texture == nil ? SURFACE : clay.Color{},
		image = {imageData = rawptr(texture)},
		cornerRadius = clay.CornerRadiusAll(radius),
	},
	) {}
}

item_poster :: proc(index: int) -> string {
	item := catalog.items[index]
	if item.poster_path != "" {return item.poster_path}
	if series_index >= 0 {return catalog.items[series_index].poster_path}
	return ""
}

hero_art :: proc(item: library.Item) -> library.Item {
	if item.kind == .Episode && series_index >= 0 {return catalog.items[series_index]}
	return item
}

selected_item :: proc() -> (library.Item, bool) {
	if len(visible) > 0 {return catalog.items[visible[selected]], true}
	if series_index >= 0 && series_index < len(catalog.items) {
		return catalog.items[series_index], true
	}
	return {}, false
}

// Center the visible uppercase glyphs, not the font's ascender/descender box.
quality_badge :: proc(value: string) {
	width: c.int
	if !ttf.GetStringSize(fonts[0], raw_data(value), c.size_t(len(value)), &width, nil) {return}
	lower, upper: c.int
	for r in value {
		min_y, max_y: c.int
		if ttf.GetGlyphMetrics(fonts[0], u32(r), nil, nil, &min_y, &max_y, nil) {
			lower = min(lower, min_y)
			upper = max(upper, max_y)
		}
	}
	lower = c.int(math.round(f32(lower) / font_scale))
	upper = c.int(math.round(f32(upper) / font_scale))
	ascent := c.int(math.round(f32(ttf.GetFontAscent(fonts[0])) / font_scale))
	top := max(0, (38 - (upper - lower)) / 2 - (ascent - upper))
	if clay.UI()(
	{
		layout = {
			sizing = {clay.SizingFixed(f32(width) / font_scale + 16), clay.SizingFixed(38)},
			padding = {8, 8, u16(top), 0},
		},
		backgroundColor = TEXT,
		cornerRadius = clay.CornerRadiusAll(4),
	},
	) {label(value, 0, {16, 16, 16, 255}, .None)}
}

rail_start :: proc() -> int {return max(0, selected - 1)}

poster_pixels :: proc() -> (width, height: i32) {
	w, h := card_size()
	return max(
		1,
		i32(math.ceil((w - 12) * font_scale)),
	), max(1, i32(math.ceil((h - 12) * font_scale)))
}

backdrop_pixels :: proc() -> (width, height: i32) {
	return max(1, i32(math.ceil(1920 * font_scale))), max(1, i32(math.ceil(1080 * font_scale)))
}

rail_poster :: proc(renderer: ^sdl.Renderer, index: int) -> ^sdl.Texture {
	width, height := poster_pixels()
	return texture_for(renderer, item_poster(visible[index]), width, height)
}

request_visible_posters :: proc(renderer: ^sdl.Renderer) {
	if !async_images || detail || len(visible) == 0 {return}
	// The selected poster and visible rail must precede backgrounds and logos.
	_ = rail_poster(renderer, selected)
	for index in rail_start() ..< rail_end() {_ = rail_poster(renderer, index)}
}

prefetch_posters :: proc(renderer: ^sdl.Renderer) {
	if !async_images || detail || len(visible) == 0 {return}
	width, height := poster_pixels()
	// Reserve native-size backdrop pixels plus space for the logo and icons.
	backdrop_w, backdrop_h := backdrop_pixels()
	reserve := i64(backdrop_w) * i64(backdrop_h) * 4 + 2 * 1024 * 1024
	capacity := min(240, int(max(0, TEXTURE_BUDGET - reserve) / (i64(width) * i64(height) * 4)))
	start, end := rail_start(), rail_end()
	capacity = max(capacity, end - start)
	first := clamp(start - capacity / 4, 0, max(0, len(visible) - capacity))
	last := min(len(visible), first + capacity)
	// Fill the bounded window in batches. Touch cached posters even when the
	// request batch is full, so trimming cannot evict the window we are loading.
	for offset in 0 ..< max(last - end, start - first) {
		if end + offset < last {_ = rail_poster(renderer, end + offset)}
		if start - offset > first {_ = rail_poster(renderer, start - offset - 1)}
	}
	if series_index >= 0 {return}
	// Use spare space for the other root tab before the user switches to it.
	remaining := capacity - (last - first)
	for item in catalog.items {
		if remaining <= 0 {break}
		if item.kind == tab || item.kind == .Episode || item.poster_path == "" {continue}
		_ = texture_for(renderer, item.poster_path, width, height)
		remaining -= 1
	}
}

layout :: proc(renderer: ^sdl.Renderer) {
	if clay.UI(clay.ID("root"))(
	{
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingGrow()},
			padding = {72, 72, 32, 32},
			childGap = 20,
			layoutDirection = .TopToBottom,
		},
	},
	) {
		if clay.UI()(
		{
			layout = {
				sizing = {clay.SizingGrow(), clay.SizingFixed(72)},
				childGap = 8,
				childAlignment = {y = .Center},
			},
		},
		) {
			for kind in ([]library.Kind{.Movie, .Series}) {
				focused := tab == kind
				hovered := clay.PointerOver(clay.ID("tab", u32(kind)))
				icon := kind == .Movie ? Icon.Film : .Tv
				texture := icon_texture(renderer, icon)
				if texture != nil {
					color := focused || hovered ? TEXT : MUTED
					_ = sdl.SetTextureColorMod(texture, u8(color[0]), u8(color[1]), u8(color[2]))
				}
				if clay.UI(clay.ID("tab", u32(kind)))(
				{
					layout = {
						sizing = {clay.SizingFixed(72), clay.SizingFixed(72)},
						padding = clay.PaddingAll(3),
					},
					backgroundColor = focused && focus == .Tabs && !hovered ? TEXT : clay.Color{},
					cornerRadius = clay.CornerRadiusAll(22),
				},
				) {
					if clay.UI()(
					{
						layout = {
							sizing = {clay.SizingGrow(), clay.SizingGrow()},
							childAlignment = {x = .Center, y = .Center},
						},
						backgroundColor = button_background(
							focused,
							hovered,
							pressed(clay.ID("tab", u32(kind))),
						),
						cornerRadius = clay.CornerRadiusAll(19),
					},
					) {art(texture, 42, 42)}
				}
			}
			if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}}) {}
			icon_button(renderer, clay.ID("settings-button"), .Settings, focus == .Settings)
		}
		item, has_item := selected_item()
		if !has_item {
			if current_view_loading() {
				centered_spinner(renderer)
			} else {
				label(notice != "" ? notice : "no items in this view", 1, MUTED)
			}
			return
		}
		artwork := hero_art(item)
		if clay.UI(clay.ID("hero"))(
		{layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}, padding = {0, 0, 16, 0}}},
		) {
			if clay.UI()(
			{
				layout = {
					sizing = {clay.SizingFixed(860), clay.SizingGrow()},
					layoutDirection = .TopToBottom,
					childGap = 20,
				},
			},
			) {
				logo := texture_for(renderer, artwork.logo_path, 680, 116)
				if clay.UI()(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFixed(116)},
						childAlignment = {y = .Center},
					},
					clip = {horizontal = true, vertical = true},
				},
				) {
					if logo !=
					   nil {art(logo, f32(logo.w), f32(logo.h))} else {label(artwork.title, 2)}
				}
				if clay.UI()(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFixed(38)},
						childGap = 12,
						childAlignment = {y = .Center},
					},
				},
				) {
					first := true
					year := series_index >= 0 && len(visible) > 0 ? season_year() : item.year
					for value, i in ([]string{item.quality, item.hdr != "" ? "HDR" : "", rating_label(item), year, runtime_label(item.runtime)}) {
						if value == "" {continue}
						if !first {label("•", 0, MUTED)}
						first = false
						if i <
						   2 {quality_badge(value)} else if i == 2 {rating(renderer, value)} else {label(value, 0, MUTED, .None)}
					}
				}
				if clay.UI()(
				{
					layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(156)}},
					clip = {vertical = true},
				},
				) {label(plot_excerpt(item.plot), 1)}
			}
		}
		if len(visible) == 0 {
			if !episodes_loading {
				label(notice != "" ? notice : "no items in this view", 1, MUTED)
			}
			return
		}
		if detail {
			label("playback is not available in the desktop preview", 1, MUTED)
			if notice != "" {label(notice, 0, MUTED)}
			return
		}
		if notice != "" {label(notice, 0, MUTED)}
		if clay.UI(clay.ID("library-summary"))(
		{
			layout = {
				sizing = {clay.SizingGrow(), clay.SizingFixed(series_index < 0 ? 64 : 42)},
				childGap = 24,
				childAlignment = {y = .Center},
			},
		},
		) {
			if series_index >= 0 {
				season_tabs()
				label(count_label(), 0, MUTED)
			} else {
				icon_button(
					renderer,
					clay.ID("sort-button"),
					SORT_ICONS[preferences.sort],
					focus == .Sort,
				)
				label(count_label(), 1, MUTED)
			}
		}
		card_w, card_h := card_size()
		rail_h := card_h + 18 + (series_index >= 0 ? 80 : 0)
		if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(rail_h)}}}) {
			if clay.UI(clay.ID("rail"))(
			{
				layout = {
					sizing = {clay.SizingFixed(1920), clay.SizingFixed(rail_h)},
					padding = {72, 0, 0, 0},
					childGap = 20,
				},
				floating = {attachTo = .Parent, offset = {-72, 0}},
				clip = {
					horizontal = true,
					vertical = true,
					childOffset = {selected > 0 ? -(card_w - 32) : 0, 0},
				},
			},
			) {
				start := rail_start()
				for i in start ..< rail_end() {
					if clay.UI(clay.ID("card", u32(i)))(
					{
						layout = {
							sizing = {clay.SizingFixed(card_w), clay.SizingFit()},
							layoutDirection = .TopToBottom,
							childGap = 8,
						},
					},
					) {
						texture := rail_poster(renderer, i)
						image_w, image_h := card_w - 12, card_h - 12
						if texture != nil {
							scale := min(image_w / f32(texture.w), image_h / f32(texture.h))
							image_w, image_h = f32(texture.w) * scale, f32(texture.h) * scale
						}
						if clay.UI(clay.ID("card-art", u32(i)))(
						{
							layout = {
								sizing = {clay.SizingFixed(card_w), clay.SizingFixed(card_h)},
								childAlignment = {x = .Center, y = .Center},
							},
						},
						) {
							frame_color :=
								i == selected && focus == .Grid ? TEXT : (clay.PointerOver(clay.ID("card", u32(i))) ? MUTED : clay.Color{})
							// Fit the frame to the image, not to its letterboxed slot.
							if clay.UI(clay.ID("card-frame", u32(i)))(
							{
								layout = {padding = clay.PaddingAll(6)},
								backgroundColor = frame_color,
								cornerRadius = clay.CornerRadiusAll(22),
							},
							) {
								art(texture, image_w, image_h, 16)
								if texture == nil {
									path := item_poster(visible[i])
									width, height := poster_pixels()
									if image_wanted(
										{path, width, height, catalog.artwork[path], false},
									) {
										centered_spinner(renderer)
									}
								}
								card_progress_badge(
									renderer,
									i,
									catalog.items[visible[i]],
									frame_color,
								)
							}
						}
						if series_index >= 0 {
							episode := catalog.items[visible[i]]
							if clay.UI(clay.ID("episode-caption", u32(i)))(
							{
								layout = {
									sizing = {clay.SizingGrow(), clay.SizingFixed(72)},
									padding = {6, 6, 0, 0},
									layoutDirection = .TopToBottom,
								},
								clip = {horizontal = true},
							},
							) {
								label(
									fmt.tprintf("S%02d E%02d", episode.season, episode.episode),
									0,
									MUTED,
									.None,
								)
								label(episode.title, 0, i == selected ? TEXT : MUTED, .None)
							}
						}
					}
				}
			}
		}
	}
}

hero_visibility :: proc(u, v: f32) -> f32 {
	t := clamp((u * 128 - 24) / 90, 0, 1)
	left := 0.82 * (1 - t * t * (3 - 2 * t))
	bottom := clamp((v * 128 - 38) / 76, 0, 1)
	return (1 - left) * (1 - bottom * bottom)
}

// Bake the dark overlay once. Only a small texture is stretched across the artwork.
open_hero_fade :: proc(renderer: ^sdl.Renderer) -> bool {
	if hero_fade != nil {return true}
	pixels: [128 * 128][4]u8
	for y in 0 ..< 128 {
		for x in 0 ..< 128 {
			pixels[y * 128 + x] = {
				0,
				0,
				0,
				u8((1 - hero_visibility(f32(x) / 128, f32(y) / 128)) * 255),
			}
		}
	}
	hero_fade = sdl.CreateTexture(renderer, .RGBA32, .STATIC, 128, 128)
	return(
		hero_fade != nil &&
		sdl.UpdateTexture(hero_fade, nil, raw_data(pixels[:]), 128 * 4) &&
		sdl.SetTextureBlendMode(hero_fade, sdl.BLENDMODE_BLEND) \
	)
}

hero_texture: ^sdl.Texture
hero_uv: sdl.FRect

render_hero :: proc(renderer: ^sdl.Renderer) -> bool {
	hero_texture, hero_uv = nil, {}
	selected_entry, ok := selected_item()
	if !ok {return true}
	item := hero_art(selected_entry)
	width, height := backdrop_pixels()
	texture := texture_for(renderer, item.fanart_path, width, height, backdrop = true)
	if texture == nil &&
	   async_images &&
	   image_wanted({item.fanart_path, width, height, catalog.artwork[item.fanart_path], true}) {
		// Keep only the previous backdrop while the new selection loads.
		best := -1
		for entry, i in images {
			if entry.backdrop &&
			   entry.texture != nil &&
			   (best < 0 || entry.stamp > images[best].stamp) {best = i}
		}
		if best >=
		   0 {texture = images[best].texture; images[best].used = true; images[best].stamp = image_tick}
	}
	if texture == nil {return true}
	w, h: f32
	if !sdl.GetTextureSize(texture, &w, &h) {return false}
	dest := sdl.FRect{0, 0, 1920, 1080}
	scale := max(dest.w / w, dest.h / h)
	source := sdl.FRect {
		(w - dest.w / scale) / 2,
		(h - dest.h / scale) / 2,
		dest.w / scale,
		dest.h / scale,
	}
	hero_texture = texture
	hero_uv = {source.x / w, source.y / h, source.w / w, source.h / h}
	return(
		sdl.RenderTexture(renderer, texture, &source, &dest) &&
		open_hero_fade(renderer) &&
		sdl.RenderTexture(renderer, hero_fade, nil, &dest) \
	)
}

draw :: proc(renderer: ^sdl.Renderer) -> bool {
	if !update_text_scale(renderer) {return false}
	image_tick += 1
	image_request_count, spinner_visible = 0, false
	for &entry in images {entry.used = false}
	defer {trim_images(); free_all(context.temp_allocator)}
	request_visible_posters(renderer)
	if !sdl.SetRenderDrawBlendMode(renderer, sdl.BLENDMODE_BLEND) ||
	   !sdl.SetRenderDrawColor(renderer, 0, 0, 0, 255) ||
	   !sdl.RenderClear(renderer) ||
	   !render_hero(renderer) {return false}
	clay.BeginLayout()
	layout(renderer)
	resume_dialog()
	settings_dialog(renderer)
	prefetch_posters(renderer)
	return render_commands(renderer, clay.EndLayout(0))
}

// Font scale and Clay measurements must be updated before layout.
render_commands :: proc(
	renderer: ^sdl.Renderer,
	input: clay.ClayArray(clay.RenderCommand),
) -> bool {
	if layout_failed {return false}
	commands := input
	clips: [dynamic]sdl.Rect
	defer delete(clips)
	defer sdl.SetRenderClipRect(renderer, nil)
	append(&clips, sdl.Rect{0, 0, 1920, 1080})
	for i in 0 ..< commands.length {
		cmd := clay.RenderCommandArray_Get(&commands, i)
		box := cmd.boundingBox
		rect := sdl.FRect{box.x, box.y, box.width, box.height}
		#partial switch cmd.commandType {
		case .Rectangle:
			data := cmd.renderData.rectangle
			color := data.backgroundColor
			if data.cornerRadius != (clay.CornerRadius{}) {
				if !rounded_shape(renderer, rect, data.cornerRadius, color) {return false}
				continue
			}
			if !sdl.SetRenderDrawColor(
				   renderer,
				   u8(color[0]),
				   u8(color[1]),
				   u8(color[2]),
				   u8(color[3]),
			   ) ||
			   !sdl.RenderFillRect(renderer, &rect) {return false}
		case .Image:
			texture := cast(^sdl.Texture)cmd.renderData.image.imageData
			if texture == nil {continue}
			w, h: f32
			if !sdl.GetTextureSize(texture, &w, &h) {return false}
			scale := min(rect.w / w, rect.h / h)
			dest := sdl.FRect {
				rect.x + (rect.w - w * scale) / 2,
				rect.y + (rect.h - h * scale) / 2,
				w * scale,
				h * scale,
			}
			corners := cmd.renderData.image.cornerRadius
			if corners != (clay.CornerRadius{}) {
				if !rounded_shape(
					renderer,
					dest,
					corners,
					{255, 255, 255, 255},
					texture,
				) {return false}
			} else if texture == spinner_texture {
				if !sdl.RenderTextureRotated(
					renderer,
					texture,
					nil,
					&dest,
					f64(sdl.GetTicks() % 1000) * 0.36,
					nil,
					.NONE,
				) {return false}
			} else if !sdl.RenderTexture(renderer, texture, nil, &dest) {return false}
		case .Text:
			data := cmd.renderData.text
			font := fonts[data.fontId]
			clip := clips[len(clips) - 1]
			raw := string(data.stringContents.chars[:data.stringContents.length])
			display, owned := fit_clipped_text(font, raw, rect.w, clip.x + clip.w - i32(rect.x))
			defer if owned {delete(display)}
			if display == "" {continue}
			text := retained_text(font, display)
			if text == nil {return false}
			color := data.textColor
			ok :=
				ttf.SetTextColor(text, u8(color[0]), u8(color[1]), u8(color[2]), u8(color[3])) &&
				draw_text(renderer, text, rect.x, rect.y, clip)
			if !ok {return false}
		case .ScissorStart:
			clip: sdl.Rect
			next := sdl.Rect{i32(rect.x), i32(rect.y), i32(rect.w), i32(rect.h)}
			_ = sdl.GetRectIntersection(clips[len(clips) - 1], next, &clip)
			append(&clips, clip)
			if !sdl.SetRenderClipRect(renderer, &clip) {return false}
		case .ScissorEnd:
			resize(&clips, len(clips) - 1)
			if !sdl.SetRenderClipRect(renderer, &clips[len(clips) - 1]) {return false}
		case .Custom:
			if cmd.renderData.custom.customData == &backdrop_cutout_marker &&
			   !draw_backdrop_cutout(
					   renderer,
					   rect,
					   cmd.renderData.custom.cornerRadius,
				   ) {return false}
		case:
			fmt.eprintln("unsupported render command:", cmd.commandType); return false
		}
	}
	return sdl.RenderPresent(renderer)
}

// Single-pass faded backdrop fill so the 1px AA fringe never leaks unfaded hero art.
draw_backdrop_cutout :: proc(
	renderer: ^sdl.Renderer,
	rect: sdl.FRect,
	corners: clay.CornerRadius,
) -> bool {
	vis := hero_visibility((rect.x + rect.w / 2) / 1920, (rect.y + rect.h / 2) / 1080)
	if hero_texture == nil || vis <= 0.004 {
		return rounded_shape(renderer, rect, corners, {0, 0, 0, 255})
	}
	fade_uv := sdl.FRect{rect.x / 1920, rect.y / 1080, rect.w / 1920, rect.h / 1080}
	art_uv := sdl.FRect {
		hero_uv.x + fade_uv.x * hero_uv.w,
		hero_uv.y + fade_uv.y * hero_uv.h,
		fade_uv.w * hero_uv.w,
		fade_uv.h * hero_uv.h,
	}
	shade := vis * 255
	return rounded_shape(renderer, rect, corners, {shade, shade, shade, 255}, hero_texture, art_uv)
}

runtime_label :: proc(value: string) -> string {
	minutes, ok := strconv.parse_int(value)
	if !ok || minutes <= 0 {return ""}
	if minutes < 60 {return fmt.tprintf("%d min", minutes)}
	if minutes % 60 == 0 {return fmt.tprintf("%d hr", minutes / 60)}
	return fmt.tprintf("%d hr %d min", minutes / 60, minutes % 60)
}

// Measure wrapped lines for a three-line description.
plot_excerpt :: proc(text: string) -> string {
	if plot_source == text {return plot_display}
	delete(plot_source); delete(plot_display)
	plot_source = strings.clone(text)
	plot_display = strings.clone(make_plot_excerpt(text))
	return plot_display
}

make_plot_excerpt :: proc(text: string) -> string {
	context.allocator = context.temp_allocator
	value := ttf.CreateText(nil, fonts[1], raw_data(text), c.size_t(len(text)))
	if value == nil {return ""}
	defer ttf.DestroyText(value)
	if !ttf.SetTextWrapWidth(value, c.int(math.round(860 * font_scale))) {return ""}
	height: c.int
	if !ttf.GetTextSize(value, nil, &height) {return ""}
	if height <= ttf.GetFontHeight(fonts[1]) * 3 {return text}
	line: ttf.SubString
	if !ttf.GetTextSubStringForLine(value, 2, &line) {return ""}
	ending, _ := fit_text(fonts[1], text[line.offset:line.offset + line.length], 860, true)
	return strings.concatenate({text[:line.offset], ending})
}

fit_clipped_text :: proc(
	font: ^ttf.Font,
	raw: string,
	measured_w: f32,
	available: i32,
) -> (
	string,
	bool,
) {
	width := max(0, available)
	if width <= 0 {return "", false}
	if measured_w <= f32(width) {return raw, false}
	return fit_text(font, raw, c.int(width))
}

// Fit UTF-8 text with SDL_ttf measurements.
fit_text :: proc(
	font: ^ttf.Font,
	text: string,
	logical_width: c.int,
	continued: bool = false,
) -> (
	string,
	bool,
) {
	if text == "" || logical_width <= 0 {return "", false}
	width := c.int(math.floor(f32(logical_width) * font_scale))
	measured: c.int
	if !ttf.GetStringSize(
		font,
		raw_data(text),
		c.size_t(len(text)),
		&measured,
		nil,
	) {return "", false}
	if !continued && measured <= width {return text, false}
	ELLIPSIS: string : "…"
	ellipsis_width: c.int
	if !ttf.GetStringSize(
		font,
		raw_data(ELLIPSIS),
		len(ELLIPSIS),
		&ellipsis_width,
		nil,
	) {return "", false}
	if ellipsis_width > width {return "", false}
	length: c.size_t
	if width > ellipsis_width {
		if !ttf.MeasureString(
			font,
			raw_data(text),
			c.size_t(len(text)),
			width - ellipsis_width,
			nil,
			&length,
		) {return "", false}
	}
	return strings.concatenate({strings.trim_right_space(text[:int(length)]), ELLIPSIS}), true
}
