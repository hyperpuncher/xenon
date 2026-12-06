#+test
package browser

import "core:fmt"
import "core:math"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
gpu_osd_builds_full_player_and_reuses_asset_slots :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1920, 1080, .BGRA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()

	ov, ok := overlay_begin(3840, 2160)
	assert(ok)
	defer overlay_end(&ov)

	append(
		&subtitle_menu.options,
		Track_Option {
			stream = 1,
			label = strings.clone("English • Dialogue"),
			badge = strings.clone("SRT"),
			supported = true,
		},
	)
	subtitle_menu.selected = 1
	open_track_menu(&subtitle_menu)
	defer clear_track_menu(&subtitle_menu)

	state: GPU_OSD_State
	defer gpu_osd_destroy(&state)

	testing.expect(t, gpu_osd_build(&state, ov.renderer, {300, 2700, false, false, true}))
	testing.expect(t, len(state.items) > 8)
	testing.expect_value(t, state.items[0].radius, f32(-2)) // bottom fade first
	testing.expect(t, state.asset_count > 0)

	// Hidden controls produce zero draw items.
	testing.expect(t, gpu_osd_build(&state, ov.renderer, {300, 2700, false, false, false}))
	testing.expect_value(t, len(state.items), 0)

	// PQ encoding maps SDR white (203 nits) to ~0.581 in ST 2084.
	testing.expect_value(t, gpu_osd_srgb_to_pq(0), f32(0))
	testing.expect(t, math.abs(gpu_osd_srgb_to_pq(1) - 0.5807) < 0.002)

	// Exceeding the 255-slot cache evicts oldest slots cleanly and increments gen.
	font := fonts[1]
	assert(font != nil)
	for i in 0 ..< GPU_OSD_MAX_ASSETS + 10 {
		state.frame += 1
		key := fmt.tprintf("t%d", i)
		id := gpu_osd_asset(&state, font, key)
		testing.expect(t, id > 0 && id <= GPU_OSD_MAX_ASSETS)
	}
	testing.expect_value(t, state.asset_count, GPU_OSD_MAX_ASSETS)
	evicted := false
	for a in state.assets {
		if a.gen > 1 {evicted = true; break}
	}
	testing.expect(t, evicted)
}
