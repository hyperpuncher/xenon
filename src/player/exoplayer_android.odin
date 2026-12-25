#+build linux:android
package player

import ui "../browser"
import pref "../preferences"
import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:sys/android"
import sdl "vendor:sdl3"

@(private = "file")
EXO_FLAG_PAUSED :: i64(1 << 0)
@(private = "file")
EXO_FLAG_BUFFERING :: i64(1 << 1)
@(private = "file")
EXO_FLAG_ENDED :: i64(1 << 2)
@(private = "file")
EXO_FLAG_ERROR :: i64(1 << 3)

@(private = "file")
exo_wake_event: u32

@(export, link_name = "Java_org_hyperpuncher_xenon_ExoPlayerBridge_nativeWakeUI")
jni_exo_wake_ui :: proc "c" (_: ^android.JNIEnv, _: android.jclass) {
	id := sync.atomic_load(&exo_wake_event)
	if id == 0 {return}
	event: sdl.Event
	event.type = sdl.EventType(id)
	_ = sdl.PushEvent(&event)
}

@(private = "file")
Exo_Methods :: struct {
	env:             ^android.JNIEnv,
	bridge:          android.jobject,
	cls:             android.jclass,
	poll_buf:        android.jlongArray,
	play:            android.jmethodID,
	pause:           android.jmethodID,
	resume:          android.jmethodID,
	toggle_pause:    android.jmethodID,
	seek_to:         android.jmethodID,
	stop:            android.jmethodID,
	select_audio:    android.jmethodID,
	select_subtitle: android.jmethodID,
	poll_state:      android.jmethodID,
	get_error:       android.jmethodID,
	get_tracks_desc: android.jmethodID,
}

@(private = "file")
jni_clear_exception :: proc(env: ^android.JNIEnv) -> bool {
	if env->ExceptionCheck() == android.JNI_FALSE {return false}
	env->ExceptionClear()
	return true
}

@(private = "file")
jni_make_string :: proc(env: ^android.JNIEnv, s: string) -> android.jstring {
	cs := strings.clone_to_cstring(s, context.temp_allocator)
	return env->NewStringUTF(cs)
}

@(private = "file")
jni_make_string_array :: proc(env: ^android.JNIEnv, items: []string) -> android.jobjectArray {
	str_cls := env->FindClass("java/lang/String")
	if str_cls == nil {return nil}
	defer env->DeleteLocalRef(str_cls)
	arr := env->NewObjectArray(android.jsize(len(items)), str_cls, nil)
	if arr == nil {return nil}
	for s, i in items {
		js := jni_make_string(env, s)
		env->SetObjectArrayElement(arr, android.jsize(i), js)
		if js != nil {env->DeleteLocalRef(js)}
	}
	return arr
}

@(private = "file")
jni_read_string :: proc(env: ^android.JNIEnv, js: android.jstring) -> string {
	if js == nil {return ""}
	defer env->DeleteLocalRef(js)
	raw := env->GetStringUTFChars(js, nil)
	if raw == nil {return ""}
	defer env->ReleaseStringUTFChars(js, raw)
	return strings.clone(string(raw))
}

