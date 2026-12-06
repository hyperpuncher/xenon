package main

import ui "../browser"
import p "../playback"
import "../player"
import pref "../preferences"
import subs "../subtitles"
import queue "core:container/queue"
import "core:fmt"
import "core:sync"
import sdl "vendor:sdl3"

FIRST_SIDECAR :: -3
configured_subtitle: i32 = -2
startup_subtitle: i32 = -2
sidecars: [dynamic]player.External_Sub

push_subtitle_packet :: proc(overlay: ^subs.Renderer, packet: ^p.Packet) {
	info := packet.info
	if packet.subtitle.num_rects == 0 {
		subs.push(overlay, string(info.data[:info.size]), info.pts, info.duration)
		return
	}
	for i in 0 ..< packet.subtitle.num_rects {
		if text := packet.subtitle.rects[i].ass; text != nil {
			subs.push(overlay, string(text), info.pts, info.duration)
		}
	}
}

load_sidecar :: proc(id: i32, width, height: i32) -> bool {
	index := int(FIRST_SIDECAR - id)
	if index < 0 || index >= len(sidecars) {return false}
	sidecar := sidecars[index]
	reader, track := p.open_sidecar(sidecar.url)
	if reader == nil {return false}
	defer p.reader_close(reader)
	overlay: subs.Renderer
	defer subs.close(&overlay)
	if !subs.open(
		&overlay,
		track.header,
		track.kind == .SubRip,
		width,
		height,
		retain_events = true,
	) {
		return false
	}
	cues := 0
	for {
		result: i32
		packet := p.reader_next(reader, &result)
		if packet == nil {
			if result != p.EOF {return false}
			break
		}
		if packet.info.duration > 0 {push_subtitle_packet(&overlay, packet); cues += 1}
		p.packet_free(packet)
	}
	if cues == 0 {return false}
	subs.close(&ui.subtitle_overlay)
	ui.subtitle_overlay, overlay = overlay, {}
	ui.subtitle_menu.selected = id
	controls.dirty = true
	return true
}

show_embedded_subtitle :: proc(info: p.Info) {
	subs.close(&ui.subtitle_overlay)
	index := info.subtitle_stream
	ui.subtitle_menu.selected = index
	configured_subtitle = index
	for track in info.subtitles {
		if track.index != index {continue}
		if !subs.open(
			&ui.subtitle_overlay,
			track.header,
			track.kind == .SubRip,
			info.width,
			info.height,
		) {
			fmt.eprintln("subtitle renderer could not start")
			ui.subtitle_menu.selected = -1
		}
		break
	}
	controls.dirty = true
}

// Copy metadata while locked, then release the reader before opening a sidecar.
setup_subtitles :: proc() {
	if configured_subtitle != -2 {return}
	sync.mutex_lock(&session.mutex)
	ready, info := session.ready, session.info
	sync.mutex_unlock(&session.mutex)
	if !ready {return}
	best := 0
	for track in info.subtitles {
		label, badge := pref.subtitle_label(
			{
				language = track.language,
				codec = track.codec,
				title = track.title,
				track_num = len(ui.subtitle_menu.options) + 1,
				supported = track.kind != .Unsupported,
			},
		)
		append(
			&ui.subtitle_menu.options,
			ui.Track_Option {
				stream = track.index,
				label = label,
				badge = badge,
				supported = track.kind != .Unsupported,
			},
		)
		if track.index == info.subtitle_stream {best = track.score}
	}
	selected := startup_subtitle
	for sub, i in sidecars {
		supported := p.sidecar_format(sub.url) != nil
		label, badge := pref.subtitle_label(
			{
				language = sub.lang,
				codec = sub.url,
				title = sub.title,
				track_num = len(ui.subtitle_menu.options) + 1,
				external = true,
				supported = supported,
			},
		)
		id := FIRST_SIDECAR - i32(i)
		append(
			&ui.subtitle_menu.options,
			ui.Track_Option{stream = id, label = label, badge = badge, supported = supported},
		)
		if startup_subtitle != -2 || !supported {continue}
		forced, sdh, commentary := pref.subtitle_flags(sub.title)
		score := pref.subtitle_score(
			ui.preferences.subtitles,
			{
				language = sub.lang,
				format = pref.subtitle_format(sub.url),
				external = true,
				forced = forced,
				sdh = sdh,
				commentary = commentary,
			},
		)
		if score > best {best, selected = score, id}
	}
	if selected <= FIRST_SIDECAR && load_sidecar(selected, info.width, info.height) {
		configured_subtitle = info.subtitle_stream
		return
	}
	show_embedded_subtitle(info)
}

// Call with the session mutex held. Only the selected track reaches the overlay.
poll_subtitles :: proc() {
	external := ui.subtitle_menu.selected <= FIRST_SIDECAR
	if !external && session.info.subtitle_stream != configured_subtitle {
		show_embedded_subtitle(session.info)
	}
	packets := &session.packets[2]
	for queue.len(packets^) > 0 {
		packet := queue.pop_front(packets)
		if !external {push_subtitle_packet(&ui.subtitle_overlay, packet)}
		session.bytes -= packet.bytes
		p.packet_free(packet)
	}
}

change_subtitle :: proc(index: i32) -> bool {
	if index == ui.subtitle_menu.selected {return true}
	if index <= FIRST_SIDECAR {
		sync.mutex_lock(&session.mutex)
		width, height := session.info.width, session.info.height
		sync.mutex_unlock(&session.mutex)
		if !load_sidecar(index, width, height) {fmt.eprintln("cannot load external subtitle")}
		return true
	}
	if !p.select_subtitle(session, index) {return true}
	// Embedded tracks need an in-place seek to refill cues for this frame.
	if ui.subtitle_menu.selected <= FIRST_SIDECAR {
		subs.close(&ui.subtitle_overlay)
		ui.subtitle_menu.selected = -1
		configured_subtitle = FIRST_SIDECAR
	}
	return start_seek(position, sdl.GetTicks())
}
