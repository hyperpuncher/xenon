#+test
package subtitles

import "core:fmt"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
text_subtitles_follow_timestamps_flush_and_paused_frames :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	r: Renderer
	defer close(&r)
	assert(open(&r, nil, true, 3840, 1600))
	push(&r, "0,0,Default,,0,0,0,,Hello [door closes]", 1, 2)
	_, ok := update(&r, renderer, 0.5)
	testing.expect(t, ok && r.texture == nil)
	changed, shown := update(&r, renderer, 1.5)
	testing.expect(t, changed && shown && r.texture != nil)
	testing.expect(t, r.rect.y > 900 && r.rect.y + r.rect.h <= 1080 && r.rect.h < 100)
	texture := r.texture
	changed, ok = update(&r, renderer, 1.5)
	testing.expect(t, ok && !changed && r.texture == texture, "pause must keep the same caption")
	assert(sdl.ClearSurface(surface, 0, 0, 0, 0))
	assert(draw(&r, renderer))
	assert(sdl.RenderPresent(renderer))
	yellow := false
	for y := i32(r.rect.y); y < i32(r.rect.y + r.rect.h); y += 2 {
		for x := i32(r.rect.x); x < i32(r.rect.x + r.rect.w); x += 2 {
			pixel: [4]u8
			assert(sdl.ReadSurfacePixel(surface, x, y, &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
			if pixel[0] > 240 && pixel[1] > 180 && pixel[1] < 220 && pixel[2] < 10 {yellow = true}
		}
	}
	testing.expect(t, yellow, "plain captions must use the configured yellow")
	_, ok = update(&r, renderer, 3.1)
	testing.expect(t, ok && r.texture == nil)
	push(&r, "1,0,Default,,0,0,0,,Next caption", 4, 2)
	_, ok = update(&r, renderer, 4.5)
	testing.expect(t, ok && r.texture != nil)
	flush(&r)
	testing.expect(t, r.texture == nil)
	_, ok = update(&r, renderer, 4.5)
	testing.expect(t, ok && r.texture == nil, "a seek must clear old captions")
}

@(test)
sidecar_cues_survive_backward_seeks :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	r: Renderer
	defer close(&r)
	assert(open(&r, nil, true, 1920, 1080, retain_events = true))
	push(&r, "0,0,Default,,0,0,0,,Earlier cue", 1, 2)
	_, ok := update(&r, renderer, 1.5)
	testing.expect(t, ok && r.texture != nil)
	flush(&r)
	_, ok = update(&r, renderer, 1.5)
	testing.expect(t, ok && r.texture != nil, "a seek within one cue must redraw it")
	_, ok = update(&r, renderer, 10)
	testing.expect(t, ok && r.texture == nil)
	flush(&r)
	_, ok = update(&r, renderer, 1.5)
	testing.expect(t, ok && r.texture != nil, "a backward seek must restore earlier cues")
}

@(test)
ass_overrides_dialogue_style_while_keeping_positioned_signs :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1920, 1080, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	r: Renderer
	defer close(&r)
	script := fmt.aprintf(SRT_HEADER, 512, 9, 9, 10)
	defer delete(script)
	header, owned := strings.replace_all(script, "&H0000CCFF", "&H00FFFFFF")
	defer if owned {delete(header)}
	assert(open(&r, transmute([]u8)header, false, 1920, 1080))

	// Plain ASS dialogue uses xenon's uniform yellow style instead of authored white.
	push(&r, "0,0,Default,,0,0,0,,Regular dialogue", 0, 2)
	_, ok := update(&r, renderer, 1)
	testing.expect(t, ok && r.texture != nil)
	assert(sdl.ClearSurface(surface, 0, 0, 0, 0))
	assert(draw(&r, renderer))
	assert(sdl.RenderPresent(renderer))
	yellow := false
	for y := i32(r.rect.y); y < i32(r.rect.y + r.rect.h); y += 2 {
		for x := i32(r.rect.x); x < i32(r.rect.x + r.rect.w); x += 2 {
			pixel: [4]u8
			assert(sdl.ReadSurfacePixel(surface, x, y, &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
			if pixel[0] > 240 && pixel[1] > 180 && pixel[1] < 220 && pixel[2] < 10 {yellow = true}
		}
	}
	testing.expect(t, yellow, "ASS dialogue must use xenon's configured yellow style")

	// Positioned ASS signs keep their authored placement.
	push(&r, "1,0,Default,,0,0,0,,{\\an8\\pos(256,40)}A positioned sign", 3, 2)
	_, ok = update(&r, renderer, 4)
	testing.expect(t, ok && r.texture != nil)
	testing.expect(t, r.rect.y < 300, "ASS signs must keep their authored position")
}
