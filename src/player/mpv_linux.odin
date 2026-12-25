#+build linux:default
package player

import ui "../browser"
import pref "../preferences"
import subs "../subtitles"
import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:time"
import sdl "vendor:sdl3"

AMLOGIC_VPU_CARD :: "/dev/dri/by-path/platform-ff900000.vpu-card"
AMLOGIC_HDMI_AUDIO :: "alsa/hdmi:CARD=ODROIDN2,DEV=0"

@(private)
run_chvt :: proc(vt: string) {
	if p, err := os.process_start({command = {"sudo", "-n", "/usr/bin/chvt", vt}}); err == nil {
		_, _ = os.process_wait(p)
	}
}


@(private)
select_best_audio :: proc(mpv: ^MPV_Handle, order: pref.Priority) {
	count: i64
	if mpv_get_property(mpv, "track-list/count", .INT64, &count) != 0 || count <= 0 {return}
	original_language := mpv_prop_str(
		mpv,
		"metadata/by-key/original_language",
		context.temp_allocator,
	)
	best_score := min(int)
	best_id: i64 = -1
	for i in 0 ..< count {
		if mpv_track_str(mpv, i, "type") != "audio" {continue}
		id, ok := mpv_track_int(mpv, i, "id")
		if !ok {continue}
		score := pref.audio_score(
			order,
			{
				language = mpv_track_str(mpv, i, "lang"),
				title = mpv_track_str(mpv, i, "title"),
				original_language = original_language,
				default = mpv_track_flag(mpv, i, "default"),
				original = mpv_track_flag(mpv, i, "original"),
				commentary = mpv_track_flag(mpv, i, "commentary"),
				visual_impaired = mpv_track_flag(mpv, i, "visual-impaired"),
				supported = true,
			},
		)
		if best_id < 0 || score > best_score {
			best_score = score
			best_id = id
		}
	}
	if best_id >= 0 {
		_ = mpv_set_property_string(mpv, "aid", fmt.ctprintf("%d", best_id))
	}
}

@(private)
select_best_subtitle :: proc(mpv: ^MPV_Handle, subtitles: []External_Sub, order: pref.Priority) {
	for sub in subtitles {
		url := strings.clone_to_cstring(sub.url, context.temp_allocator)
		title := strings.clone_to_cstring(sub.title, context.temp_allocator)
		lang := strings.clone_to_cstring(sub.lang, context.temp_allocator)
		_ = mpv_cmd(mpv, "sub-add", url, "auto", title, lang)
	}
	count: i64
	if mpv_get_property(mpv, "track-list/count", .INT64, &count) != 0 || count <= 0 {return}
	best_score := 0
	best_id: i64 = -1
	for i in 0 ..< count {
		if mpv_track_str(mpv, i, "type") != "sub" {continue}
		id, ok := mpv_track_int(mpv, i, "id")
		if !ok {continue}
		codec := mpv_track_str(mpv, i, "codec")
		title := mpv_track_str(mpv, i, "title")
		ext_name := mpv_track_str(mpv, i, "external-filename")
		format := pref.subtitle_format(codec)
		if format == .Unknown && ext_name != "" {format = pref.subtitle_format(ext_name)}
		forced_title, sdh_title, comm_title := pref.subtitle_flags(title)
		forced_ext, sdh_ext, comm_ext := pref.subtitle_flags(ext_name)
		score := pref.subtitle_score(
			order,
			{
				language = mpv_track_str(mpv, i, "lang"),
				format = format,
				external = mpv_track_flag(mpv, i, "external"),
				default = mpv_track_flag(mpv, i, "default"),
				forced = mpv_track_flag(mpv, i, "forced") || forced_title || forced_ext,
				sdh = mpv_track_flag(mpv, i, "hearing-impaired") || sdh_title || sdh_ext,
				commentary = mpv_track_flag(mpv, i, "commentary") || comm_title || comm_ext,
			},
		)
		if score > best_score {
			best_score = score
			best_id = id
		}
	}
	if best_id >= 0 {
		_ = mpv_set_property_string(mpv, "sid", fmt.ctprintf("%d", best_id))
	} else {
		_ = mpv_set_property_string(mpv, "sid", "no")
	}
}

