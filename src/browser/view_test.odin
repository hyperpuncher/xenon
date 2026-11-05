#+test
package browser

import clay "../../vendor/clay"
import "../library"
import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

@(test)
runtime_uses_hours_and_minutes :: proc(t: ^testing.T) {
	testing.expect_value(t, runtime_label("161"), "2 hr 41 min")
	testing.expect_value(t, runtime_label("60"), "1 hr")
	testing.expect_value(t, runtime_label("45"), "45 min")
	testing.expect_value(t, runtime_label("0"), "")
	testing.expect_value(t, runtime_label(""), "")
	testing.expect_value(t, runtime_label("invalid"), "")
}

@(test)
bundled_geist_digits_share_one_advance :: proc(t: ^testing.T) {
	assert(ttf.Init())
	defer ttf.Quit()
	font := ttf.OpenFont("app/fonts/Geist.ttf", f32(FONT_SIZES[1]))
	assert(font != nil)
	defer ttf.CloseFont(font)
	advance: c.int
	for digit in '0' ..= '9' {
		width: c.int
		if !testing.expect(
			t,
			ttf.GetGlyphMetrics(font, u32(digit), nil, nil, nil, nil, &width),
		) {continue}
		if digit == '0' {advance = width}
		testing.expect_value(t, width, advance)
	}
}

@(test)
poster_borders_stay_even_when_artwork_aspect_ratios_differ :: proc(t: ^testing.T) {
	defer {delete(catalog.items); catalog = {}; selected = 0}
	append(&catalog.items, library.Item{kind = .Movie, poster_path = "/border-test.jpg"})
	refresh_items()
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	for size in ([][2]i32{{450, 675}, {680, 1000}, {600, 1000}}) {
		clear_images()
		poster := sdl.CreateSurface(size[0], size[1], .RGBA32)
		assert(poster != nil)
		assert(sdl.ClearSurface(poster, 1, 0, 0, 1))
		width, height := poster_pixels()
		publish_image(
			renderer,
			{path = "/border-test.jpg", width = width, height = height},
			poster,
		)
		sdl.DestroySurface(poster)
		assert(draw(renderer))
		box := clay.GetElementData(clay.ID("card", 0)).boundingBox
		white: [2]int
		for vertical in 0 ..< 2 {
			length := vertical == 0 ? box.width : box.height
			for step in 0 ..< int(length) {
				x := box.x + (vertical == 0 ? f32(step) : box.width / 2)
				y := box.y + (vertical == 0 ? box.height / 2 : f32(step))
				green: u8
				assert(sdl.ReadSurfacePixel(surface, i32(x), i32(y), nil, &green, nil, nil))
				if green > 200 {white[vertical] += 1}
			}
		}
		testing.expect(
			t,
			white[0] > 0 && white[1] > 0,
			"the selected poster must have a visible border",
		)
		testing.expect(
			t,
			abs(white[0] - white[1]) <= 1,
			"horizontal and vertical border thickness must match",
		)
	}
}

