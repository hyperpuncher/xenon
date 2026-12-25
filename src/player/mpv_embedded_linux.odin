#+build linux:default
package player

import ui "../browser"
import "core:c"
import "core:fmt"
import "core:strings"
import "core:sync"
import sdl "vendor:sdl3"

@(private = "file")
mpv_wakeup_event: sdl.EventType
@(private = "file")
mpv_render_event: sdl.EventType
@(private = "file")
mpv_render_pending: bool

@(private = "file")
mpv_gl_get_proc_address :: proc "c" (_: rawptr, name: cstring) -> rawptr {
	return rawptr(sdl.GL_GetProcAddress(name))
}

@(private = "file")
mpv_on_wakeup :: proc "c" (_: rawptr) {
	if u32(mpv_wakeup_event) == 0 {return}
	ev: sdl.Event
	ev.type = mpv_wakeup_event
	_ = sdl.PushEvent(&ev)
}

@(private = "file")
mpv_on_render_update :: proc "c" (_: rawptr) {
	sync.atomic_store(&mpv_render_pending, true)
	if u32(mpv_render_event) == 0 {return}
	ev: sdl.Event
	ev.type = mpv_render_event
	_ = sdl.PushEvent(&ev)
}

@(private)
is_gl_renderer :: proc(renderer: ^sdl.Renderer) -> bool {
	name := sdl.GetRendererName(renderer)
	if name == nil {return false}
	s := string(name)
	return s == "opengl" || s == "opengles2"
}


