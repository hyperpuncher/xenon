#+test
package browser

import clay "../../vendor/clay"
import pref "../preferences"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
settings_edit_priorities_block_library_input_and_retain_failed_saves :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	handle_key(sdl.K_S)
	testing.expect(t, settings_open)
	handle_key(sdl.K_RIGHT)
	testing.expect_value(t, preferences.audio[0], pref.Language.jpn)
	testing.expect_value(t, preferences.audio[1], pref.Language.eng)
	before := selected
	library_wheel({integer_y = -1})
	testing.expect_value(t, selected, before)
	testing.expect_value(t, settings_row, 1)
	assert(draw(renderer))
	button := clay.GetElementData(clay.ID("settings-change", 13)).boundingBox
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
	library_pointer(renderer, x, y, false, false)
	testing.expect_value(t, preferences.subtitles[0], pref.Language.eng)
	library_pointer(renderer, x, y, true, true)
	testing.expect_value(t, preferences.subtitles[0], pref.Language.jpn)
	testing.expect_value(t, preferences.audio[0], pref.Language.jpn)
	save_settings = proc(_: pref.Config) -> bool {return false}
	handle_key(sdl.K_ESCAPE)
	testing.expect(t, settings_open && settings_dirty && settings_error != "")
	save_settings = nil
	handle_key(sdl.K_ESCAPE)
	testing.expect(t, !settings_open && !settings_dirty)
}
