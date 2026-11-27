package main

import ui "../browser"
import p "../playback"
import subs "../subtitles"
import queue "core:container/queue"
import "core:fmt"
import "core:strings"
import sdl "vendor:sdl3"

configured_subtitle: i32 = -2

// Call with the session mutex held. All renderer work stays on the UI thread.
poll_subtitles :: proc() {
	if configured_subtitle == -2 {
		for track in session.info.subtitles {
			code, owned := language_code(track.language)
			label := fmt.aprintf(
				"%s · %s%s%s",
				code,
				track.codec,
				track.title == "" ? "" : " · ",
				track.title,
			)
			if owned {delete(code)}
			if track.kind == .Unsupported {
				old := label
				label = strings.concatenate({old, " · Not supported"})
				delete(old)
			}
			append(
				&ui.subtitle_menu.options,
				ui.Track_Option{track.index, label, track.kind != .Unsupported},
			)
		}
	}
	index := session.info.subtitle_stream
	if index != configured_subtitle {
		subs.close(&ui.subtitle_overlay)
		ui.subtitle_menu.selected = index
		configured_subtitle = index
		for track in session.info.subtitles {
			if track.index != index {continue}
			if !subs.open(
				&ui.subtitle_overlay,
				track.header,
				track.kind == .SubRip,
				session.info.width,
				session.info.height,
			) {
				fmt.eprintln("subtitle renderer could not start")
				ui.subtitle_menu.selected = -1
			}
		}
		controls.dirty = true
	}
	packets := &session.packets[2]
	for queue.len(packets^) > 0 {
		packet := queue.pop_front(packets)
		if packet.subtitle.num_rects > 0 {
			for i in 0 ..< packet.subtitle.num_rects {
				if text := packet.subtitle.rects[i].ass;
				   text !=
				   nil {subs.push(&ui.subtitle_overlay, string(text), packet.info.pts, packet.info.duration)}
			}
		} else {subs.push(
				&ui.subtitle_overlay,
				string(packet.info.data[:packet.info.size]),
				packet.info.pts,
				packet.info.duration,
			)}
		session.bytes -= packet.bytes
		p.packet_free(packet)
	}
}

change_subtitle :: proc(index: i32) {
	if !p.select_subtitle(session, index) {return}
	// Use the existing in-place seek to refill the selected track at this frame.
	_ = start_seek(position, sdl.GetTicks())
}
