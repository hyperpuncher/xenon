#+test
package browser

import clay "../../vendor/clay"
import subs "../subtitles"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
subtitle_menu_selects_tracks_or_off_without_seeking_on_hover :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer close()
	assert(init(renderer))
	append(
		&subtitle_menu.options,
		Track_Option {
			stream = 2,
			label = strings.clone("English"),
			badge = strings.clone("SRT"),
			supported = true,
		},
		Track_Option {
			stream = 4,
			label = strings.clone("Russian • Signs"),
			badge = strings.clone("ASS"),
			supported = true,
		},
		Track_Option {
			stream = 5,
			label = strings.clone("English • Not supported"),
			badge = strings.clone("PGS"),
			supported = false,
		},
	)
	subtitle_menu.selected = 2
	assert(draw_player(renderer, {10, 100, false, false, true}))
	button := clay.GetElementData(clay.ID("player-subtitles")).boundingBox
	x, y: f32
	assert(
		sdl.RenderCoordinatesToWindow(
			renderer,
			button.x + button.width / 2,
			button.y + button.height / 2,
			&x,
			&y,
		),
	)
	toggle, target := player_pointer(renderer, x, y, false, 100)
	testing.expect(t, !toggle && target < 0 && active_track_menu == nil)
	toggle, target = player_pointer(renderer, x, y, true, 100, true)
	testing.expect(t, active_track_menu == &subtitle_menu && !toggle && target < 0)
	testing.expect(t, subtitle_menu.request == nil)
	testing.expect(t, track_key(sdl.K_DOWN, false))
	testing.expect(t, track_key(sdl.K_RETURN, true))
	testing.expect(t, subtitle_menu.request == nil)
	testing.expect(t, track_key(sdl.K_RETURN, false))
	stream, queued := take_track_request(&subtitle_menu)
	testing.expect(t, queued && stream == 4)
	open_track_menu(&subtitle_menu)
	track_wheel({integer_y = -10})
	testing.expect_value(t, subtitle_menu.row, 3)
	pick_track(&subtitle_menu, 3)
	testing.expect(
		t,
		active_track_menu == &subtitle_menu && subtitle_menu.request == nil,
		"unsupported image tracks must stay disabled",
	)
	testing.expect(t, track_key(sdl.K_ESCAPE, false))
	testing.expect(t, active_track_menu == nil)
	append(
		&subtitle_menu.options,
		Track_Option {
			stream = -3,
			label = strings.clone("English • External"),
			badge = strings.clone("SRT"),
			supported = true,
		},
	)
	subtitle_menu.selected = -3
	open_track_menu(&subtitle_menu)
	testing.expect_value(t, subtitle_menu.row, 4)
	testing.expect(t, !track_selected(&subtitle_menu, 0) && track_selected(&subtitle_menu, 4))
	track_wheel({integer_y = 10})
	testing.expect_value(t, subtitle_menu.row, 0)
	assert(draw_player(renderer, {10, 100, false, false, true}))
	row := clay.GetElementData(clay.ID("subtitle-row", 0)).boundingBox
	assert(
		sdl.RenderCoordinatesToWindow(
			renderer,
			row.x + row.width / 2,
			row.y + row.height / 2,
			&x,
			&y,
		),
	)
	toggle, target = player_pointer(renderer, x, y, true, 100, true)
	testing.expect(t, !toggle && target < 0 && active_track_menu == nil)
	stream, queued = take_track_request(&subtitle_menu)
	testing.expect(t, queued && stream == -1, "Off must be delivered as a choice")
	_ = set_pointer(renderer, -1, -1, false)
}

@(test)
subtitles_remain_when_player_controls_are_hidden :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer close()
	assert(init(renderer))
	assert(subs.open(&subtitle_overlay, nil, true, 1920, 1080))
	subs.push(&subtitle_overlay, "0,0,Default,,0,0,0,,A caption", 0, 2)
	_, ok := subs.update(&subtitle_overlay, renderer, 1)
	assert(ok && subtitle_overlay.texture != nil)
	assert(draw_player(renderer, {1, 100, false, false, false}))
	visible := false
	box := subtitle_overlay.rect
	for y := i32(box.y); y < i32(box.y + box.h); y += 2 {
		for x := i32(box.x); x < i32(box.x + box.w); x += 2 {
			alpha: u8
			assert(sdl.ReadSurfacePixel(surface, x, y, nil, nil, nil, &alpha))
			if alpha > 200 {visible = true}
		}
	}
	testing.expect(t, visible)
	testing.expect(t, !clay.GetElementData(clay.ID("player-toggle")).found)
	clear_subtitles()
	assert(draw_player(renderer, {1, 100, false, false, false}))
}
