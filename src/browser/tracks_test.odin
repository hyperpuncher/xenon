#+test
package browser

import clay "../../vendor/clay"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
audio_menu_selects_supported_tracks_without_an_off_row_or_hover_activation :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	append(
		&audio_menu.options,
		Track_Option{1, strings.clone("eng · TrueHD · not supported"), false},
		Track_Option{2, strings.clone("eng · AC-3 · original"), true},
		Track_Option{3, strings.clone("jpn · AAC"), true},
	)
	audio_menu.selected = 2
	assert(draw_player(renderer, {10, 100, true, false, true}))
	button := clay.GetElementData(clay.ID("player-audio")).boundingBox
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
	testing.expect(t, !toggle && target < 0 && !audio_menu.open)
	_, _ = player_pointer(renderer, x, y, true, 100, true)
	testing.expect(t, audio_menu.open && audio_menu.row == 1)
	assert(track_key(sdl.K_DOWN, false))
	assert(track_key(sdl.K_RETURN, true))
	testing.expect_value(t, audio_menu.request, -2)
	assert(track_key(sdl.K_RETURN, false))
	testing.expect_value(t, audio_menu.request, 3)
	audio_menu.request = -2
	assert(track_key(sdl.K_UP, false))
	track_wheel({integer_y = 10})
	pick_track(&audio_menu, 0)
	testing.expect(t, audio_menu.open && audio_menu.request == -2)
	pick_track(&audio_menu, 1)
	testing.expect_value(t, audio_menu.request, 2)
	append(&subtitle_menu.options, Track_Option{4, strings.clone("eng · subrip"), true})
	open_track_menu(&audio_menu)
	open_track_menu(&subtitle_menu)
	testing.expect(t, !audio_menu.open && subtitle_menu.open)
	pick_track(&subtitle_menu, 0)
	testing.expect_value(t, subtitle_menu.request, -1)
}