@(private)
populate_tracks :: proc(mpv: ^MPV_Handle) {
	ui.clear_track_menu(&ui.audio_menu)
	ui.clear_track_menu(&ui.subtitle_menu)
	count: i64
	if mpv_get_property(mpv, "track-list/count", .INT64, &count) != 0 || count <= 0 {return}
	for i in 0 ..< count {
		kind := mpv_track_str(mpv, i, "type")
		if kind != "audio" && kind != "sub" {continue}
		id, ok := mpv_track_int(mpv, i, "id")
		if !ok {continue}
		selected := mpv_track_flag(mpv, i, "selected")
		lang := mpv_track_str(mpv, i, "lang")
		codec := mpv_track_str(mpv, i, "codec")
		title := mpv_track_str(mpv, i, "title")
		if kind == "audio" {
			ch, _ := mpv_track_int(mpv, i, "demux-channel-count")
			label, badge := pref.audio_label(
				{
					language = lang,
					codec = codec,
					title = title,
					channels = int(ch),
					track_num = len(ui.audio_menu.options) + 1,
					original = mpv_track_flag(mpv, i, "original"),
					supported = true,
				},
			)
			append(
				&ui.audio_menu.options,
				ui.Track_Option{stream = i32(id), label = label, badge = badge, supported = true},
			)
			if selected {ui.audio_menu.selected = i32(id)}
		} else {
			ext_name := mpv_track_str(mpv, i, "external-filename")
			codec_tag := codec
			if pref.subtitle_format(codec_tag) == .Unknown && ext_name != "" {
				codec_tag = ext_name
			}
			label, badge := pref.subtitle_label(
				{
					language = lang,
					codec = codec_tag,
					title = title,
					track_num = len(ui.subtitle_menu.options) + 1,
					external = mpv_track_flag(mpv, i, "external"),
					forced = mpv_track_flag(mpv, i, "forced"),
					sdh = mpv_track_flag(mpv, i, "hearing-impaired"),
					supported = true,
				},
			)
			append(
				&ui.subtitle_menu.options,
				ui.Track_Option{stream = i32(id), label = label, badge = badge, supported = true},
			)
			if selected {ui.subtitle_menu.selected = i32(id)}
		}
	}
}

@(private)
evdev_to_sdl :: proc(code: u16) -> sdl.Keycode {
	switch code {
	case KEY_ESC, KEY_BACKSPACE, KEY_BACK, KEY_EXIT, BTN_RIGHT:
		return sdl.K_ESCAPE
	case KEY_STOP, KEY_STOPCD, KEY_Q:
		return sdl.K_MEDIA_STOP
	case KEY_ENTER, KEY_KPENTER, KEY_OK:
		return sdl.K_RETURN
	case KEY_SPACE, KEY_PLAYPAUSE, KEY_PLAY, KEY_PAUSE:
		return sdl.K_SPACE
	case KEY_LEFT, KEY_REWIND:
		return sdl.K_LEFT
	case KEY_RIGHT, KEY_FASTFORWARD:
		return sdl.K_RIGHT
	case KEY_UP:
		return sdl.K_UP
	case KEY_DOWN:
		return sdl.K_DOWN
	case KEY_A, KEY_AUDIO:
		return sdl.K_A
	case KEY_S, KEY_V, KEY_SUBTITLE:
		return sdl.K_S
	case KEY_O, KEY_I, KEY_INFO:
		return sdl.K_I
	}
	return 0
}

KMS_MODESET_HOLD_MS :: u64(4500)

@(private)
display_native_size :: proc() -> (w, h: i32, refresh_hz: f32) {
	if mode := sdl.GetDesktopDisplayMode(sdl.GetPrimaryDisplay());
	   mode != nil && mode.w > 0 && mode.h > 0 {
		d := mode.pixel_density > 0 ? mode.pixel_density : 1
		hz := mode.refresh_rate > 0 ? mode.refresh_rate : 60
		return i32(math.round(f32(mode.w) * d)), i32(math.round(f32(mode.h) * d)), hz
	}
	return 1920, 1080, 60
}

@(private)
pick_drm_rate :: proc(fps: f64) -> (label: string, hz: f64) {
	if fps < 23.99 {return "23.98", 23.976}
	if fps < 24.5 {return "24", 24}
	if fps < 27.5 {return "25", 25}
	if fps < 40.0 {return "60", 60}
	if fps < 55.0 {return "50", 50}
	return "60", 60
}