@(test)
fractional_layout_text_matches_native_pixels_across_scales_and_letterboxing :: proc(
	t: ^testing.T,
) {
	for size in ([][2]i32{{1920, 1080}, {1280, 720}, {1920, 1200}, {2560, 1600}, {3840, 2160}}) {
		surface := sdl.CreateSurface(size[0], size[1], .RGBA32)
		assert(surface != nil)
		defer sdl.DestroySurface(surface)
		renderer := sdl.CreateSoftwareRenderer(surface)
		assert(renderer != nil)
		defer sdl.DestroyRenderer(renderer)
		assert(init(renderer))
		defer close()
		scale := min(f32(size[0]) / 1920, f32(size[1]) / 1080)
		offset := [2]f32{(f32(size[0]) - 1920 * scale) / 2, (f32(size[1]) - 1080 * scale) / 2}
		reference_font := ttf.CopyFont(fonts[2])
		assert(reference_font != nil)
		defer ttf.CloseFont(reference_font)
		assert(ttf.SetFontSize(reference_font, 76 * scale))
		// Reuse the draw slot with changed content, including a shorter replacement.
		for value in ([]string{"Anchorman", "Another title", "A"}) {
			assert(sdl.SetRenderLogicalPresentation(renderer, 1920, 1080, .LETTERBOX))
			assert(sdl.SetRenderClipRect(renderer, nil))
			assert(sdl.SetRenderDrawColor(renderer, 0, 0, 0, 255))
			assert(sdl.RenderClear(renderer))
			owned := strings.clone(value)
			commands := [1]clay.RenderCommand {
				{
					commandType = .Text,
					boundingBox = {72.5, 148.5, 860, 99},
					renderData = {
						text = {
							stringContents = {length = i32(len(owned)), chars = raw_data(owned)},
							fontId = 2,
							fontSize = FONT_SIZES[2],
							textColor = TEXT,
						},
					},
				},
			}
			assert(
				render_commands(
					renderer,
					{capacity = 1, length = 1, internalArray = raw_data(commands[:])},
				),
			)
			delete(owned)
			actual := make([]u8, int(surface.pitch * surface.h))
			copy(actual, (cast([^]u8)surface.pixels)[:len(actual)])
			defer delete(actual)

			// Independently draw the font bitmap in physical output pixels.
			reference := ttf.RenderText_Blended(
				reference_font,
				raw_data(value),
				c.size_t(len(value)),
				{236, 236, 236, 255},
			)
			assert(reference != nil)
			defer sdl.DestroySurface(reference)
			texture := sdl.CreateTextureFromSurface(renderer, reference)
			assert(texture != nil)
			defer sdl.DestroyTexture(texture)
			assert(sdl.SetRenderLogicalPresentation(renderer, 0, 0, .DISABLED))
			assert(sdl.SetRenderClipRect(renderer, nil))
			assert(sdl.RenderClear(renderer))
			dest := sdl.FRect {
				math.round(offset[0] + 72.5 * scale),
				math.round(offset[1] + 148.5 * scale),
				f32(reference.w),
				f32(reference.h),
			}
			assert(sdl.RenderTexture(renderer, texture, nil, &dest))
			assert(sdl.RenderPresent(renderer))
			expected := (cast([^]u8)surface.pixels)[:int(surface.pitch * surface.h)]
			matches := true
			// Software geometry and blits can differ by one color level.
			for channel, i in actual {if abs(int(channel) - int(expected[i])) > 1 {matches = false; break}}
			testing.expect(
				t,
				matches,
				fmt.tprintf("text must match native pixels at %dx%d: %s", size[0], size[1], value),
			)
		}
	}
}