// Render libmpv directly into xenon's single SDL3/GLES2 window.
@(private)
play_embedded :: proc(mpv: ^MPV_Handle, req: Request, url_cstr: cstring) -> Result {
	res := Result {
		position = -1,
	}
	renderer := req.renderer
	if u32(mpv_wakeup_event) == 0 {
		base := sdl.RegisterEvents(2)
		if base != 0 {
			mpv_wakeup_event = sdl.EventType(base)
			mpv_render_event = sdl.EventType(base + 1)
		}
	}
	sync.atomic_store(&mpv_render_pending, false)

	_ = sdl.FlushRenderer(renderer)
	window := sdl.GetRenderWindow(renderer)
	wl_display: rawptr
	if window != nil {
		wl_display = sdl.GetPointerProperty(
			sdl.GetWindowProperties(window),
			sdl.PROP_WINDOW_WAYLAND_DISPLAY_POINTER,
			nil,
		)
	}
	api_type := cstring("opengl")
	gl_init := MPV_OpenGL_Init_Params {
		get_proc_address = mpv_gl_get_proc_address,
	}
	params := [4]MPV_Render_Param {
		{type = .API_TYPE, data = rawptr(api_type)},
		{type = .OPENGL_INIT_PARAMS, data = &gl_init},
		wl_display != nil ? {type = .WL_DISPLAY, data = wl_display} : {type = .INVALID},
		{type = .INVALID},
	}
	render_ctx: ^MPV_Render_Context
	if err := mpv_render_context_create(&render_ctx, mpv, raw_data(params[:])); err < 0 {
		res.err = strings.clone(string(mpv_error_string(err)))
		return res
	}
	defer {
		mpv_set_wakeup_callback(mpv, nil, nil)
		mpv_render_context_set_update_callback(render_ctx, nil, nil)
		_ = sdl.FlushRenderer(renderer)
		mpv_render_context_free(render_ctx)
		_ = sdl.FlushRenderer(renderer)
	}

	mpv_render_context_set_update_callback(render_ctx, mpv_on_render_update, nil)
	mpv_set_wakeup_callback(mpv, mpv_on_wakeup, nil)
	mpv_cmd(mpv, "loadfile", url_cstr)

	controls := ui.Player_Controls {
		dirty = true,
	}
	last_osd_sec: i64 = -1
	last_spinner_ms: u64 = 0
	started, paused := false, false

	for ui.running {
		free_all(context.temp_allocator)
		now := sdl.GetTicks()
		hidden := ui.window_hidden(window)
		buffering := !started
		visible := ui.player_controls_visible(controls, paused, buffering, now)
		wait_ms: i32 =
			sync.atomic_load(&mpv_render_pending) ? 0 : ui.player_wait_ms(controls, paused, buffering, visible, hidden, now, last_spinner_ms)

		event: sdl.Event
		if sdl.WaitEventTimeout(&event, wait_ms) {
			now = sdl.GetTicks()
			for {
				#partial switch event.type {
				case .QUIT:
					ui.running = false
					mpv_cmd(mpv, "stop")
				case .WINDOW_EXPOSED,
				     .WINDOW_SHOWN,
				     .WINDOW_RESTORED,
				     .WINDOW_RESIZED,
				     .WINDOW_PIXEL_SIZE_CHANGED:
					controls.dirty = true
				case .WINDOW_MOUSE_ENTER:
					_ = sdl.HideCursor()
				case .KEY_DOWN:
					_ = sdl.HideCursor()
					ui.clear_pointer()
					key := ui.input_key(event.key.raw, event.key.key)
					if (key == sdl.K_F || key == sdl.K_F11) && !event.key.repeat && window != nil {
						is_fs := .FULLSCREEN in sdl.GetWindowFlags(window)
						_ = sdl.SetWindowFullscreen(window, !is_fs)
						controls.dirty = true
					} else if key == sdl.K_Q && !event.key.repeat {
						mpv_cmd(mpv, "stop")
					} else {
						action := ui.player_key(
							&controls,
							key,
							event.key.repeat,
							res.position,
							res.duration,
							now,
							paused,
						)
						apply_player_action(mpv, action)
					}
				case .MOUSE_WHEEL:
					if ui.active_track_menu != nil {
						ui.track_wheel(event.wheel)
						ui.player_show_controls(&controls, now)
					}
				case .MOUSE_MOTION, .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
					if event.type == .MOUSE_MOTION {
						if event.motion.xrel == 0 && event.motion.yrel == 0 {break}
						_ = sdl.ShowCursor()
						ui.player_show_controls(&controls, now)
					}
					if x, y, down, click, ok := ui.pointer_event(&event); ok {
						toggle, target := ui.player_pointer(
							renderer,
							x,
							y,
							down,
							res.duration,
							click,
						)
						if click && toggle {
							mpv_cmd(mpv, "cycle", "pause")
						} else if click && target >= 0 {
							ui.player_queue_seek_to(&controls, target, now)
						}
						controls.dirty = true
					}
				case .WINDOW_MOUSE_LEAVE:
					ui.clear_pointer()
					controls.dirty = true
				}
				if !sdl.PollEvent(&event) {break}
			}
		}

		for {
			ev := mpv_wait_event(mpv, 0)
			if ev == nil || ev.event_id == .NONE {break}
			if handle_mpv_event(mpv, ev, req, &res, &controls, &started, &paused, true) {
				return res
			}
		}

		apply_track_requests(mpv, &controls)

		now = sdl.GetTicks()
		if started {
			if target, due := ui.player_take_due_seek(&controls, now); due {
				if mpv_cmd(mpv, "seek", fmt.ctprintf("%.3f", target), "absolute") >= 0 {
					res.position = target
					report_progress(req, res.position, res.duration)
				}
			}
		}

		want_video := false
		if sync.atomic_exchange(&mpv_render_pending, false) {
			flags := mpv_render_context_update(render_ctx)
			want_video = (flags & MPV_RENDER_UPDATE_FRAME) != 0
		}

		hidden = ui.window_hidden(window)
		buffering = !started
		visible = ui.player_controls_visible(controls, paused, buffering, now)
		shown_pos := ui.player_shown_position(controls, res.position)
		cur_sec := i64(shown_pos)
		spinner_tick := buffering && now - last_spinner_ms >= 33
		need_draw :=
			want_video ||
			controls.dirty ||
			visible != controls.visible ||
			spinner_tick ||
			(visible && cur_sec != last_osd_sec)

		if !hidden && need_draw {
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
			if started {
				_ = sdl.FlushRenderer(renderer)
				out_w, out_h: c.int
				_ = sdl.GetRenderOutputSize(renderer, &out_w, &out_h)
				fbo := MPV_OpenGL_FBO {
					fbo = 0,
					w   = out_w,
					h   = out_h,
				}
				flip_y: c.int = 1
				rparams := [3]MPV_Render_Param {
					{type = .OPENGL_FBO, data = &fbo},
					{type = .FLIP_Y, data = &flip_y},
					{type = .INVALID},
				}
				_ = mpv_render_context_render(render_ctx, raw_data(rparams[:]))
				_ = sdl.FlushRenderer(renderer)
				if visible || buffering {
					_ = ui.draw_player(renderer, view, clear_background = false)
				} else {
					_ = sdl.RenderPresent(renderer)
				}
				mpv_render_context_report_swap(render_ctx)
			} else {
				_ = ui.draw_player(renderer, view)
			}
		}
	}
	mpv_cmd(mpv, "stop")
	return res
}
