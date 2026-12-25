package browser

import clay "../../vendor/clay"
import subs "../subtitles"
import "core:fmt"
import sdl "vendor:sdl3"

PLAYER_SEEK_SETTLE_MS :: 500
PLAYER_CONTROLS_TIMEOUT_MS :: 3000
PLAYER_SEEK_STEP_SECONDS :: 10.0

Player_View :: struct {
	position, duration:       f64,
	paused, loading, visible: bool,
}

Player_Action :: enum {
	None,
	Toggle_Pause,
	Play,
	Pause,
	Back,
	Stop,
}

Player_Controls :: struct {
	until:        u64,
	visible:      bool,
	dirty:        bool,
	seek_pending: bool,
	seek_target:  f64,
	seek_at:      u64,
}
player_fade_texture: ^sdl.Texture

time_label :: proc(seconds: f64) -> string {
	if seconds < 0 {return "--:--"}
	value := i64(seconds)
	if value >=
	   3600 {return fmt.tprintf("%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)}
	return fmt.tprintf("%d:%02d", value / 60, value % 60)
}

clock_label :: proc() -> string {
	now: sdl.Time
	local: sdl.DateTime
	if !sdl.GetCurrentTime(&now) || !sdl.TimeToDateTime(now, &local, true) {return ""}
	return fmt.tprintf("%02d:%02d", local.hour, local.minute)
}

// Leave a small interval before EOF so a seek can still produce a frame.
seek_position :: proc(position, offset, duration: f64) -> f64 {
	if duration <= 0 {return position}
	return clamp(position + offset, 0, max(0, duration - 0.1))
}

player_show_controls :: proc(c: ^Player_Controls, now: u64) {
	c.until = now + PLAYER_CONTROLS_TIMEOUT_MS
	c.dirty = true
}

player_hide_controls :: proc(c: ^Player_Controls) {
	c.until = 0
	c.dirty = true
}

player_controls_visible :: proc(c: Player_Controls, paused, buffering: bool, now: u64) -> bool {
	return paused || buffering || c.seek_pending || active_track_menu != nil || now < c.until
}

player_wait_ms :: proc(
	c: Player_Controls,
	paused, buffering, visible, hidden: bool,
	now, last_spinner_ms: u64,
	visible_poll_ms: u64 = 0,
) -> i32 {
	if !hidden && c.dirty {return 0}
	wait_ms: i32 = -1
	clamp_wait :: proc(cur: ^i32, ms: u64) {
		v := i32(min(ms, u64(max(i32))))
		if cur^ < 0 || v < cur^ {cur^ = v}
	}
	if buffering && !hidden {
		elapsed := now - last_spinner_ms
		clamp_wait(&wait_ms, elapsed >= 33 ? 0 : 33 - elapsed)
	}
	if c.seek_pending {
		elapsed := now - c.seek_at
		clamp_wait(
			&wait_ms,
			elapsed >= PLAYER_SEEK_SETTLE_MS ? 0 : PLAYER_SEEK_SETTLE_MS - elapsed,
		)
	}
	if visible && !paused && !buffering && !c.seek_pending && active_track_menu == nil {
		clamp_wait(&wait_ms, c.until > now ? c.until - now : 0)
	}
	if visible && !paused && !hidden && visible_poll_ms > 0 {
		clamp_wait(&wait_ms, visible_poll_ms)
	}
	return wait_ms
}

player_shown_position :: proc(c: Player_Controls, position: f64) -> f64 {
	return c.seek_pending ? c.seek_target : max(0, position)
}

player_queue_seek_to :: proc(c: ^Player_Controls, target: f64, now: u64) {
	c.seek_target = target
	c.seek_pending = true
	c.seek_at = now
	player_show_controls(c, now)
}

player_take_due_seek :: proc(c: ^Player_Controls, now: u64) -> (target: f64, ok: bool) {
	if !c.seek_pending || now - c.seek_at < PLAYER_SEEK_SETTLE_MS {return 0, false}
	c.seek_pending = false
	return c.seek_target, true
}

player_key :: proc(
	c: ^Player_Controls,
	key: sdl.Keycode,
	repeated: bool,
	position, duration: f64,
	now: u64,
	paused: bool = false,
) -> Player_Action {
	if track_key(key, repeated) {
		player_show_controls(c, now)
		return .None
	}
	action: Player_Action
	switch key {
	case sdl.K_MEDIA_STOP:
		return repeated ? .None : .Stop
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		if repeated {return .None}
		if !paused && now < c.until {
			player_hide_controls(c)
			return .None
		}
		return .Back
	case sdl.K_I:
		if !repeated {
			if now < c.until {player_hide_controls(c)} else {player_show_controls(c, now)}
		}
		return .None
	case sdl.K_RETURN, sdl.K_KP_ENTER, sdl.K_SPACE, sdl.K_MEDIA_PLAY_PAUSE:
		action = .Toggle_Pause
	case sdl.K_MEDIA_PLAY:
		action = .Play
	case sdl.K_MEDIA_PAUSE:
		action = .Pause
	case sdl.K_LEFT, sdl.K_MEDIA_REWIND, sdl.K_RIGHT, sdl.K_MEDIA_FAST_FORWARD:
		backward := key == sdl.K_LEFT || key == sdl.K_MEDIA_REWIND
		offset := backward ? -PLAYER_SEEK_STEP_SECONDS : PLAYER_SEEK_STEP_SECONDS
		base := c.seek_pending ? c.seek_target : position
		target := seek_position(base, offset, duration)
		if target != base || c.seek_pending {
			player_queue_seek_to(c, target, now)
			return .None
		}
	}
	player_show_controls(c, now)
	return repeated ? .None : action
}

// Smooth, dithered fade. Tile at pixel scale to avoid visible bands.
PLAYER_FADE_HEIGHT :: 320
PLAYER_FADE_ALPHA :: 204 // 80% black.

player_fade_curve :: proc(t: f32) -> f32 {return t * t * (3 - 2 * t)}

player_fade :: proc(renderer: ^sdl.Renderer) -> bool {
	height :: PLAYER_FADE_HEIGHT
	if player_fade_texture == nil {
		pixels: [8 * height][4]u8
		quad := [4]u8{0, 2, 3, 1}
		for y in 0 ..< height {
			t := f32(y) / f32(height - 1)
			alpha := player_fade_curve(t) * 255
			for x in 0 ..< 8 {
				value: u8
				for bit in u32(0) ..< 3 {
					index := ((x >> bit) & 1) | (((y >> bit) & 1) << 1)
					value = value * 4 + quad[index]
				}
				threshold := (f32(value) + 0.5) / 64
				pixels[y * 8 + x][3] = u8(clamp(alpha + threshold, 0, 255))
			}
		}
		texture := sdl.CreateTexture(renderer, .RGBA32, .STATIC, 8, i32(height))
		if texture == nil {return false}
		player_fade_texture = texture
		if !sdl.UpdateTexture(texture, nil, raw_data(pixels[:]), 8 * 4) ||
		   !sdl.SetTextureBlendMode(texture, sdl.BLENDMODE_BLEND) ||
		   !sdl.SetTextureAlphaMod(texture, PLAYER_FADE_ALPHA) ||
		   !sdl.SetTextureScaleMode(texture, .NEAREST) {return false}
	}
	rect := sdl.FRect{0, 1080 - height, 1920, height}
	return sdl.RenderTextureTiled(renderer, player_fade_texture, nil, 1, &rect)
}

// Update subtitle controls and report the hovered native player action.
player_pointer :: proc(
	renderer: ^sdl.Renderer,
	x, y: f32,
	down: bool,
	duration: f64,
	click: bool = false,
) -> (
	toggle: bool,
	target: f64,
) {
	if !set_pointer(renderer, x, y, down) {return false, -1}
	if track_pointer(click) {return false, -1}
	if clay.PointerOver(clay.ID("player-toggle")) {return true, -1}
	if duration <= 0 || !clay.PointerOver(clay.ID("player-seek")) {return false, -1}
	box := clay.GetElementData(clay.ID("player-seek")).boundingBox
	if box.width <= 0 {return false, -1}
	fraction := (clay.GetPointerState().position[0] - box.x) / box.width
	return false, seek_position(0, f64(fraction) * duration, duration)
}

draw_player :: proc(
	renderer: ^sdl.Renderer,
	view: Player_View,
	draw_background: bool = true,
	clear_background: bool = true,
) -> bool {
	defer free_all(context.temp_allocator)
	if !update_text_scale(renderer) {return false}
	if !sdl.SetRenderDrawBlendMode(renderer, sdl.BLENDMODE_BLEND) {return false}
	if draw_background {
		if clear_background {
			if !sdl.SetRenderDrawColor(renderer, 0, 0, 0, 0) ||
			   !sdl.RenderClear(renderer) {return false}
		}
		if view.visible && !player_fade(renderer) {return false}
	}
	if !subs.draw(&subtitle_overlay, renderer) {return false}
	return render_commands(renderer, player_layout(renderer, view))
}

player_layout :: proc(
	renderer: ^sdl.Renderer,
	view: Player_View,
) -> clay.ClayArray(clay.RenderCommand) {
	clay.BeginLayout()
	if clay.UI(clay.ID("player"))(
	{
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingGrow()},
			padding = {72, 72, 64, 64},
			childAlignment = {y = .Bottom},
		},
	},
	) {
		if view.loading {centered_spinner(renderer)}
		if view.visible {
			if clay.UI(clay.ID("player-clock"))(
			{
				floating = {
					attachTo = .Parent,
					attachment = {element = .RightTop, parent = .RightTop},
					offset = {-100, 64},
				},
			},
			) {label(clock_label(), 1, TEXT, .None)}
			if clay.UI(clay.ID("player-controls"))(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingFixed(112)},
					padding = clay.PaddingAll(28),
					childGap = 24,
					childAlignment = {y = .Center},
				},
			},
			) {
				icon := icon_texture(renderer, view.paused ? .Play : .Pause)
				if clay.UI(clay.ID("player-toggle"))(
				{
					layout = {
						sizing = {clay.SizingFixed(56), clay.SizingFixed(56)},
						padding = clay.PaddingAll(8),
					},
					backgroundColor = clay.PointerOver(clay.ID("player-toggle")) ? FOCUS : clay.Color{},
					cornerRadius = clay.CornerRadiusAll(28),
				},
				) {art(icon, 40, 40)}
				label(time_label(view.position), 1, TEXT, .None)
				if clay.UI(clay.ID("player-seek"))(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFixed(56)},
						childAlignment = {y = .Center},
					},
				},
				) {
					if clay.UI(clay.ID("player-progress"))(
					{
						layout = {
							sizing = {
								clay.SizingGrow(),
								clay.SizingFixed(
									clay.PointerOver(clay.ID("player-seek")) ? 12 : 8,
								),
							},
						},
						backgroundColor = {100, 100, 100, 255},
						cornerRadius = clay.CornerRadiusAll(4),
					},
					) {
						if view.duration > 0 && view.position > 0 {
							if clay.UI()(
							{
								layout = {
									sizing = {
										clay.SizingPercent(
											f32(clamp(view.position / view.duration, 0, 1)),
										),
										clay.SizingGrow(),
									},
								},
								backgroundColor = TEXT,
								cornerRadius = clay.CornerRadiusAll(4),
							},
							) {}
						}
					}
				}
				label(time_label(view.duration > 0 ? view.duration : -1), 1, MUTED, .None)
				if len(audio_menu.options) > 0 {
					id := clay.ID("player-audio")
					if clay.UI(id)(
					{
						layout = {
							sizing = {clay.SizingFixed(56), clay.SizingFixed(56)},
							padding = clay.PaddingAll(8),
						},
						backgroundColor = pressed(id) ? MUTED : (active_track_menu == &audio_menu || clay.PointerOver(id) ? FOCUS : clay.Color{}),
						cornerRadius = clay.CornerRadiusAll(12),
					},
					) {tinted_icon(renderer, .Audio_lines, TEXT, 40)}
				}
				if len(subtitle_menu.options) > 0 {
					id := clay.ID("player-subtitles")
					if clay.UI(id)(
					{
						layout = {
							sizing = {clay.SizingFixed(56), clay.SizingFixed(56)},
							padding = clay.PaddingAll(8),
						},
						backgroundColor = pressed(id) ? MUTED : (active_track_menu == &subtitle_menu || clay.PointerOver(id) ? FOCUS : clay.Color{}),
						cornerRadius = clay.CornerRadiusAll(12),
					},
					) {tinted_icon(renderer, .Captions, subtitle_menu.selected != -1 ? TEXT : MUTED, 40)}
				}
			}
		}
	}
	if view.visible {track_layout(renderer)}
	return clay.EndLayout(0)
}
