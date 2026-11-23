package browser

ICON_ARROW_DOWN_A_Z :: #load("../../app/icons/arrow-down-a-z.svg", string)
ICON_AUDIO_LINES :: #load("../../app/icons/audio-lines.svg", string)
ICON_CALENDAR_ARROW_DOWN :: #load("../../app/icons/calendar-arrow-down.svg", string)
ICON_CAPTIONS :: #load("../../app/icons/captions.svg", string)
ICON_CHECK :: #load("../../app/icons/check.svg", string)
ICON_CHEVRON_LEFT :: #load("../../app/icons/chevron-left.svg", string)
ICON_CHEVRON_RIGHT :: #load("../../app/icons/chevron-right.svg", string)
ICON_FILM :: #load("../../app/icons/film.svg", string)
ICON_LOADER_CIRCLE :: #load("../../app/icons/loader-circle.svg", string)
ICON_PAUSE :: #load("../../app/icons/pause.svg", string)
ICON_PLAY :: #load("../../app/icons/play.svg", string)
ICON_ROTATE_CCW_CLOCK :: #load("../../app/icons/rotate-ccw-clock.svg", string)
ICON_SETTINGS :: #load("../../app/icons/settings.svg", string)
ICON_STAR :: #load("../../app/icons/star.svg", string)
ICON_TV :: #load("../../app/icons/tv.svg", string)
ICON_X :: #load("../../app/icons/x.svg", string)

embedded_icon :: proc(path: string) -> string {
	switch path {
	case "app/icons/arrow-down-a-z.svg":
		return ICON_ARROW_DOWN_A_Z
	case "app/icons/audio-lines.svg":
		return ICON_AUDIO_LINES
	case "app/icons/calendar-arrow-down.svg":
		return ICON_CALENDAR_ARROW_DOWN
	case "app/icons/captions.svg":
		return ICON_CAPTIONS
	case "app/icons/check.svg":
		return ICON_CHECK
	case "app/icons/chevron-left.svg":
		return ICON_CHEVRON_LEFT
	case "app/icons/chevron-right.svg":
		return ICON_CHEVRON_RIGHT
	case "app/icons/film.svg":
		return ICON_FILM
	case "app/icons/loader-circle.svg":
		return ICON_LOADER_CIRCLE
	case "app/icons/pause.svg":
		return ICON_PAUSE
	case "app/icons/play.svg":
		return ICON_PLAY
	case "app/icons/rotate-ccw-clock.svg":
		return ICON_ROTATE_CCW_CLOCK
	case "app/icons/settings.svg":
		return ICON_SETTINGS
	case "app/icons/star.svg":
		return ICON_STAR
	case "app/icons/tv.svg":
		return ICON_TV
	case "app/icons/x.svg":
		return ICON_X
	}
	return ""
}