@(private)
probe_video :: proc(url_cstr: cstring) -> (fps: f64, is_pq: bool) {
	mpv := mpv_create()
	if mpv == nil {return 0, false}
	defer mpv_terminate_destroy(mpv)
	_ = mpv_set_option_string(mpv, "config", "no")
	_ = mpv_set_option_string(mpv, "terminal", "no")
	_ = mpv_set_option_string(mpv, "vo", "null")
	_ = mpv_set_option_string(mpv, "ao", "null")
	_ = mpv_set_option_string(mpv, "pause", "yes")
	if mpv_initialize(mpv) < 0 {return 0, false}
	if mpv_stream_cb_add_ro(mpv, "nfs", nil, nfs_cb_open) < 0 {return 0, false}
	mpv_cmd(mpv, "loadfile", url_cstr)
	loaded := false
	for _ in 0 ..< 100 {
		ev := mpv_wait_event(mpv, 0.05)
		if ev == nil {
			if loaded {break}
			continue
		}
		#partial switch ev.event_id {
		case .FILE_LOADED:
			loaded = true
			_ = mpv_get_property(mpv, "container-fps", .DOUBLE, &fps)
			gamma := mpv_prop_str(mpv, "video-params/gamma")
			if gamma == "pq" {is_pq = true}
			delete(gamma)
		case .VIDEO_RECONFIG:
			if fps <= 0 {_ = mpv_get_property(mpv, "container-fps", .DOUBLE, &fps)}
			gamma := mpv_prop_str(mpv, "video-params/gamma")
			if gamma == "pq" {is_pq = true}
			delete(gamma)
			return fps, is_pq
		case .END_FILE, .SHUTDOWN:
			return fps, is_pq
		}
	}
	return fps, is_pq
}

