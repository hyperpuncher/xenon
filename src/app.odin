package main

import ui "./browser"
import "./player"
import "./remote"
import "core:fmt"
import sdl "vendor:sdl3"

run_app :: proc(config_path: string = "") -> bool {
	_ = sdl.SetHint(sdl.HINT_RENDER_DRIVER, "opengles2")
	if !sdl.Init({.VIDEO}) {
		fmt.eprintln(sdl.GetError())
		return false
	}
	defer sdl.Quit()

	window: ^sdl.Window
	renderer: ^sdl.Renderer
	if !sdl.CreateWindowAndRenderer(
		"xenon",
		1920,
		1080,
		{.FULLSCREEN, .RESIZABLE, .HIGH_PIXEL_DENSITY},
		&window,
		&renderer,
	) {
		fmt.eprintln(sdl.GetError())
		return false
	}
	defer sdl.DestroyWindow(window)
	defer sdl.DestroyRenderer(renderer)

	_ = sdl.HideCursor()
	if !ui.enable_vsync(renderer) {
		fmt.eprintln("continuing without vsync")
	}

	ui.load_settings()
	if !ui.init(renderer) {
		fmt.eprintln("cannot initialize browser UI")
		return false
	}
	defer ui.close()

	remote.start_progress()
	defer remote.close_progress()

	remote.start_library(config_path)
	defer remote.close_library()

	dirty := true
	last_spinner_ms: u64
	for ui.running {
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

			res := player.play(
				{
					url = media_url,
					start_sec = start_sec,
					subtitles = ext_subs[:],
					renderer = renderer,
				},
			)
			if res.err != "" {
				fmt.eprintln("playback error:", res.err)
				ui.notice = res.err
			}
			remote.save_progress(media_url, res.position, res.finished)
			delete(media_url)

			// Drain stale input events queued while KMS/mpv was active.
			stale: sdl.Event
			for sdl.PollEvent(&stale) {}
			dirty = true
		}

		now := sdl.GetTicks()
		hidden := ui.window_hidden(window)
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
			case .QUIT:
				ui.running = false
			case .WINDOW_EXPOSED,
			     .WINDOW_SHOWN,
			     .WINDOW_RESTORED,
			     .WINDOW_RESIZED,
			     .WINDOW_PIXEL_SIZE_CHANGED:
				dirty = true
			case .WINDOW_MOUSE_ENTER:
				_ = sdl.HideCursor()
			case .KEY_DOWN:
				_ = sdl.HideCursor()
				ui.clear_pointer()
				key := ui.input_key(event.key.raw, event.key.key)
				ui.handle_key(key, event.key.repeat)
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
