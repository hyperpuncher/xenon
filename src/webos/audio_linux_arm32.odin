package main

import ui "../browser"
import "core:fmt"
import "core:strings"

language_code :: proc(tag: string) -> (code: string, owned: bool) {
	if tag == "" {return "UND", false}
	upper, err := strings.to_upper(tag)
	if err != nil {return "UND", false}
	return upper, true
}

// Call with the session mutex held. Labels own copies, not reader metadata.
poll_audio :: proc() {
	if len(ui.audio_menu.options) > 0 {return}
	for track in session.info.audio_tracks {
		code, owned := language_code(track.language)
		label := fmt.aprintf(
			"%s • %s • %d ch%s%s%s%s",
			code,
			track.codec,
			track.channels,
			track.original ? " • Original" : (track.default ? " • File default" : ""),
			track.title == "" ? "" : " • ",
			track.title,
			track.supported ? "" : " • Not supported",
		)
		if owned {delete(code)}
		append(&ui.audio_menu.options, ui.Track_Option{track.index, label, track.supported})
	}
	ui.audio_menu.selected = session.info.audio_stream
	controls.dirty = true
}

change_audio :: proc(index: i32) {
	if session == nil || index == ui.audio_menu.selected {return}
	valid := false
	for track in ui.audio_menu.options {if track.stream == index && track.supported {valid = true; break}}
	if !valid {return}
	target := watch_position >= 0 ? watch_position : position
	subtitle := configured_subtitle == -2 ? -2 : ui.subtitle_menu.selected
	audio_stream = index
	// Codec, channel count, and sample rate can all change. Reload at the displayed frame.
	external := sidecars
	sidecars = nil
	start_player(target, subtitle, external)
}
