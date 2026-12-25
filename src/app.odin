package main

import ui "./browser"
import "./player"
import "./remote"
import "base:runtime"
import "core:fmt"
import "core:sync"
import sdl "vendor:sdl3"

@(private = "file")
app_backgrounded: bool
@(private = "file")
app_resumed: bool

@(private = "file")
app_event_filter :: proc "c" (_: rawptr, event: ^sdl.Event) -> bool {
	if event == nil {return true}
	#partial switch event.type {
	case .TERMINATING:
		context = runtime.default_context()
		ui.running = false
	case .WILL_ENTER_BACKGROUND, .DID_ENTER_BACKGROUND:
		sync.atomic_store(&app_backgrounded, true)
	case .WILL_ENTER_FOREGROUND:
		sync.atomic_store(&app_backgrounded, false)
	case .DID_ENTER_FOREGROUND:
		sync.atomic_store(&app_backgrounded, false)
		sync.atomic_store(&app_resumed, true)
	}
	return true
}

run_app :: proc(config_path: string = "") -> bool {
	ui.running = true
	sync.atomic_store(&app_backgrounded, false)
	sync.atomic_store(&app_resumed, false)
	_ = sdl.SetHint(sdl.HINT_RENDER_DRIVER, "opengles2")
	when ODIN_PLATFORM_SUBTARGET == .Android {
		_ = sdl.SetHint(sdl.HINT_ANDROID_TRAP_BACK_BUTTON, "1")
		_ = sdl.SetHint(sdl.HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight")
	}
	if !sdl.Init({.VIDEO}) {
		fmt.eprintln(sdl.GetError())
		return false
	}
	defer sdl.Quit()

	window: ^sdl.Window
	renderer: ^sdl.Renderer
	window_flags := sdl.WindowFlags{.FULLSCREEN, .RESIZABLE, .HIGH_PIXEL_DENSITY}
	when ODIN_PLATFORM_SUBTARGET == .Android {
		sdl.SetEventFilter(app_event_filter, nil)
		// Must be set after SDL_Init(.VIDEO) and paired with .TRANSPARENT so EGL_EXT_present_opaque
		// keeps the SDL3 GLES2 surface translucent over ExoPlayer's SurfaceView.
		_ = sdl.GL_SetAttribute(
			.CONTEXT_PROFILE_MASK,
			i32(transmute(u32)sdl.GL_CONTEXT_PROFILE_ES),
		)
		_ = sdl.GL_SetAttribute(.CONTEXT_MAJOR_VERSION, 2)
		_ = sdl.GL_SetAttribute(.CONTEXT_MINOR_VERSION, 0)
		_ = sdl.GL_SetAttribute(.RED_SIZE, 8)
		_ = sdl.GL_SetAttribute(.GREEN_SIZE, 8)
		_ = sdl.GL_SetAttribute(.BLUE_SIZE, 8)
		_ = sdl.GL_SetAttribute(.ALPHA_SIZE, 8)
		window_flags = {.OPENGL, .FULLSCREEN, .TRANSPARENT}
	}
	if !sdl.CreateWindowAndRenderer("xenon", 1920, 1080, window_flags, &window, &renderer) {
		fmt.eprintln(sdl.GetError())
		return false
	}
	defer sdl.DestroyWindow(window)
	defer sdl.DestroyRenderer(renderer)

	_ = sdl.HideCursor()
	if !ui.enable_vsync(renderer) {
		fmt.eprintln("continuing without vsync")
	}

	ui.text_input_window = window
	defer ui.text_input_window = nil
	ui.load_settings(config_path)
	if !ui.init(renderer) {
		fmt.eprintln("cannot initialize browser UI")
		return false
	}
	defer ui.close()

	remote.start_progress()
	defer remote.close_progress()

	remote.start_library()
	defer remote.close_library()

	dirty := true
	last_spinner_ms: u64
	for ui.running {
		if sync.atomic_exchange(&app_resumed, false) {
			_ = remote.request_refresh()
			dirty = true
		}
		if remote.poll_library(renderer) {
			dirty = true
		}

		if ui.play_request != "" {
			media_url := remote.media_url(ui.play_request)
			ext_subs := remote.find_subtitles(ui.play_request)
			defer remote.destroy_subtitles(&ext_subs)
			start_sec := ui.play_start
			ui.play_request = ""
			ui.notice = ""
			remote.submit_artwork(false)

			save_playback :: proc(data: rawptr, position: f64, finished: bool) {
				url := (cast(^string)data)^
				remote.save_progress(url, position, finished)
			}
			res := player.play(
				{
					url = media_url,
					export_url = remote.export_url(),
					start_sec = start_sec,
					subtitles = ext_subs[:],
					renderer = renderer,
					save_progress = save_playback,
					progress_data = &media_url,
				},
			)
			if res.err != "" {
				fmt.eprintln("playback error:", res.err)
				ui.notice = res.err
			}
			remote.save_progress(media_url, res.position, res.finished)
			delete(media_url)
			_ = remote.request_refresh()

			// Drain stale input events queued while KMS/mpv was active.
			stale: sdl.Event
			for sdl.PollEvent(&stale) {}
			dirty = true
		}

		now := sdl.GetTicks()
		hidden := sync.atomic_load(&app_backgrounded) || ui.window_hidden(window)
		spinner_due := ui.spinner_visible && now - last_spinner_ms >= 33
		if !hidden && (dirty || spinner_due) {
			if !ui.draw(renderer) {
				fmt.eprintln(sdl.GetError())
				return false
			}
			remote.submit_artwork()
			if ui.spinner_visible {last_spinner_ms = sdl.GetTicks()}
			dirty = false
		}

		wait_ms: i32 = -1
		if ui.spinner_visible && !hidden {
			elapsed := sdl.GetTicks() - last_spinner_ms
			wait_ms = elapsed >= 33 ? 0 : i32(33 - elapsed)
		}

		event: sdl.Event
		if !sdl.WaitEventTimeout(&event, wait_ms) {
			continue
		}
		for {
			#partial switch event.type {
			case .QUIT, .TERMINATING:
				ui.running = false
			case .WILL_ENTER_BACKGROUND, .DID_ENTER_BACKGROUND:
				sync.atomic_store(&app_backgrounded, true)
			case .WINDOW_RESTORED:
				_ = remote.request_refresh()
				dirty = true
			case .WINDOW_EXPOSED,
			     .WINDOW_SHOWN,
			     .WINDOW_RESIZED,
			     .WINDOW_PIXEL_SIZE_CHANGED,
			     .RENDER_DEVICE_RESET:
				dirty = true
			case .WINDOW_MOUSE_ENTER:
				_ = sdl.HideCursor()
			case .TEXT_INPUT:
				ui.handle_text_input(string(event.text.text))
				dirty = true
			case .KEY_DOWN:
				_ = sdl.HideCursor()
				ui.clear_pointer()
				key := ui.input_key(event.key.raw, event.key.key)
				when ODIN_PLATFORM_SUBTARGET == .Android {
					if key == sdl.K_AC_BACK &&
					   !event.key.repeat &&
					   !ui.nfs_dialog_open() &&
					   !ui.settings_open &&
					   !ui.detail &&
					   ui.series_index < 0 &&
					   ui.focus != .Sort &&
					   ui.focus != .Settings {
						ui.running = false
						break
					}
				}
				ctrl := (event.key.mod & sdl.KMOD_CTRL) != {}
				ui.handle_key(key, event.key.repeat, ctrl)
				dirty = true
			case .MOUSE_WHEEL:
				ui.library_wheel(event.wheel)
				dirty = true
			case .MOUSE_MOTION, .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
				if event.type == .MOUSE_MOTION {
					if event.motion.xrel == 0 && event.motion.yrel == 0 {break}
					_ = sdl.ShowCursor()
				}
				if x, y, down, click, ok := ui.pointer_event(&event); ok {
					ui.library_pointer(renderer, x, y, down, click)
					dirty = true
				}
			case .WINDOW_MOUSE_LEAVE:
				ui.clear_pointer()
				dirty = true
			}
			if !sdl.PollEvent(&event) {break}
		}
	}
	return !ui.layout_failed
}
