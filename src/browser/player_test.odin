#+test
package browser

import clay "../../vendor/clay"
import "core:math"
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
player_seek_debounce_and_controls_timeout :: proc(t: ^testing.T) {
	controls: Player_Controls
	player_key(&controls, sdl.K_RIGHT, false, 20, 100, 1000)
	player_key(&controls, sdl.K_RIGHT, true, 20, 100, 1200)
	player_key(&controls, sdl.K_LEFT, false, 20, 100, 1400)
	testing.expect_value(t, player_shown_position(controls, 20), 30)

	_, early := player_take_due_seek(&controls, 1899)
	testing.expect(t, !early, "each key press must restart the debounce")
	target, due := player_take_due_seek(&controls, 1900)
	testing.expect(t, due && target == 30, "apply the accumulated seek after 500 ms")
	_, due = player_take_due_seek(&controls, 1901)
	testing.expect(t, !due, "apply the seek only once")

	testing.expect(t, player_controls_visible(controls, false, false, 4399))
	testing.expect(t, !player_controls_visible(controls, false, false, 4400))
	testing.expect(t, player_controls_visible(controls, true, false, 4400))
	testing.expect(t, player_controls_visible(controls, false, true, 4400))

	// Back hides visible controls while playing; second Back or Stop exits.
	player_show_controls(&controls, 5000)
	testing.expect_value(
		t,
		player_key(&controls, sdl.K_AC_BACK, false, 20, 100, 5100, false),
		Player_Action.None,
	)
	testing.expect(t, !player_controls_visible(controls, false, false, 5100))
	testing.expect_value(
		t,
		player_key(&controls, sdl.K_AC_BACK, false, 20, 100, 5200, false),
		Player_Action.Back,
	)
	player_show_controls(&controls, 5000)
	testing.expect_value(
		t,
		player_key(&controls, sdl.K_AC_BACK, false, 20, 100, 5100, true),
		Player_Action.Back,
	)
	testing.expect_value(
		t,
		player_key(&controls, sdl.K_MEDIA_STOP, false, 20, 100, 5100, false),
		Player_Action.Stop,
	)

	// Idle wait sleeps when paused or hidden, and polls only while playing with visible controls.
	controls.dirty = false
	testing.expect_value(
		t,
		player_wait_ms(controls, true, false, true, false, 5100, 0, 250),
		i32(-1),
	)
	testing.expect_value(
		t,
		player_wait_ms(controls, false, false, false, false, 5100, 0, 250),
		i32(-1),
	)
	testing.expect_value(
		t,
		player_wait_ms(controls, false, false, true, false, 5100, 0, 250),
		i32(250),
	)
	testing.expect_value(
		t,
		player_wait_ms(controls, false, false, true, false, 7900, 0, 250),
		i32(100),
	)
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
	toggle, target := player_pointer(
		renderer,
		button.x + button.width / 2,
		button.y + button.height / 2,
		true,
		100,
	)
	testing.expect(t, toggle && target < 0)
	toggle, target = player_pointer(renderer, 50, 500, false, 100)
	testing.expect(t, !toggle && target < 0)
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
	toggle, target = player_pointer(
		renderer,
		button.x + button.width / 2,
		button.y + button.height / 2,
		true,
		100,
	)
	testing.expect(t, !toggle && target < 0)
	_ = set_pointer(renderer, -1, -1, false)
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

@(test)
player_seek_target_uses_window_coordinates_and_visible_controls :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	defer close()
	assert(init(renderer))
	assert(draw_player(renderer, {50, 100, false, false, true}))
	box := clay.GetElementData(clay.ID("player-seek")).boundingBox
	x, y: f32
	for fraction in ([]f32{0, 0.25, 0.75, 1}) {
		// The click is above the thin track, inside its larger target.
		assert(
			sdl.RenderCoordinatesToWindow(
				renderer,
				box.x + fraction * box.width,
				box.y + 2,
				&x,
				&y,
			),
		)
		toggle, target := player_pointer(renderer, x, y, true, 100)
		testing.expect(t, !toggle)
		expected := seek_position(0, f64(fraction) * 100, 100)
		testing.expect(t, math.abs(target - expected) < 0.001)
	}
	for duration in ([]f64{0, -1}) {
		toggle, target := player_pointer(renderer, x, y, true, duration)
		testing.expect(t, !toggle && target < 0, "an unknown duration must not allow seeking")
	}
	toggle, target := player_pointer(renderer, -1, -1, true, 100)
	testing.expect(t, !toggle && target < 0)
	assert(draw_player(renderer, {50, 100, false, false, false}))
	toggle, target = player_pointer(renderer, x, y, true, 100)
	testing.expect(t, !toggle && target < 0, "hidden controls must not allow seeking")
	_ = set_pointer(renderer, -1, -1, false)
}