@(private = "file")
exo_acquire :: proc() -> (m: Exo_Methods, ok: bool) {
	env := cast(^android.JNIEnv)sdl.GetAndroidJNIEnv()
	act := sdl.GetAndroidActivity()
	if env == nil || act == nil {return {}, false}
	defer env->DeleteLocalRef(act)

	act_cls := env->GetObjectClass(act)
	if act_cls == nil {return {}, false}
	defer env->DeleteLocalRef(act_cls)

	get_bridge := env->GetMethodID(
		act_cls,
		"getPlayerBridge",
		"()Lorg/hyperpuncher/xenon/ExoPlayerBridge;",
	)
	if get_bridge == nil || jni_clear_exception(env) {return {}, false}

	bridge := env->CallObjectMethod(act, get_bridge)
	if bridge == nil || jni_clear_exception(env) {return {}, false}

	cls := env->GetObjectClass(bridge)
	if cls == nil {
		env->DeleteLocalRef(bridge)
		return {}, false
	}

	poll_buf := env->NewLongArray(4)
	if poll_buf == nil || jni_clear_exception(env) {
		env->DeleteLocalRef(cls)
		env->DeleteLocalRef(bridge)
		return {}, false
	}

	m.env = env
	m.bridge = bridge
	m.cls = cls
	m.poll_buf = poll_buf
	m.play = env->GetMethodID(
		cls,
		"play",
		"(Ljava/lang/String;J[Ljava/lang/String;[Ljava/lang/String;[Ljava/lang/String;)V",
	)
	m.pause = env->GetMethodID(cls, "pause", "()V")
	m.resume = env->GetMethodID(cls, "resume", "()V")
	m.toggle_pause = env->GetMethodID(cls, "togglePause", "()V")
	m.seek_to = env->GetMethodID(cls, "seekTo", "(J)V")
	m.stop = env->GetMethodID(cls, "stop", "()V")
	m.select_audio = env->GetMethodID(cls, "selectAudio", "(I)V")
	m.select_subtitle = env->GetMethodID(cls, "selectSubtitle", "(I)V")
	m.poll_state = env->GetMethodID(cls, "pollState", "([J)V")
	m.get_error = env->GetMethodID(cls, "getError", "()Ljava/lang/String;")
	m.get_tracks_desc = env->GetMethodID(cls, "getTracksDescription", "()Ljava/lang/String;")

	if m.play == nil ||
	   m.pause == nil ||
	   m.resume == nil ||
	   m.toggle_pause == nil ||
	   m.seek_to == nil ||
	   m.stop == nil ||
	   m.select_audio == nil ||
	   m.select_subtitle == nil ||
	   m.poll_state == nil ||
	   m.get_error == nil ||
	   m.get_tracks_desc == nil ||
	   jni_clear_exception(env) {
		env->DeleteLocalRef(poll_buf)
		env->DeleteLocalRef(cls)
		env->DeleteLocalRef(bridge)
		return {}, false
	}
	return m, true
}

@(private = "file")
exo_release :: proc(m: ^Exo_Methods) {
	if m.env == nil {return}
	if m.poll_buf != nil {m.env->DeleteLocalRef(m.poll_buf); m.poll_buf = nil}
	if m.cls != nil {m.env->DeleteLocalRef(m.cls); m.cls = nil}
	if m.bridge != nil {m.env->DeleteLocalRef(m.bridge); m.bridge = nil}
}


@(private = "file")
Exo_Track_Auto :: struct {
	user_audio:  bool,
	user_sub:    bool,
	audio_score: int,
	sub_score:   int,
}

@(private = "file")
exo_select_track :: proc(m: ^Exo_Methods, method: android.jmethodID, id: i32) {
	arg := [1]android.jvalue{{i = android.jint(id)}}
	m.env->CallVoidMethodA(m.bridge, method, raw_data(arg[:]))
	_ = jni_clear_exception(m.env)
}

