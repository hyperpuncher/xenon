package browser

import clay "../../vendor/clay"
import subs "../subtitles"
import "core:fmt"
import sdl "vendor:sdl3"

Player_View :: struct {
	position, duration:       f64,
	paused, loading, visible: bool,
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

// LeanTube's smooth, dithered fade. Tile at pixel scale to avoid visible bands.
player_fade :: proc(renderer: ^sdl.Renderer) -> bool {
	height :: 320
	if player_fade_texture == nil {
		pixels: [8 * height][4]u8
		quad := [4]u8{0, 2, 3, 1}
		for y in 0 ..< height {
			t := f32(y) / f32(height - 1)
			alpha := t * t * (3 - 2 * t) * 255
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
		   !sdl.SetTextureAlphaMod(texture, 204) ||
		    /* 80% black */!sdl.SetTextureScaleMode(texture, .NEAREST) {return false}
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

draw_player :: proc(renderer: ^sdl.Renderer, view: Player_View) -> bool {
	defer free_all(context.temp_allocator)
	if !update_text_scale(renderer) {return false}
	if !sdl.SetRenderDrawBlendMode(renderer, sdl.BLENDMODE_BLEND) ||
	   !sdl.SetRenderDrawColor(renderer, 0, 0, 0, 0) ||
	   !sdl.RenderClear(renderer) {return false}
	if view.visible && !player_fade(renderer) {return false}
	if !subs.draw(&subtitle_overlay, renderer) {return false}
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
				icon := texture_for(
					renderer,
					view.paused ? "app/icons/play.svg" : "app/icons/pause.svg",
					96,
					96,
				)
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
						backgroundColor = pressed(id) ? MUTED : (audio_menu.open || clay.PointerOver(id) ? FOCUS : clay.Color{}),
						cornerRadius = clay.CornerRadiusAll(12),
					},
					) {tinted_icon(renderer, "app/icons/audio-lines.svg", TEXT, 40)}
				}
				if len(subtitle_menu.options) > 0 {
					id := clay.ID("player-subtitles")
					if clay.UI(id)(
					{
						layout = {
							sizing = {clay.SizingFixed(56), clay.SizingFixed(56)},
							padding = clay.PaddingAll(8),
						},
						backgroundColor = pressed(id) ? MUTED : (subtitle_menu.open || clay.PointerOver(id) ? FOCUS : clay.Color{}),
						cornerRadius = clay.CornerRadiusAll(12),
					},
					) {tinted_icon(renderer, "app/icons/captions.svg", subtitle_menu.selected >= 0 ? TEXT : MUTED, 40)}
				}
			}
		}
	}
	if view.visible {track_layout(renderer)}
	return render_commands(renderer, clay.EndLayout(0))
}
