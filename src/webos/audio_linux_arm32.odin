package main

import ui "../browser"
import pref "../preferences"

// Call with the session mutex held. Labels own copies, not reader metadata.
poll_audio :: proc() {
	if len(ui.audio_menu.options) > 0 {return}
	for track in session.info.audio_tracks {
		label, badge := pref.audio_label(
			{
				language = track.language,
				codec = track.codec,
				title = track.title,
				channels = int(track.channels),
				track_num = len(ui.audio_menu.options) + 1,
				original = track.original,
				supported = track.supported,
			},
		)
		append(
			&ui.audio_menu.options,
			ui.Track_Option {
				stream = track.index,
				label = label,
				badge = badge,
				supported = track.supported,
			},
		)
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