@(test)
browser_navigation_and_artwork_render_without_a_tv :: proc(t: ^testing.T) {
	defer {
		delete(catalog.items); catalog = {}
		delete(visible); visible = nil
		delete(seasons); seasons = nil; season = -1; season_focused = false
		selected = 0; series_index = -1; series_selection = 0
		tab = .Movie; detail = false; tabs_focused = false; running = true
	}
	root, err := os.make_directory_temp("/tmp", "xenon-ui-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/poster.png", root)
	defer delete(path)
	cpath := strings.clone_to_cstring(path)
	defer delete(cpath)
	source := sdl.CreateSurface(800, 1200, .RGBA32)
	assert(source != nil)
	assert(sdl.ClearSurface(source, 0.8, 0.1, 0.1, 1))
	assert(sdl.SavePNG(source, cpath))
	sdl.DestroySurface(source)
	for _ in 0 ..< 12 {
		append(
			&catalog.items,
			library.Item {
				kind = .Movie,
				title = "movie",
				plot = "a description",
				poster_path = path,
			},
		)
	}
	append(&catalog.items, library.Item{kind = .Series, title = "show", directory = "/tv/show"})
	append(
		&catalog.items,
		library.Item {
			kind = .Episode,
			title = "later",
			directory = "/tv/show/Season 10",
			season = 10,
			episode = 1,
		},
	)
	append(
		&catalog.items,
		library.Item {
			kind = .Episode,
			title = "earlier",
			directory = "/tv/show/Season 2",
			season = 2,
			episode = 1,
		},
	)
	refresh_items()
	handle_key(sdl.K_LEFT)
	testing.expect_value(t, selected, 0)
	for _ in 0 ..< 20 {handle_key(sdl.K_RIGHT)}
	testing.expect_value(t, selected, 11)
	handle_key(sdl.K_RETURN)
	testing.expect(t, detail)
	handle_key(sdl.K_ESCAPE)
	testing.expect(t, !detail && running)
	handle_key(sdl.K_UP)
	handle_key(sdl.K_RIGHT)
	handle_key(sdl.K_DOWN)
	testing.expect_value(t, tab, .Series)
	handle_key(sdl.K_RETURN)
	testing.expect_value(t, len(visible), 1)
	testing.expect_value(t, len(seasons), 2)
	testing.expect_value(t, catalog.items[visible[0]].season, 2)
	handle_key(sdl.K_UP)
	handle_key(sdl.K_RIGHT)
	handle_key(sdl.K_DOWN)
	testing.expect_value(t, catalog.items[visible[0]].season, 10)
	handle_key(sdl.K_ESCAPE)
	testing.expect_value(t, series_index, -1)
	handle_key(sdl.K_TAB)
	selected = 0

	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	testing.expect(t, draw(renderer))
	peek := clay.GetElementData(clay.ID("card", 7)).boundingBox
	testing.expect(
		t,
		peek.x < 1920 && peek.x + peek.width > 1920,
		"the next poster must remain partly visible at the screen edge",
	)
	red, green: u8
	assert(sdl.ReadSurfacePixel(surface, 180, 800, &red, &green, nil, nil))
	testing.expect(
		t,
		red > 180 && green < 60,
		"server artwork must remain visible, not covered by a layout rectangle",
	)
	selected = 1
	testing.expect(t, draw(renderer))
	previous := clay.GetElementData(clay.ID("card", 0)).boundingBox
	testing.expect(t, previous.x < 0 && previous.x + previous.width > 0)
	assert(
		sdl.ReadSurfacePixel(
			surface,
			0,
			i32(previous.y + previous.height / 2),
			&red,
			&green,
			nil,
			nil,
		),
	)
	testing.expect(
		t,
		red > 180 && green < 60,
		"the partial previous poster must reach the left screen edge",
	)
	selected = 0
	fitted, owned := fit_text(fonts[0], "a long café title that does not fit", 140)
	defer if owned {delete(fitted)}
	testing.expect(t, owned && strings.has_suffix(fitted, "…"))
	width: c.int
	assert(ttf.GetStringSize(fonts[0], raw_data(fitted), c.size_t(len(fitted)), &width, nil))
	testing.expect(t, width <= 140)

	// Movie, series, and episode artwork share the same pending indicator.
	async_images = true
	defer {async_images = false}
	catalog.items[12].poster_path = path
	for view in 0 ..< 3 {
		if view == 1 {handle_key(sdl.K_TAB)}
		if view == 2 {handle_key(sdl.K_RETURN)}
		clear_images()
		assert(draw(renderer))
		testing.expect(t, spinner_visible, "a pending poster must request animated frames")
		box := clay.GetElementData(clay.ID("card-frame", 0)).boundingBox
		cx, cy := box.x + box.width / 2, box.y + box.height / 2
		center, outside: int
		for y in int(box.y) + 18 ..< int(box.y + box.height) - 18 {
			for x in int(box.x) + 18 ..< int(box.x + box.width) - 18 {
				value: u8
				assert(sdl.ReadSurfacePixel(surface, i32(x), i32(y), nil, &value, nil, nil))
				if value < 100 {continue}
				if abs(f32(x) - cx) <= 32 &&
				   abs(f32(y) - cy) <= 32 {center += 1} else {outside += 1}
			}
		}
		testing.expect(t, center > 0, "the spinner must be visible at the poster center")
		testing.expect(t, outside == 0, "no loading title may appear elsewhere in the poster")
		poster_width, poster_height := poster_pixels()
		request := Image_Request {
			path   = path,
			width  = poster_width,
			height = poster_height,
		}
		publish_image(renderer, request, nil)
		assert(draw(renderer))
		testing.expect(t, !spinner_visible, "a failed image must not spin forever")
		poster := sdl.CreateSurface(4, 6, .RGBA32)
		assert(poster != nil)
		assert(sdl.ClearSurface(poster, 0.8, 0.1, 0.1, 1))
		publish_image(renderer, request, poster)
		sdl.DestroySurface(poster)
		assert(draw(renderer))
		testing.expect(t, !spinner_visible, "a loaded image must stop the animation")
		assert(sdl.ReadSurfacePixel(surface, i32(cx), i32(cy), &red, &green, nil, nil))
		testing.expect(t, red > 180 && green < 60, "the poster must replace the spinner")
	}
	async_images = false

	// Reopening must not use the previous layout arena or text engine.
	close()
	if testing.expect(t, init(renderer)) {
		refresh_items()
		testing.expect(t, draw(renderer))
	}
}
