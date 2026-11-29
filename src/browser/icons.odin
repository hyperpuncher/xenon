package browser

import sdl "vendor:sdl3"
import img "vendor:sdl3/image"

Icon :: enum {
	Arrow_down_a_z,
	Audio_lines,
	Calendar_arrow_down,
	Captions,
	Check,
	Chevron_left,
	Chevron_right,
	Circle_check,
	Circle_fading_play,
	Film,
	Loader_circle,
	Pause,
	Play,
	Rotate_ccw_clock,
	Settings,
	Star,
	Tv,
	X,
}

ICON_DATA := [Icon]string {
	.Arrow_down_a_z      = #load("../../app/icons/arrow-down-a-z.svg", string),
	.Audio_lines         = #load("../../app/icons/audio-lines.svg", string),
	.Calendar_arrow_down = #load("../../app/icons/calendar-arrow-down.svg", string),
	.Captions            = #load("../../app/icons/captions.svg", string),
	.Check               = #load("../../app/icons/check.svg", string),
	.Chevron_left        = #load("../../app/icons/chevron-left.svg", string),
	.Chevron_right       = #load("../../app/icons/chevron-right.svg", string),
	.Circle_check        = #load("../../app/icons/circle-check.svg", string),
	.Circle_fading_play  = #load("../../app/icons/circle-fading-play.svg", string),
	.Film                = #load("../../app/icons/film.svg", string),
	.Loader_circle       = #load("../../app/icons/loader-circle.svg", string),
	.Pause               = #load("../../app/icons/pause.svg", string),
	.Play                = #load("../../app/icons/play.svg", string),
	.Rotate_ccw_clock    = #load("../../app/icons/rotate-ccw-clock.svg", string),
	.Settings            = #load("../../app/icons/settings.svg", string),
	.Star                = #load("../../app/icons/star.svg", string),
	.Tv                  = #load("../../app/icons/tv.svg", string),
	.X                   = #load("../../app/icons/x.svg", string),
}

icon_textures: [Icon]^sdl.Texture

icon_texture :: proc(renderer: ^sdl.Renderer, icon: Icon) -> ^sdl.Texture {
	slot := &icon_textures[icon]
	if slot^ != nil {return slot^}
	data := ICON_DATA[icon]
	io := sdl.IOFromConstMem(raw_data(data), uint(len(data)))
	if io == nil {return nil}
	defer sdl.CloseIO(io)
	surface := img.LoadSizedSVG_IO(io, 96, 96)
	if surface == nil {return nil}
	defer sdl.DestroySurface(surface)
	slot^ = sdl.CreateTextureFromSurface(renderer, surface)
	if slot^ != nil {_ = sdl.SetTextureBlendMode(slot^, sdl.BLENDMODE_BLEND)}
	return slot^
}

clear_icons :: proc() {
	for &texture in icon_textures {
		if texture != nil {sdl.DestroyTexture(texture); texture = nil}
	}
}