play_platform :: proc(req: Request) -> Result {
	res := Result {
		position = -1,
	}
	kms := os.exists(AMLOGIC_VPU_CARD)

	url_cstr := strings.clone_to_cstring(req.url)
	defer delete(url_cstr)

	disp_w, disp_h, disp_hz := display_native_size()
	drm_mode_str: string
	defer delete(drm_mode_str)
	drm_mode: cstring = "preferred"
	is_pq := false
	mode_switched := false
	if kms {
		_ = posix.setenv("MPV_NO_DOVI_EL", "1", true)
		fps: f64
		fps, is_pq = probe_video(url_cstr)
		rate_label, target_hz := pick_drm_rate(fps)
		mode_switched = is_pq || math.abs(target_hz - f64(disp_hz)) > 0.5
		drm_mode_str = fmt.aprintf("%dx%d@%s", disp_w, disp_h, rate_label)
		drm_mode = strings.clone_to_cstring(drm_mode_str)
		run_chvt("7")
		time.sleep(60 * time.Millisecond)
	}
	defer if drm_mode_str != "" {delete(drm_mode)}
	defer if kms {
		_ = posix.unsetenv("MPV_DRM_HDR10")
		_ = posix.unsetenv("MPV_NO_DOVI_EL")
		run_chvt("1")
	}

	// mpv takes a font directory, so keep the embedded fonts there until it exits.
	font_dir, font_error := os.make_directory_temp("", "xenon-fonts-*", context.allocator)
	defer if font_error == nil {
		_ = os.remove_all(font_dir)
		delete(font_dir)
	}

	// Registered before mpv_terminate_destroy so drm_egl_uninit tears down GL
	// resources while gles_osd is still alive, then gles_osd_close frees CPU assets.
	gles_osd: GLES_OSD
	gles_osd_ok := kms && gles_osd_init(&gles_osd, is_pq)
	defer if gles_osd_ok {gles_osd_close(&gles_osd)}

	mpv := mpv_create()
	if mpv == nil {
		res.err = strings.clone("cannot create mpv instance")
		return res
	}
	defer mpv_terminate_destroy(mpv)

	_ = mpv_set_option_string(mpv, "config", "no")
	_ = mpv_set_option_string(mpv, "terminal", "no")
	embedded := !kms && req.renderer != nil && is_gl_renderer(req.renderer)
	_ = mpv_set_option_string(mpv, "osd-level", (kms || embedded) ? "0" : "1")
	_ = mpv_set_option_string(mpv, "sub-auto", "fuzzy")
	_ = mpv_set_option_string(mpv, "embeddedfonts", "no")
	if font_error == nil &&
	   os.write_entire_file(
		   strings.concatenate({font_dir, "/Rubik-Medium.ttf"}, context.temp_allocator),
		   subs.RUBIK_TTF,
	   ) ==
		   nil &&
	   os.write_entire_file(
		   strings.concatenate({font_dir, "/Rubik-MediumItalic.ttf"}, context.temp_allocator),
		   subs.RUBIK_ITALIC_TTF,
	   ) ==
		   nil {
		_ = mpv_set_option_string(
			mpv,
			"sub-fonts-dir",
			strings.clone_to_cstring(font_dir, context.temp_allocator),
		)
	}
	_ = mpv_set_option_string(mpv, "sub-font", "Rubik Medium")
	_ = mpv_set_option_string(mpv, "sub-font-size", "45")
	_ = mpv_set_option_string(mpv, "sub-color", "#FFCC00")
	_ = mpv_set_option_string(mpv, "sub-blur", "0.1")
	_ = mpv_set_option_string(mpv, "sub-border-size", "0")
	_ = mpv_set_option_string(mpv, "sub-border-color", "0.0/0.0/0.0/0.6")
	_ = mpv_set_option_string(mpv, "sub-filter-sdh", "yes")
	_ = mpv_set_option_string(mpv, "sub-filter-sdh-harder", "yes")
	_ = mpv_set_option_string(mpv, "sub-pos", "97.5")
	_ = mpv_set_option_string(mpv, "sub-line-spacing", "-12")
	_ = mpv_set_option_string(mpv, "sub-shadow-color", "0.0/0.0/0.0/0.6")
	_ = mpv_set_option_string(mpv, "sub-shadow-offset", "1.5")
	_ = mpv_set_option_string(mpv, "sub-ass-override", "force")
	if kms && is_pq {
		_ = posix.setenv("MPV_DRM_HDR10", "1", true)
		_ = mpv_set_option_string(mpv, "target-trc", "pq")
		_ = mpv_set_option_string(mpv, "target-prim", "bt.2020")
		_ = mpv_set_option_string(mpv, "target-peak", "1000")
	}

	// Defer audio track selection until FILE_LOADED so mpv does not open
	// an unwanted default track and switch passthrough formats immediately.
	_ = mpv_set_option_string(mpv, "aid", "no")
	if slang := strings.join(
		pref.codes(ui.preferences.subtitles, context.temp_allocator),
		",",
		context.temp_allocator,
	); slang != "" {
		_ = mpv_set_option_string(
			mpv,
			"slang",
			strings.clone_to_cstring(slang, context.temp_allocator),
		)
	} else {
		_ = mpv_set_option_string(mpv, "sid", "no")
	}
	_ = mpv_set_option_string(mpv, "cache", "yes")
	_ = mpv_set_option_string(mpv, "demuxer-max-bytes", "256MiB")
	_ = mpv_set_option_string(mpv, "demuxer-readahead-secs", "30")

	if kms {
		_ = mpv_set_option_string(mpv, "vo", "gpu")
		_ = mpv_set_option_string(mpv, "gpu-context", "drm")
		_ = mpv_set_option_string(mpv, "hwdec", "v4l2request")
		_ = mpv_set_option_string(mpv, "gpu-hwdec-interop", "drmprime-overlay")
		_ = mpv_set_option_string(mpv, "drm-device", AMLOGIC_VPU_CARD)
		_ = mpv_set_option_string(mpv, "drm-mode", drm_mode)
		_ = mpv_set_option_string(mpv, "force-window", "immediate")
		if mode_switched {
			_ = mpv_set_option_string(mpv, "pause", "yes")
		}
		_ = mpv_set_option_string(mpv, "ao", "alsa")
		_ = mpv_set_option_string(mpv, "audio-device", AMLOGIC_HDMI_AUDIO)
		_ = mpv_set_option_string(mpv, "audio-spdif", "ac3,eac3,dts,dts-hd,truehd")
		_ = mpv_set_option_string(mpv, "audio-channels", "auto")
	} else if embedded {
		_ = mpv_set_option_string(mpv, "vo", "libmpv")
		_ = mpv_set_option_string(mpv, "hwdec", "auto-safe")
	} else {
		_ = mpv_set_option_string(mpv, "vo", "gpu-next")
		_ = mpv_set_option_string(mpv, "hwdec", "auto-safe")
		_ = mpv_set_option_string(mpv, "fs", "yes")
		_ = mpv_set_option_string(mpv, "osc", "yes")
		_ = mpv_set_option_string(mpv, "input-default-bindings", "yes")
		_ = mpv_set_option_string(mpv, "input-vo-keyboard", "yes")
	}

	if req.start_sec > 0 {
		start_cstr := fmt.ctprintf("%.3f", req.start_sec)
		_ = mpv_set_option_string(mpv, "start", start_cstr)
	}

	if err := mpv_initialize(mpv); err < 0 {
		res.err = strings.clone(string(mpv_error_string(err)))
		return res
	}
	sync_hold_until := (kms && mode_switched) ? sdl.GetTicks() + KMS_MODESET_HOLD_MS : 0
	_ = mpv_request_log_messages(mpv, "warn")

	if err := mpv_stream_cb_add_ro(mpv, "nfs", nil, nfs_cb_open); err < 0 {
		res.err = strings.clone(string(mpv_error_string(err)))
		return res
	}

	_ = mpv_observe_property(mpv, 1, "time-pos", .DOUBLE)
	_ = mpv_observe_property(mpv, 2, "duration", .DOUBLE)
	_ = mpv_observe_property(mpv, 3, "pause", .FLAG)

	if embedded {
		defer {
			ui.clear_track_menu(&ui.audio_menu)
			ui.clear_track_menu(&ui.subtitle_menu)
		}
		return play_embedded(mpv, req, url_cstr)
	}

	ov: ui.Overlay_State
	ov_ok := false
	if kms {ov, ov_ok = ui.overlay_begin(disp_w, disp_h)}
	defer if ov_ok {
		ui.clear_track_menu(&ui.audio_menu)
		ui.clear_track_menu(&ui.subtitle_menu)
		ui.overlay_end(&ov)
	}

	mpv_cmd(mpv, "loadfile", url_cstr)

	evdev: Evdev_Set
	if kms {evdev = evdev_open()}
	defer if kms {evdev_close(&evdev)}

	controls: ui.Player_Controls
	last_osd_sec: i64 = -1
	last_spinner_ms: u64 = 0
	started, paused := false, kms && mode_switched

	for {
		free_all(context.temp_allocator)
		now := sdl.GetTicks()

		if kms {
			keys: [16]Evdev_Key
			count := evdev_poll(&evdev, keys[:])
			for ev_key in keys[:count] {
				key := evdev_to_sdl(ev_key.code)
				if key == 0 {continue}
				action := ui.player_key(
					&controls,
					key,
					ev_key.repeated,
					res.position,
					res.duration,
					now,
					paused,
				)
				if sync_hold_until != 0 &&
				   (action == .Toggle_Pause || action == .Play || action == .Pause) {
					sync_hold_until = 0
				}
				apply_player_action(mpv, action)
			}
			apply_track_requests(mpv, &controls)
		}

		ev := mpv_wait_event(mpv, kms ? 0.02 : 0.05)
		if ev != nil &&
		   handle_mpv_event(
			   mpv,
			   ev,
			   req,
			   &res,
			   &controls,
			   &started,
			   &paused,
			   kms,
			   sync_hold_until != 0,
		   ) {
			return res
		}
		for {
			next := mpv_wait_event(mpv, 0)
			if next == nil || next.event_id == .NONE {break}
			if handle_mpv_event(
				mpv,
				next,
				req,
				&res,
				&controls,
				&started,
				&paused,
				kms,
				sync_hold_until != 0,
			) {
				return res
			}
		}

		if !kms {continue}
		now = sdl.GetTicks()
		if sync_hold_until != 0 && started && now >= sync_hold_until {
			sync_hold_until = 0
			_ = mpv_set_property_string(mpv, "pause", "no")
		}
		if ov_ok && gles_osd_ok {
			buffering := !started || sync_hold_until != 0
			visible := ui.player_controls_visible(controls, paused, buffering, now)
			shown_pos := ui.player_shown_position(controls, res.position)
			cur_sec := i64(shown_pos)
			spinner_tick := buffering && now - last_spinner_ms >= 33
			if controls.dirty ||
			   visible != controls.visible ||
			   spinner_tick ||
			   (visible && cur_sec != last_osd_sec) {
				controls.visible = visible
				controls.dirty = false
				last_osd_sec = cur_sec
				if spinner_tick {last_spinner_ms = now}
				view := ui.Player_View {
					position = shown_pos,
					duration = res.duration,
					paused   = paused,
					loading  = buffering,
					visible  = visible,
				}
				gles_osd_push(&gles_osd, ov.renderer, view)
			}
		}
		// Show the seek preview before sending the settled jump to mpv.
		if started {
			if target, due := ui.player_take_due_seek(&controls, now); due {
				if mpv_cmd(mpv, "seek", fmt.ctprintf("%.3f", target), "absolute") >= 0 {
					res.position = target
					report_progress(req, res.position, res.duration)
				}
			}
		}
	}
}


