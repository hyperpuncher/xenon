package browser

import sdl "vendor:sdl3"

// LG's XKB keycodes include an offset of 8 that Wayland does not send.
input_key :: proc(raw: u16, logical: sdl.Keycode) -> sdl.Keycode {
	switch raw {
	case 420 - 8:
		return sdl.K_AC_BACK
	case 215 - 8:
		return sdl.K_MEDIA_PLAY
	case 127 - 8:
		return sdl.K_MEDIA_PAUSE
	}
	return logical
}
