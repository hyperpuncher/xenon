#+test
package browser

import clay "../../vendor/clay"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
player_time_and_seek_bounds :: proc(t: ^testing.T) {
	testing.expect_value(t, time_label(0), "0:00")
	testing.expect_value(t, time_label(59.9), "0:59")
	testing.expect_value(t, time_label(60), "1:00")
	testing.expect_value(t, time_label(3661), "1:01:01")
	testing.expect_value(t, time_label(-1), "--:--")
	testing.expect_value(t, seek_position(5, -10, 100), 0)
	testing.expect_value(t, seek_position(20, 10, 100), 30)
	testing.expect_value(t, seek_position(95, 10, 100), 99.9)
	testing.expect_value(t, seek_position(20, 10, 0), 20)
}

@(test)
player_controls_leave_the_video_plane_visible :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer close()
	assert(init(renderer))
	testing.expect(t, draw_player(renderer, {50, 100, true, false, true}))
	pixel: [4]u8
	assert(sdl.ReadSurfacePixel(surface, 960, 540, &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
	testing.expect(t, pixel[3] == 0, "video must remain visible outside the controls")
	assert(sdl.ReadSurfacePixel(surface, 960, 1079, &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
	testing.expect(
		t,
		pixel[3] > 0 && pixel[3] < 255,
		"the fade must darken video without hiding it",
	)
	button := clay.GetElementData(clay.ID("player-toggle")).boundingBox
	testing.expect(
		t,
		player_pointer(renderer, button.x + button.width / 2, button.y + button.height / 2, true),
	)
	testing.expect(t, !player_pointer(renderer, 50, 500, false))
	bar := clay.GetElementData(clay.ID("player-progress")).boundingBox
	y := i32(bar.y + bar.height / 2)
	assert(
		sdl.ReadSurfacePixel(
			surface,
			i32(bar.x + bar.width / 4),
			y,
			&pixel[0],
			&pixel[1],
			&pixel[2],
			&pixel[3],
		),
	)
	testing.expect(t, pixel[0] > 200, "elapsed time must fill the seek bar")
	assert(
		sdl.ReadSurfacePixel(
			surface,
			i32(bar.x + bar.width * 3 / 4),
			y,
			&pixel[0],
			&pixel[1],
			&pixel[2],
			&pixel[3],
		),
	)
	testing.expect(t, pixel[0] < 150, "unplayed time must remain distinct")

	testing.expect(t, draw_player(renderer, {50, 100, false, false, false}))
	testing.expect(
		t,
		!player_pointer(renderer, button.x + button.width / 2, button.y + button.height / 2, true),
	)
	_ = player_pointer(renderer, -1, -1, false)
	assert(
		sdl.ReadSurfacePixel(
			surface,
			i32(bar.x + bar.width / 4),
			y,
			&pixel[0],
			&pixel[1],
			&pixel[2],
			&pixel[3],
		),
	)
	testing.expect(t, pixel[3] == 0, "hiding controls must clear their previous pixels")
	testing.expect(t, draw_player(renderer, {0, 0, false, true, true}))
}
