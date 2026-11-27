package main

import ui "../browser"
import subs "../subtitles"
import "base:runtime"
import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import sdl "vendor:sdl3"

APP_ID :: "org.hyperpuncher.xenon"
source: string
audio_stream: i32 = -1
running := true
registered: bool
interrupted: i32
test_seconds: f64
pending: enum {
	None,
	Open,
	Seek,
	Pause,
	Resume,
}
pending_position: f64
library_frame_ms: u64
worker_event: u32

// Results remain in their owned slots. The event only interrupts the UI wait.
wake_ui :: proc() {
	event: sdl.Event
	event.type = sdl.EventType(worker_event)
	if !sdl.PushEvent(&event) {fmt.eprintln("worker wake failed:", sdl.GetError())}
}

number :: proc(value: json.Value) -> f64 {
	#partial switch v in value {case json.Float:
		return f64(v); case json.Integer:
		return f64(v)}
	return 0
}

control :: proc(value: json.Value) {
	object, ok := value.(json.Object)
	if !ok {return}
	action, _ := object["action"].(json.String)
	pending_position = number(object["position"])
	if math.is_nan(pending_position) ||
	   math.is_inf(pending_position) ||
	   pending_position < 0 {return}
	switch action {
	case "pause":
		pending = .Pause
	case "resume":
		pending = .Resume
	case "seek":
		pending = .Seek
	case "open", "":
		path, have_path := object["source"].(json.String)
		if !have_path || !strings.has_prefix(string(path), "nfs://") {return}
		delete(source); source = strings.clone(string(path))
		audio_stream = -1
		if audio, supplied := object["audio"]; supplied {audio_stream = i32(number(audio))}
		test_seconds = number(object["testSeconds"])
		pending = .Open
	}
}

app_reply :: proc "c" (_: rawptr, message: rawptr, _: rawptr) -> bool {
	context = runtime.default_context()
	value, err := json.parse(string(LSMessageGetPayload(message)))
	if err != .None {return true}
	defer json.destroy_value(value)
	root, ok := value.(json.Object)
	if !ok {return true}
	if success, found := root["returnValue"].(json.Boolean);
	   found && bool(success) {registered = true}
	if event, found := root["event"].(json.String); found {
		if event == "close" {running = false}
		if event == "relaunch" {raise_window(); control(root["parameters"])}
	}
	return true
}

register_app :: proc() -> bool {
	error: LS_Error
	LSErrorInit(&error)
	defer LSErrorFree(&error)
	token: c.ulong
	return LSCall(
		bus,
		"luna://com.webos.applicationManager/registerApp",
		"{\"id\":\"" + APP_ID + "\"}",
		app_reply,
		nil,
		&token,
		&error,
	)
}

signal_stop :: proc "c" (_: posix.Signal) {sync.atomic_store(&interrupted, 1)}

write_state :: proc(closed: bool = false) {
	title := ""
	if len(ui.visible) > 0 {title = ui.catalog.items[ui.visible[ui.selected]].title}
	data := fmt.aprintf(
		`{{"position":%.3f,"paused":%v,"loaded":%v,"updates":%d,"dropped":%d,"error":%d,"closed":%v,"library":%v,"items":%d,"notice":%q,"selected":%d,"detail":%v,"title":%q,"frame_ms":%d,"season":%d,"visible":%d,"loading":%v,"duration":%.3f,"controls":%v}}` +
		"\n",
		ui.player_shown_position(controls, position),
		paused,
		sync.atomic_load(&status.loaded) != 0,
		sync.atomic_load(&status.updates),
		sync.atomic_load(&status.dropped),
		sync.atomic_load(&status.error),
		closed,
		library_mode,
		len(ui.catalog.items),
		ui.notice,
		ui.selected,
		ui.detail,
		title,
		library_frame_ms,
		ui.season,
		len(ui.visible),
		ui.loading,
		duration,
		controls.visible,
	)
	defer delete(data)
	_ = os.write_entire_file("/tmp/xenon-state.json", data, {.Read_User, .Write_User})
}

main :: proc() {
	log := posix.open("/tmp/xenon.log", {.WRONLY, .CREAT, .TRUNC}, {.IRUSR, .IWUSR})
	if log >=
	   0 {posix.dup2(log, posix.STDOUT_FILENO); posix.dup2(log, posix.STDERR_FILENO); posix.close(log)}
	fmt.eprintln("player uid:", posix.getuid(), "euid:", posix.geteuid())
	if !run() {os.exit(1)}
}

