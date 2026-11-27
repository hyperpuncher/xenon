package main

import ui "../browser"
import "../nfs"
import sdl "vendor:sdl3"

handle_remote :: proc(key: sdl.Keycode, repeated: bool) {
	back := key == sdl.K_ESCAPE || key == sdl.K_AC_BACK || key == sdl.K_MEDIA_STOP
	if repeated && back && session == nil {return}
	if library_mode && session == nil {
		ui.handle_key(key, repeated)
		library_dirty = true
		if !ui.running {running = false}
		return
	}
	now := sdl.GetTicks()
	switch ui.player_key(&controls, key, repeated, position, duration, now) {
	case .Back, .Stop:
		if library_mode {if stop_player() {ui.notice = ""; library_dirty = true}} else {running = false}
	case .Toggle_Pause:
		set_paused(!paused)
	case .Play:
		set_paused(false)
	case .Pause:
		set_paused(true)
	case .Seek_Queued:
		begin_seek(now)
	case .None:
	}
}

handle_pointer :: proc(renderer: ^sdl.Renderer, x, y: f32, down, click: bool) {
	if session != nil {
		toggle, target := ui.player_pointer(renderer, x, y, down, duration, click)
		show_controls()
		if click {
			shown := ui.player_shown_position(controls, position)
			if toggle {set_paused(!paused)} else if target >= 0 && target != shown {seek_player(target)}
		}
	} else if library_mode {
		ui.library_pointer(renderer, x, y, down, click)
		library_dirty = true
	}
}

nfs_media_url :: proc(path: string) -> string {return nfs.file_url(
		library_config.export_url,
		path,
	)}

clear_video_surface :: proc(renderer: ^sdl.Renderer) {
	if library_mode {submit_artwork(false)}
	_ = sdl.SetRenderDrawColor(renderer, 0, 0, 0, 0)
	_ = sdl.RenderClear(renderer)
	_ = sdl.RenderPresent(renderer)
}
