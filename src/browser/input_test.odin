#+test
package browser

import "core:testing"
import sdl "vendor:sdl3"

@(test)
remote_media_keys_use_the_lg_keymap :: proc(t: ^testing.T) {
	for logical in ([2]sdl.Keycode{sdl.K_UNKNOWN, sdl.Keycode(0x200003)}) {
		testing.expect_value(t, input_key(207, logical), sdl.Keycode(sdl.K_MEDIA_PLAY))
		testing.expect_value(t, input_key(119, logical), sdl.Keycode(sdl.K_MEDIA_PAUSE))
		testing.expect_value(t, input_key(412, logical), sdl.Keycode(sdl.K_AC_BACK))
	}
	testing.expect_value(
		t,
		input_key(0, sdl.K_MEDIA_PLAY_PAUSE),
		sdl.Keycode(sdl.K_MEDIA_PLAY_PAUSE),
	)
	testing.expect_value(t, input_key(105, sdl.K_LEFT), sdl.Keycode(sdl.K_LEFT))
}