@(private)
apply_player_action :: proc(mpv: ^MPV_Handle, action: ui.Player_Action) {
	switch action {
	case .Back, .Stop:
		mpv_cmd(mpv, "stop")
	case .Toggle_Pause:
		mpv_cmd(mpv, "cycle", "pause")
	case .Play:
		_ = mpv_set_property_string(mpv, "pause", "no")
	case .Pause:
		_ = mpv_set_property_string(mpv, "pause", "yes")
	case .None:
	}
}

@(private)
apply_track_requests :: proc(mpv: ^MPV_Handle, controls: ^ui.Player_Controls) {
	if req_id, ok := ui.take_track_request(&ui.audio_menu); ok {
		if req_id >= 0 {
			_ = mpv_set_property_string(mpv, "aid", fmt.ctprintf("%d", req_id))
			ui.audio_menu.selected = req_id
		}
		controls.dirty = true
	}
	if req_id, ok := ui.take_track_request(&ui.subtitle_menu); ok {
		if req_id < 0 {
			_ = mpv_set_property_string(mpv, "sid", "no")
		} else {
			_ = mpv_set_property_string(mpv, "sid", fmt.ctprintf("%d", req_id))
		}
		ui.subtitle_menu.selected = req_id
		controls.dirty = true
	}
}