@(private = "file")
sync_tracks :: proc(m: ^Exo_Methods, auto: ^Exo_Track_Auto) {
	desc := jni_read_string(m.env, m.env->CallObjectMethod(m.bridge, m.get_tracks_desc))
	defer delete(desc)
	_ = jni_clear_exception(m.env)

	ui.clear_track_menu(&ui.audio_menu)
	ui.clear_track_menu(&ui.subtitle_menu)

	best_audio_id: i32 = -1
	best_audio_score := min(int)
	best_audio_selected := false
	best_sub_id: i32 = -1
	best_sub_score := 0
	best_sub_selected := false
	any_sub_selected := false

	it := desc
	for line in strings.split_lines_iterator(&it) {
		if line == "" {continue}
		parts := strings.split(line, "	", context.temp_allocator)
		if len(parts) < 11 {continue}
		kind := parts[0]
		id, ok_id := strconv.parse_int(parts[1])
		if !ok_id {continue}
		selected := parts[2] == "1"
		supported := parts[3] == "1"

		if kind == "a" {
			ch, _ := strconv.parse_int(parts[6])
			is_default := parts[7] == "1"
			commentary := parts[8] == "1"
			visual_impaired := parts[9] == "1"
			title := parts[10]
			label, badge := pref.audio_label(
				{
					language = parts[4],
					codec = parts[5],
					channels = ch,
					title = title,
					track_num = len(ui.audio_menu.options) + 1,
					supported = supported,
				},
			)
			append(
				&ui.audio_menu.options,
				ui.Track_Option {
					stream = i32(id),
					label = label,
					badge = badge,
					supported = supported,
				},
			)
			if selected {ui.audio_menu.selected = i32(id)}
			if supported {
				score := pref.audio_score(
					ui.preferences.audio,
					{
						language = parts[4],
						title = title,
						default = is_default,
						commentary = commentary,
						visual_impaired = visual_impaired,
						supported = true,
					},
				)
				if best_audio_id < 0 || score > best_audio_score {
					best_audio_score = score
					best_audio_id = i32(id)
					best_audio_selected = selected
				}
			}
		} else if kind == "s" && len(parts) >= 12 {
			external := parts[6] == "1"
			is_default := parts[7] == "1"
			forced := parts[8] == "1"
			sdh := parts[9] == "1"
			commentary := parts[10] == "1"
			title := parts[11]
			forced_title, sdh_title, comm_title := pref.subtitle_flags(title)
			label, badge := pref.subtitle_label(
				{
					language = parts[4],
					codec = parts[5],
					track_num = len(ui.subtitle_menu.options) + 1,
					external = external,
					forced = forced || forced_title,
					sdh = sdh || sdh_title,
					title = title,
					supported = supported,
				},
			)
			append(
				&ui.subtitle_menu.options,
				ui.Track_Option {
					stream = i32(id),
					label = label,
					badge = badge,
					supported = supported,
				},
			)
			if selected {
				ui.subtitle_menu.selected = i32(id)
				any_sub_selected = true
			}
			if supported {
				score := pref.subtitle_score(
					ui.preferences.subtitles,
					{
						language = parts[4],
						format = pref.subtitle_format(parts[5]),
						external = external,
						default = is_default,
						forced = forced || forced_title,
						sdh = sdh || sdh_title,
						commentary = commentary || comm_title,
					},
				)
				if score > best_sub_score {
					best_sub_score = score
					best_sub_id = i32(id)
					best_sub_selected = selected
				}
			}
		}
	}

	if !auto.user_audio && best_audio_id >= 0 && best_audio_score > auto.audio_score {
		auto.audio_score = best_audio_score
		if !best_audio_selected {
			exo_select_track(m, m.select_audio, best_audio_id)
			ui.audio_menu.selected = best_audio_id
		}
	}
	if !auto.user_sub {
		if best_sub_id >= 0 && best_sub_score > auto.sub_score {
			auto.sub_score = best_sub_score
			if !best_sub_selected {
				exo_select_track(m, m.select_subtitle, best_sub_id)
				ui.subtitle_menu.selected = best_sub_id
			}
		} else if best_sub_id < 0 && auto.sub_score == 0 && any_sub_selected {
			auto.sub_score = -1
			exo_select_track(m, m.select_subtitle, -1)
			ui.subtitle_menu.selected = -1
		}
	}
}

@(private = "file")
poll_exo_state :: proc(
	m: ^Exo_Methods,
	position, duration: ^f64,
) -> (
	paused, buffering, ended, has_err: bool,
	tracks_ver: i64,
) {
	snap: [4]android.jlong
	poll_arg := [1]android.jvalue{{l = m.poll_buf}}
	m.env->CallVoidMethodA(m.bridge, m.poll_state, raw_data(poll_arg[:]))
	if !jni_clear_exception(m.env) {
		m.env->GetLongArrayRegion(m.poll_buf, 0, 4, raw_data(snap[:]))
	}
	flags := i64(snap[0])
	paused = (flags & EXO_FLAG_PAUSED) != 0
	buffering = (flags & EXO_FLAG_BUFFERING) != 0
	ended = (flags & EXO_FLAG_ENDED) != 0
	has_err = (flags & EXO_FLAG_ERROR) != 0
	if snap[1] >= 0 {position^ = f64(snap[1]) / 1000.0}
	if snap[2] > 0 {duration^ = f64(snap[2]) / 1000.0}
	tracks_ver = i64(snap[3])
	return
}

@(private = "file")
Exo_Lifecycle :: struct {
	m:            ^Exo_Methods,
	req:          Request,
	position:     ^f64,
	duration:     ^f64,
	backgrounded: ^bool,
	dirty:        ^bool,
}

@(private = "file")
exo_event_watch :: proc "c" (userdata: rawptr, event: ^sdl.Event) -> bool {
	if userdata == nil || event == nil {return true}
	state := cast(^Exo_Lifecycle)userdata
	#partial switch event.type {
	case .WILL_ENTER_BACKGROUND, .TERMINATING:
		context = runtime.default_context()
		_, _, _, _, _ = poll_exo_state(state.m, state.position, state.duration)
		report_progress(state.req, state.position^, state.duration^)
		if event.type == .WILL_ENTER_BACKGROUND {state.backgrounded^ = true}
	case .DID_ENTER_BACKGROUND:
		state.backgrounded^ = true
	case .WILL_ENTER_FOREGROUND, .DID_ENTER_FOREGROUND:
		state.backgrounded^ = false
		state.dirty^ = true
	}
	return true
}

