#+build linux:default
package player

import ui "../browser"
import "core:c"
import "core:fmt"
import "core:math"
import sdl "vendor:sdl3"

@(private)
osd_add :: proc(
	mpv: ^MPV_Handle,
	id: i32,
	pixels: rawptr,
	pitch: i32,
	src, dst: sdl.Rect,
) -> c.int {
	// libmpv copies the pixels before this synchronous command returns.
	return mpv_cmd(
		mpv,
		"overlay-add",
		fmt.ctprintf("%d", id),
		fmt.ctprintf("%d", dst.x),
		fmt.ctprintf("%d", dst.y),
		fmt.ctprintf("&%d", uintptr(pixels)),
		fmt.ctprintf("%d", src.y * pitch + src.x * 4),
		"bgra",
		fmt.ctprintf("%d", src.w),
		fmt.ctprintf("%d", src.h),
		fmt.ctprintf("%d", pitch),
		fmt.ctprintf("%d", dst.w),
		fmt.ctprintf("%d", dst.h),
	)
}

@(private)
osd_add_fade :: proc(mpv: ^MPV_Handle, ov: ^ui.Overlay_State, osd_w, osd_h: i64) -> c.int {
	pres: sdl.FRect
	if !sdl.GetRenderLogicalPresentationRect(ov.renderer, &pres) {return MPV_ERROR_GENERIC}
	sx := f32(osd_w) / f32(ov.surface.w)
	sy := f32(osd_h) / f32(ov.surface.h)
	x := i32(math.round(pres.x * sx))
	right := i32(math.round((pres.x + pres.w) * sx))
	bottom := i32(math.round((pres.y + pres.h) * sy))
	h := max(1, i32(math.round(pres.h * sy * (f32(ui.PLAYER_FADE_HEIGHT) / 1080))))

	// Stretch a narrow strip horizontally. For a full-width fade, hide
	// the samples that touch transparent atlas padding outside the screen.
	width :: 16
	guard := x == 0 && i64(right) == osd_w ? (right + width - 3) / (width - 2) : 0
	rows := make([][width][4]u8, int(h))
	defer delete(rows)
	for &row, y in rows {
		t := f32(y) / f32(max(1, h - 1))
		alpha := u8(ui.player_fade_curve(t) * ui.PLAYER_FADE_ALPHA + 0.5)
		for &pixel in row {pixel[3] = alpha}
	}
	return osd_add(
		mpv,
		0,
		raw_data(rows),
		width * 4,
		{0, 0, width, h},
		{x - guard, bottom - h, right - x + 2 * guard, h},
	)
}

@(private)
push_osd_overlay :: proc(
	mpv: ^MPV_Handle,
	ov: ^ui.Overlay_State,
	published: ^[ui.OVERLAY_BANDS + 1]bool,
	view: ui.Player_View,
) {
	if !view.visible && !view.loading {
		for &shown, i in published {
			if shown && mpv_cmd(mpv, "overlay-remove", fmt.ctprintf("%d", i)) >= 0 {shown = false}
		}
		return
	}
	if !ui.overlay_draw(ov, view) {return}

	sw, sh := i64(ov.surface.w), i64(ov.surface.h)
	osd_w, osd_h := sw, sh
	_ = mpv_get_property(mpv, "osd-width", .INT64, &osd_w)
	_ = mpv_get_property(mpv, "osd-height", .INT64, &osd_h)
	if osd_w <= 0 || osd_h <= 0 {osd_w, osd_h = sw, sh}

	// mpv composites IDs in order, so the fade stays behind the controls.
	if view.visible != published[0] {
		rc :=
			view.visible ? osd_add_fade(mpv, ov, osd_w, osd_h) : mpv_cmd(mpv, "overlay-remove", "0")
		if rc >= 0 {published[0] = view.visible}
	}
	for region, part in ov.damage {
		id := part + 1
		if region.w <= 0 || region.h <= 0 {
			if published[id] && mpv_cmd(mpv, "overlay-remove", fmt.ctprintf("%d", id)) >= 0 {
				published[id] = false
			}
			continue
		}
		// Scale edges only if the OSD and the native display differ.
		x := i32(i64(region.x) * osd_w / sw)
		y := i32(i64(region.y) * osd_h / sh)
		right := i32(i64(region.x + region.w) * osd_w / sw)
		bottom := i32(i64(region.y + region.h) * osd_h / sh)
		dst := sdl.Rect{x, y, max(1, right - x), max(1, bottom - y)}
		if osd_add(mpv, i32(id), ov.surface.pixels, ov.surface.pitch, region, dst) >= 0 {
			published[id] = true
		}
	}
}