run :: proc() -> bool {
	action := posix.sigaction_t {
		sa_handler = signal_stop,
	}
	if posix.sigaction(.SIGTERM, &action, nil) != .OK ||
	   posix.sigaction(.SIGINT, &action, nil) != .OK {return false}
	if len(os.args) > 1 {
		if value, err := json.parse(os.args[1]); err == .None {
			if root, ok := value.(json.Object); ok {
				if parameters, found := root["parameters"];
				   found {control(parameters)} else {control(value)}
			}
			json.destroy_value(value)
		}
	}
	defer delete(source)
	library_mode = source == ""
	_ = sdl.SetHint(sdl.HINT_VIDEO_DRIVER, "wayland")
	_ = sdl.SetAppMetadata("Xenon", "0.1.0", APP_ID)
	if !start_bus(APP_ID) {return false}
	window: ^sdl.Window
	renderer: ^sdl.Renderer
	ui_initialized: bool
	defer {
		_ = stop_player()
		close_progress()
		write_state(true)
		if ui_initialized {ui.close()}
		if library_mode {close_library()}
		if renderer != nil {sdl.DestroyRenderer(renderer)}
		close_tv_cursor()
		close_window()
		close_bus()
		if window != nil {sdl.DestroyWindow(window)}
		sdl.Quit()
		fmt.eprintln("native cleanup completed")
	}
	path, path_error := os.get_executable_path(context.allocator)
	if path_error != nil {return false}
	defer delete(path)
	if os.chdir(filepath.dir(path)) != nil {return false}
	alias := fmt.aprintf("%s/lib/libwayland-egl.so.1", filepath.dir(path))
	defer delete(alias)
	if os.exists("/usr/lib/libwayland-egl.so.0") && !os.exists(alias) {
		if err := os.symlink("/usr/lib/libwayland-egl.so.0", alias); err != nil {return false}
	}
	if !register_app() {return false}
	started := sdl.GetTicks()
	for !registered && sdl.GetTicks() - started < 3000 {poll_services(); sdl.Delay(10)}
	if !registered {fmt.eprintln("app registration failed"); return false}
	if !sdl.Init({.VIDEO}) {fmt.eprintln(sdl.GetError()); return false}
	window = create_window()
	if window == nil {fmt.eprintln(sdl.GetError()); return false}
	if !open_tv_cursor() {fmt.eprintln("system cursor:", sdl.GetError())}
	properties := sdl.GetWindowProperties(window)
	if !attach_window(
		APP_ID,
		sdl.GetPointerProperty(properties, sdl.PROP_WINDOW_WAYLAND_DISPLAY_POINTER, nil),
		sdl.GetPointerProperty(properties, sdl.PROP_WINDOW_WAYLAND_SURFACE_POINTER, nil),
	) {fmt.eprintln("window role failed"); return false}
	renderer = sdl.CreateRenderer(window, "opengles2")
	if renderer == nil {fmt.eprintln(sdl.GetError()); return false}
	if !ui.enable_vsync(renderer) {return false}
	window_w, window_h, pixel_w, pixel_h, output_w, output_h: c.int
	if !sdl.GetWindowSize(window, &window_w, &window_h) ||
	   !sdl.GetWindowSizeInPixels(window, &pixel_w, &pixel_h) ||
	   !sdl.GetRenderOutputSize(
			   renderer,
			   &output_w,
			   &output_h,
		   ) {fmt.eprintln(sdl.GetError()); return false}
	fmt.printf(
		"graphics window=%dx%d pixels=%dx%d renderer=%dx%d\n",
		window_w,
		window_h,
		pixel_w,
		pixel_h,
		output_w,
		output_h,
	)
	if panel_size != ([2]i32{}) &&
	   (pixel_w != panel_size[0] ||
			   pixel_h != panel_size[1] ||
			   output_w != panel_size[0] ||
			   output_h != panel_size[1]) {
		fmt.eprintln("native panel resolution was not applied to the render buffer")
		return false
	}
	// The hardware video plane is behind this transparent SDL surface.
	if !sdl.SetRenderDrawColor(renderer, 0, 0, 0, 0) ||
	   !sdl.RenderClear(renderer) ||
	   !sdl.RenderPresent(renderer) {return false}
	ui_initialized = true
	if !ui.init(renderer) {fmt.eprintln(sdl.GetError()); return false}
	ui.load_settings()
	worker_event = sdl.RegisterEvents(1)
	if worker_event ==
	   0 {fmt.eprintln("cannot register worker event:", sdl.GetError()); return false}
	start_progress()
	if library_mode {
		start_library()
		library_dirty = true
	}
	last_state, last_animation_frame, last_controls_frame, last_progress_save: u64
	begun := sdl.GetTicks()
	state_dirty := true
	for running && !window_closing && window_visible && sync.atomic_load(&interrupted) == 0 {
		poll_services()
		if library_mode {poll_library(renderer)}
		switch pending {
		case .Open:
			paused = false
			start_player(pending_position)
			if library_mode {clear_video_surface(renderer)}
		case .Seek:
			seek_player(pending_position)
		case .Pause:
			set_paused(true)
		case .Resume:
			set_paused(false)
		case .None:
		}
		ui_dirty := session == nil ? library_dirty : controls.dirty
		state_dirty = state_dirty || pending != .None || ui_dirty
		pending = .None
		// Luna and Wayland still need service polling; no extra service thread.
		wait_now := sdl.GetTicks()
		wait_ms: i32 = 100
		if session != nil &&
		   (!paused || !bound || controls.seek_pending || seeking_decoder) {wait_ms = 10}
		if session == nil &&
		   ui.spinner_visible {wait_ms = min(wait_ms, i32(max(i64(0), 33 - i64(wait_now - last_animation_frame))))}
		if state_dirty {wait_ms = min(wait_ms, i32(max(i64(0), 250 - i64(wait_now - last_state))))}
		if ui_dirty {wait_ms = 0}
		event: sdl.Event
		if sdl.WaitEventTimeout(&event, wait_ms) {
			state_dirty = true
			for {
				#partial switch event.type {
				case .QUIT:
					running = false
				case .KEY_DOWN:
					_ = ui.set_pointer(renderer, -1, -1, false)
					handle_remote(ui.input_key(event.key.raw, event.key.key), event.key.repeat)
				case .MOUSE_WHEEL:
					if session != nil && (ui.subtitle_menu.open || ui.audio_menu.open) {
						ui.track_wheel(event.wheel)
						show_controls()
					} else if session == nil && library_mode {
						ui.library_wheel(event.wheel)
						library_dirty = true
					}
				case .MOUSE_MOTION:
					handle_pointer(
						renderer,
						event.motion.x,
						event.motion.y,
						.LEFT in event.motion.state,
						false,
					)
				case .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
					if event.button.button == sdl.BUTTON_LEFT {
						handle_pointer(
							renderer,
							event.button.x,
							event.button.y,
							event.button.down,
							event.button.down,
						)
					}
				case .WINDOW_MOUSE_LEAVE:
					_ = ui.set_pointer(renderer, -1, -1, false)
					library_dirty, controls.dirty = true, true
				}
				if !sdl.PollEvent(&event) {break}
			}
		}
		if library_mode && ui.play_request != "" {
			delete(source); source = nfs_media_url(ui.play_request)
			ui.play_request = ""
			ui.notice = ""
			play_error = ""
			paused = false
			audio_stream = -1
			start_player(ui.play_start)
			clear_video_surface(renderer)
		}
		if session != nil && ui.audio_menu.request != -2 {
			index := ui.audio_menu.request
			ui.audio_menu.request = -2
			change_audio(index)
		}
		if session != nil && ui.subtitle_menu.request != -2 {
			index := ui.subtitle_menu.request
			ui.subtitle_menu.request = -2
			change_subtitle(index)
		}
		if session != nil && running {
			poll_player()
			if library_mode && !running {
				if stop_player() {running = true; ui.notice = play_error; library_dirty = true}
			}
		}
		if session != nil && running {
			now := sdl.GetTicks()
			buffering :=
				controls.seek_pending ||
				seeking_decoder ||
				temporarily_playing ||
				sync.atomic_load(&status.loaded) == 0 ||
				(!paused && (sync.atomic_load(&status.frame_ns) < 0 || now - progress_at >= 1500))
			if sync.atomic_load(&status.frame_ns) >= 0 {
				changed, ok := subs.update(&ui.subtitle_overlay, renderer, watch_position)
				if !ok {fmt.eprintln("subtitle texture failed"); return false}
				controls.dirty = controls.dirty || changed
			}
			visible := ui.player_controls_visible(controls, paused, buffering, now)
			if controls.dirty ||
			   visible != controls.visible ||
			   (visible && now - last_controls_frame >= (buffering ? 33 : 250)) {
				if !ui.draw_player(
					renderer,
					{
						ui.player_shown_position(controls, position),
						duration,
						paused,
						buffering,
						visible,
					},
				) {fmt.eprintln(sdl.GetError()); return false}
				controls.visible = visible
				controls.dirty = false
				last_controls_frame = now
			}
		}
		if library_mode &&
		   session == nil &&
		   running &&
		   (library_dirty || (ui.spinner_visible && sdl.GetTicks() - last_animation_frame >= 33)) {
			frame_started := sdl.GetTicks()
			if !ui.draw(renderer) {fmt.eprintln(sdl.GetError()); return false}
			library_frame_ms = sdl.GetTicks() - frame_started
			state_dirty = true
			submit_artwork()
			last_animation_frame = sdl.GetTicks()
			library_dirty = false
		}
		if session != nil && sdl.GetTicks() - last_progress_save >= 15000 {
			save_playback_progress()
			last_progress_save = sdl.GetTicks()
		}
		if (state_dirty || session != nil) && sdl.GetTicks() - last_state >= 250 {
			write_state(); last_state = sdl.GetTicks(); state_dirty = false
		}
		if test_seconds > 0 && f64(sdl.GetTicks() - begun) / 1000 >= test_seconds {running = false}
	}
	if play_error != "" {fmt.eprintln(play_error)}
	return play_error == ""
}
