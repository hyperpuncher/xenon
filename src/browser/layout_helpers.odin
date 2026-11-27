package browser

import clay "../../vendor/clay"
import "../library"
import "core:fmt"
import "core:math"
import sdl "vendor:sdl3"

spinner_texture: ^sdl.Texture
spinner_visible: bool
catalog_loading, episodes_loading: bool

current_view_loading :: proc() -> bool {
	return series_index >= 0 ? episodes_loading : catalog_loading
}
// True if episodes for this directory are queued or still loading.
request_episodes: proc(directory: string) -> bool

card_size :: proc() -> (width, height: f32) {
	return series_index >= 0 ? 348 : 232, series_index >= 0 ? 201 : 342
}

rail_end :: proc() -> int {
	width, _ := card_size()
	offset := selected > 0 ? width - 32 : 0
	count := int(math.ceil((1848 + offset) / (width + 20)))
	return min(rail_start() + count, len(visible))
}

rating_label :: proc(item: library.Item) -> string {
	if item.rating == "" {return ""}
	return fmt.tprintf(
		"%s%s%s",
		item.rating,
		item.rating_source == "" ? "" : " ",
		item.rating_source,
	)
}

rating :: proc(renderer: ^sdl.Renderer, value: string) {
	if clay.UI()({layout = {childGap = 8, childAlignment = {y = .Center}}}) {
		star := icon_texture(renderer, .Star)
		art(star, 24, 24)
		label(value, 0, MUTED, .None)
	}
}

button_background :: proc(active, hovered, held: bool) -> clay.Color {
	if !active && !hovered && !held {return {}}
	if !held {return FOCUS}
	color := MUTED
	color[3] = FOCUS[3]
	return color
}

// The 64x64 rounded icon button used by Settings and Sort.
icon_button :: proc(renderer: ^sdl.Renderer, id: clay.ElementId, icon: Icon, active: bool) {
	hovered, held := clay.PointerOver(id), pressed(id)
	if clay.UI(id)(
	{
		layout = {
			sizing = {clay.SizingFixed(64), clay.SizingFixed(64)},
			padding = clay.PaddingAll(12),
		},
		backgroundColor = button_background(active, hovered, held),
		cornerRadius = clay.CornerRadiusAll(22),
	},
	) {tinted_icon(renderer, icon, TEXT, 40)}
}

// Floating, rotating Lucide loading indicator.
// Tint at draw time so one white SVG texture serves every state.
tinted_icon :: proc(renderer: ^sdl.Renderer, icon: Icon, color: clay.Color, size: f32) {
	texture := icon_texture(renderer, icon)
	if texture !=
	   nil {_ = sdl.SetTextureColorMod(texture, u8(color[0]), u8(color[1]), u8(color[2]))}
	art(texture, size, size)
}

centered_spinner :: proc(renderer: ^sdl.Renderer) {
	spinner_texture = icon_texture(renderer, .Loader_circle)
	spinner_visible = spinner_visible || spinner_texture != nil
	if clay.UI()(
	{
		floating = {
			attachTo = .Parent,
			attachment = {element = .CenterCenter, parent = .CenterCenter},
			pointerCaptureMode = .Passthrough,
		},
	},
	) {art(spinner_texture, 48, 48)}
}