play_platform :: proc(req: Request) -> Result {
	if sync.atomic_load(&exo_wake_event) == 0 {
		sync.atomic_store(&exo_wake_event, sdl.RegisterEvents(1))
	}
	nfs_jni_set_export(req.export_url)
	m, ok := exo_acquire()
	if !ok {
		return {err = "cannot connect to ExoPlayer"}
	}
	defer exo_release(&m)

	defer {
		m.env->CallVoidMethod(m.bridge, m.stop)
		_ = jni_clear_exception(m.env)
		ui.clear_track_menu(&ui.audio_menu)
		ui.clear_track_menu(&ui.subtitle_menu)
	}

	sub_urls := make([]string, len(req.subtitles), context.temp_allocator)
	sub_titles := make([]string, len(req.subtitles), context.temp_allocator)
	sub_langs := make([]string, len(req.subtitles), context.temp_allocator)
	for sub, i in req.subtitles {
		sub_urls[i] = sub.url
		sub_titles[i] = sub.title
		sub_langs[i] = sub.lang
	}

	jurl := jni_make_string(m.env, req.url)
	jsub_urls := jni_make_string_array(m.env, sub_urls)
	jsub_titles := jni_make_string_array(m.env, sub_titles)
	jsub_langs := jni_make_string_array(m.env, sub_langs)
	defer {
		if jurl != nil {m.env->DeleteLocalRef(jurl)}
		if jsub_urls != nil {m.env->DeleteLocalRef(jsub_urls)}
		if jsub_titles != nil {m.env->DeleteLocalRef(jsub_titles)}
		if jsub_langs != nil {m.env->DeleteLocalRef(jsub_langs)}
	}

	start_ms := android.jlong(max(f64(0), req.start_sec) * 1000.0)
	args := [5]android.jvalue {
		{l = jurl},
		{j = start_ms},
		{l = jsub_urls},
		{l = jsub_titles},
		{l = jsub_langs},
	}
	m.env->CallVoidMethodA(m.bridge, m.play, raw_data(args[:]))
	if jni_clear_exception(m.env) {
		return {err = "ExoPlayer failed to start"}
	}

	controls: ui.Player_Controls
	ui.player_show_controls(&controls, sdl.GetTicks())

	last_tracks_ver: i64 = -1
	track_auto := Exo_Track_Auto {
		audio_score = min(int),
	}
	last_position: f64 = max(0, req.start_sec)
	last_duration: f64 = 0
	last_sec_drawn: i64 = -1
	last_visible := true
	last_paused := false
	was_paused := false
	last_buffering := true
	last_spinner_ms: u64
	backgrounded := false
	finished := false
	play_err := ""

	lifecycle := Exo_Lifecycle {
		m            = &m,
		req          = req,
		position     = &last_position,
		duration     = &last_duration,
		backgrounded = &backgrounded,
		dirty        = &controls.dirty,
	}
	_ = sdl.AddEventWatch(exo_event_watch, &lifecycle)
	defer sdl.RemoveEventWatch(exo_event_watch, &lifecycle)

	active := true
	for active && ui.running {
		free_all(context.temp_allocator)
		now := sdl.GetTicks()

		if target, due := ui.player_take_due_seek(&controls, now); due {
			seek_arg := [1]android.jvalue{{j = android.jlong(target * 1000.0)}}
			m.env->CallVoidMethodA(m.bridge, m.seek_to, raw_data(seek_arg[:]))
			_ = jni_clear_exception(m.env)
			last_position = target
			report_progress(req, last_position, last_duration)
			controls.dirty = true
		}

		if req_id, has_req := ui.take_track_request(&ui.audio_menu); has_req {
			track_auto.user_audio = true
			exo_select_track(&m, m.select_audio, req_id)
			ui.audio_menu.selected = req_id
			controls.dirty = true
		}
		if req_id, has_req := ui.take_track_request(&ui.subtitle_menu); has_req {
			track_auto.user_sub = true
			exo_select_track(&m, m.select_subtitle, req_id)
			ui.subtitle_menu.selected = req_id
			controls.dirty = true
		}

		paused, buffering, ended, has_err, tracks_ver := poll_exo_state(
			&m,
			&last_position,
			&last_duration,
		)
		if paused && !was_paused {
			report_progress(req, last_position, last_duration)
		}
		was_paused = paused

		if tracks_ver != last_tracks_ver {
			last_tracks_ver = tracks_ver
			sync_tracks(&m, &track_auto)
			controls.dirty = true
		}

		if has_err {
			err_str := jni_read_string(m.env, m.env->CallObjectMethod(m.bridge, m.get_error))
			_ = jni_clear_exception(m.env)
			fmt.eprintln("exoplayer error:", err_str)
			delete(err_str)
			play_err = "playback failed"
			active = false
			break
		}
		if ended {
			finished = true
			active = false
			break
		}

		visible := ui.player_controls_visible(controls, paused, buffering, now)
		shown_pos := ui.player_shown_position(controls, last_position)
		sec := i64(shown_pos)
		if visible != last_visible ||
		   paused != last_paused ||
		   buffering != last_buffering ||
		   (visible && sec != last_sec_drawn) {
			controls.dirty = true
		}

		spinner_due := buffering && now - last_spinner_ms >= 33
		if !backgrounded && (controls.dirty || spinner_due) {
			view := ui.Player_View {
				position = shown_pos,
				duration = last_duration,
				paused   = paused,
				loading  = buffering,
				visible  = visible,
			}
			if !ui.draw_player(req.renderer, view) {
				fmt.eprintln("draw_player:", sdl.GetError())
			}
			last_visible = visible
			last_paused = paused
			last_buffering = buffering
			last_sec_drawn = sec
			if buffering {last_spinner_ms = sdl.GetTicks()}
			controls.dirty = false
		}

		wait_ms :=
			backgrounded ? i32(-1) : ui.player_wait_ms(controls, paused, buffering, visible, backgrounded, sdl.GetTicks(), last_spinner_ms, visible_poll_ms = 250)

		event: sdl.Event
		if !sdl.WaitEventTimeout(&event, wait_ms) {continue}
		// Refresh live playback position before handling input (seek or Back exit).
		_, _, _, _, _ = poll_exo_state(&m, &last_position, &last_duration)
		for {
			#partial switch event.type {
			case .QUIT, .TERMINATING:
				ui.running = false
				active = false
			case .WINDOW_EXPOSED,
			     .WINDOW_SHOWN,
			     .WINDOW_RESTORED,
			     .WINDOW_RESIZED,
			     .WINDOW_PIXEL_SIZE_CHANGED,
			     .RENDER_DEVICE_RESET:
				controls.dirty = true
			case .KEY_DOWN:
				key := ui.input_key(event.key.raw, event.key.key)
				action := ui.player_key(
					&controls,
					key,
					event.key.repeat,
					last_position,
					last_duration,
					sdl.GetTicks(),
					was_paused,
				)
				switch action {
				case .None:
				case .Toggle_Pause:
					m.env->CallVoidMethod(m.bridge, m.toggle_pause)
					_ = jni_clear_exception(m.env)
				case .Play:
					m.env->CallVoidMethod(m.bridge, m.resume)
					_ = jni_clear_exception(m.env)
				case .Pause:
					m.env->CallVoidMethod(m.bridge, m.pause)
					_ = jni_clear_exception(m.env)
				case .Back, .Stop:
					active = false
				}
				controls.dirty = true
			case .MOUSE_WHEEL:
				if ui.active_track_menu != nil {
					ui.track_wheel(event.wheel)
					ui.player_show_controls(&controls, sdl.GetTicks())
				}
			case .MOUSE_MOTION, .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
				if x, y, down, click, ok_ptr := ui.pointer_event(&event); ok_ptr {
					toggle, target := ui.player_pointer(
						req.renderer,
						x,
						y,
						down,
						last_duration,
						click,
					)
					if click {
						ui.player_show_controls(&controls, sdl.GetTicks())
						if toggle {
							m.env->CallVoidMethod(m.bridge, m.toggle_pause)
							_ = jni_clear_exception(m.env)
						} else if target >= 0 {
							ui.player_queue_seek_to(&controls, target, sdl.GetTicks())
						}
					}
					controls.dirty = true
				}
			}
			if !active || !sdl.PollEvent(&event) {break}
		}
	}

	if !finished && play_err == "" {
		_, _, _, _, _ = poll_exo_state(&m, &last_position, &last_duration)
	}
	return Result {
		position = last_position,
		duration = last_duration,
		finished = finished,
		err = play_err,
	}
}
