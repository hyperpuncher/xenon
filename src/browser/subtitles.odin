package browser

import subs "../subtitles"

subtitle_overlay: subs.Renderer

clear_subtitles :: proc() {
	subs.close(&subtitle_overlay)
	clear_track_menu(&subtitle_menu)
}