@(private)
handle_mpv_event :: proc(
	mpv: ^MPV_Handle,
	ev: ^MPV_Event,
	req: Request,
	res: ^Result,
	controls: ^ui.Player_Controls,
	started: ^bool,
	paused: ^bool,
	with_tracks: bool,
	suppress_pause_osd: bool = false,
) -> bool {
	#partial switch ev.event_id {
	case .PROPERTY_CHANGE:
		if ev.data == nil {return false}
		prop := cast(^MPV_Event_Property)ev.data
		if prop.data == nil {return false}
		switch ev.reply_userdata {
		case 1:
			if prop.format == .DOUBLE {
				pos := (cast(^f64)prop.data)^
				if pos >= 0 {res.position = pos}
			}
		case 2:
			if prop.format == .DOUBLE {
				dur := (cast(^f64)prop.data)^
				if dur > 0 {res.duration = dur; controls.dirty = true}
			}
		case 3:
			if prop.format == .FLAG {
				next := (cast(^c.int)prop.data)^ != 0
				if next != paused^ {
					paused^ = next
					if next && !suppress_pause_osd {
						ui.player_show_controls(controls, sdl.GetTicks())
						report_progress(req, res.position, res.duration)
					}
					controls.dirty = true
				}
			}
		}
	case .LOG_MESSAGE:
		if ev.data != nil {
			msg := cast(^MPV_Event_Log_Message)ev.data
			fmt.eprintf("[%s] %s", msg.prefix, msg.text)
		}
	case .PLAYBACK_RESTART:
		if !started^ {
			started^ = true
			controls.dirty = true
		} else if paused^ {
			// Seeking while paused queues a new frame without VOCTRL_REDRAW, so
			// mpv's DRM swapchain holds the commit until a redraw flushes it.
			controls.dirty = true
		}
	case .FILE_LOADED:
		select_best_audio(mpv, ui.preferences.audio)
		select_best_subtitle(mpv, req.subtitles, ui.preferences.subtitles)
		if with_tracks {
			populate_tracks(mpv)
			controls.dirty = true
		}
	case .SHUTDOWN:
		return true
	case .END_FILE:
		if ev.data != nil {
			ef := cast(^MPV_Event_End_File)ev.data
			if ef.reason == .EOF {
				res.finished = true
			} else if ef.reason == .ERROR {
				res.err = strings.clone(string(mpv_error_string(ef.error)))
			}
		}
		return true
	}
	return false
}
