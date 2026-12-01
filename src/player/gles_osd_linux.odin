#+build linux:default
package player

import ui "../browser"
import "base:runtime"
import "core:c"
import "core:fmt"
import "core:sync"
import gl "vendor:OpenGL"
import sdl "vendor:sdl3"

foreign import dl "system:dl"
@(default_calling_convention = "c")
foreign dl {
	dlsym :: proc(handle: rawptr, symbol: cstring) -> rawptr ---
}

GLES_Overlay_CB :: #type proc "c" (user: rawptr, width, height: c.int)
MPV_Set_Overlay_CB_Fn :: #type proc "c" (cb: GLES_Overlay_CB, user: rawptr)
MPV_Redraw_Fn :: #type proc "c" ()
EGL_Get_Proc_Fn :: #type proc "c" (name: cstring) -> rawptr

@(private)
egl_get_proc_fn: EGL_Get_Proc_Fn

GLES_Asset_Slot :: struct {
	pixels: rawptr,
	w, h:   i32,
	gen:    u32,
}

GLES_OSD :: struct {
	set_cb:     MPV_Set_Overlay_CB_Fn,
	redraw:     MPV_Redraw_Fn,
	state:      ui.GPU_OSD_State,

	// Shared between main thread and mpv's VO thread under mutex.
	mutex:      sync.Mutex,
	items:      [ui.GPU_OSD_MAX_ITEMS]ui.GPU_OSD_Item,
	item_count: int,
	assets:     [ui.GPU_OSD_MAX_ASSETS]GLES_Asset_Slot,
	is_pq:      bool,

	// Owned exclusively by mpv's VO thread (EGL context current).
	gl_loaded:  bool,
	failed:     bool,
	program:    u32,
	vao:        u32,
	textures:   [ui.GPU_OSD_MAX_ASSETS]u32,
	uploaded:   [ui.GPU_OSD_MAX_ASSETS]u32,
	u_box:      i32,
	u_view:     i32,
	u_angle:    i32,
	u_tint:     i32,
	u_radius:   i32,
	u_pq_alpha: i32,
}

@(private)
GLES_OSD_VS :: `#version 300 es
out vec2 uv;
uniform vec4 box;
uniform vec2 view;
uniform float angle;
void main() {
	uv = vec2(gl_VertexID & 1, gl_VertexID >> 1);
	vec2 c = box.xy + box.zw * 0.5;
	vec2 o = (uv - 0.5) * box.zw;
	if (angle != 0.0) {
		float s = sin(angle), cs = cos(angle);
		o = vec2(o.x * cs - o.y * s, o.x * s + o.y * cs);
	}
	vec2 px = c + o;
	gl_Position = vec4(px.x / (view.x * 0.5) - 1.0, 1.0 - px.y / (view.y * 0.5), 0.0, 1.0);
}
`

@(private)
GLES_OSD_FS :: `#version 300 es
precision highp float;
in vec2 uv;
out vec4 color;
uniform sampler2D bitmap;
uniform vec4 box, tint;
uniform float radius, pq_alpha;
void main() {
	float a;
	if (radius < -1.5) {
		float t = uv.y;
		a = t * t * (3.0 - 2.0 * t) * tint.a;
	} else if (radius < 0.0) {
		a = texture(bitmap, uv).a * tint.a;
	} else {
		vec2 q = abs((uv - 0.5) * box.zw) - box.zw * 0.5 + radius;
		float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
		a = clamp(0.5 - d * 0.5, 0.0, 1.0) * tint.a;
	}
	// Squaring coverage in PQ compensates for non-linear blending while keeping opaque panels opaque.
	if (pq_alpha > 0.5) a = a * a;
	color = vec4(tint.rgb * a, a);
}
`

@(private)
gles_osd_init :: proc(osd: ^GLES_OSD, is_pq: bool) -> bool {
	set_cb := cast(MPV_Set_Overlay_CB_Fn)dlsym(nil, "mpv_xenon_set_overlay_cb")
	redraw := cast(MPV_Redraw_Fn)dlsym(nil, "mpv_xenon_redraw")
	egl_proc := cast(EGL_Get_Proc_Fn)dlsym(nil, "eglGetProcAddress")
	if set_cb == nil || redraw == nil || egl_proc == nil {return false}
	egl_get_proc_fn = egl_proc
	osd.set_cb = set_cb
	osd.redraw = redraw
	osd.state.is_pq = is_pq
	osd.is_pq = is_pq
	set_cb(gles_osd_callback, osd)
	return true
}

@(private)
gles_osd_push :: proc(osd: ^GLES_OSD, renderer: ^sdl.Renderer, view: ui.Player_View) {
	if !ui.gpu_osd_build(&osd.state, renderer, view) {return}
	sync.mutex_lock(&osd.mutex)
	for &a, i in osd.state.assets[:osd.state.asset_count] {
		if !a.dirty {continue}
		osd.assets[i] = {a.surface.pixels, a.surface.w, a.surface.h, a.gen}
		a.dirty = false
	}
	count := min(len(osd.state.items), ui.GPU_OSD_MAX_ITEMS)
	copy(osd.items[:count], osd.state.items[:count])
	osd.item_count = count
	sync.mutex_unlock(&osd.mutex)
	osd.redraw()
}

@(private)
gles_osd_close :: proc(osd: ^GLES_OSD) {
	if osd.set_cb != nil {osd.set_cb(nil, nil)}
	ui.gpu_osd_destroy(&osd.state)
	osd^ = {}
}

@(private)
gles_compile_program :: proc() -> (prog: u32, ok: bool) {
	prog = gl.CreateProgram()
	sources := [2]cstring{GLES_OSD_VS, GLES_OSD_FS}
	stages := [2]u32{gl.VERTEX_SHADER, gl.FRAGMENT_SHADER}
	for i in 0 ..< 2 {
		shader := gl.CreateShader(stages[i])
		src := sources[i]
		gl.ShaderSource(shader, 1, &src, nil)
		gl.CompileShader(shader)
		status: i32
		gl.GetShaderiv(shader, gl.COMPILE_STATUS, &status)
		if status == 0 {
			log_buf: [512]u8
			gl.GetShaderInfoLog(shader, len(log_buf), nil, raw_data(log_buf[:]))
			fmt.eprintln("gles osd shader:", cstring(raw_data(log_buf[:])))
			gl.DeleteShader(shader)
			gl.DeleteProgram(prog)
			return 0, false
		}
		gl.AttachShader(prog, shader)
		gl.DeleteShader(shader)
	}
	gl.LinkProgram(prog)
	linked: i32
	gl.GetProgramiv(prog, gl.LINK_STATUS, &linked)
	if linked == 0 {
		gl.DeleteProgram(prog)
		return 0, false
	}
	return prog, true
}

@(private)
gles_osd_init_gl :: proc(osd: ^GLES_OSD) -> bool {
	if !osd.gl_loaded {
		gl.load_up_to(3, 0, proc(p: rawptr, name: cstring) {
			(cast(^rawptr)p)^ = egl_get_proc_fn(name)
		})
		osd.gl_loaded = true
	}
	prog, ok := gles_compile_program()
	if !ok {return false}
	gl.GenVertexArrays(1, &osd.vao)
	gl.GenTextures(ui.GPU_OSD_MAX_ASSETS, raw_data(osd.textures[:]))
	osd.program = prog
	osd.u_box = gl.GetUniformLocation(prog, "box")
	osd.u_view = gl.GetUniformLocation(prog, "view")
	osd.u_angle = gl.GetUniformLocation(prog, "angle")
	osd.u_tint = gl.GetUniformLocation(prog, "tint")
	osd.u_radius = gl.GetUniformLocation(prog, "radius")
	osd.u_pq_alpha = gl.GetUniformLocation(prog, "pq_alpha")
	return true
}

@(private)
gles_osd_callback :: proc "c" (user: rawptr, width, height: c.int) {
	context = runtime.default_context()
	osd := cast(^GLES_OSD)user
	if osd == nil {return}

	// width == 0 && height == 0 signals drm_egl_uninit while EGL context is still current.
	if width <= 0 || height <= 0 {
		if osd.program != 0 {
			gl.DeleteProgram(osd.program)
			gl.DeleteTextures(ui.GPU_OSD_MAX_ASSETS, raw_data(osd.textures[:]))
			gl.DeleteVertexArrays(1, &osd.vao)
			osd.program, osd.vao = 0, 0
		}
		return
	}
	if osd.failed {return}

	items: [ui.GPU_OSD_MAX_ITEMS]ui.GPU_OSD_Item
	sync.mutex_lock(&osd.mutex)
	count := osd.item_count
	if count > 0 {copy(items[:count], osd.items[:count])}
	is_pq := osd.is_pq
	sync.mutex_unlock(&osd.mutex)
	if count == 0 {return}

	if osd.program == 0 && !gles_osd_init_gl(osd) {
		osd.failed = true
		return
	}

	active, texture, fbo, program, vao: i32
	viewport, mask, blend: [4]i32
	equations: [2]i32
	caps := [5]u32{gl.BLEND, gl.SCISSOR_TEST, gl.DEPTH_TEST, gl.STENCIL_TEST, gl.CULL_FACE}
	enabled: [5]i32

	gl.GetIntegerv(gl.ACTIVE_TEXTURE, &active)
	gl.ActiveTexture(gl.TEXTURE0)
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &texture)
	gl.GetIntegerv(gl.FRAMEBUFFER_BINDING, &fbo)
	gl.GetIntegerv(gl.CURRENT_PROGRAM, &program)
	gl.GetIntegerv(gl.VERTEX_ARRAY_BINDING, &vao)
	gl.GetIntegerv(gl.VIEWPORT, raw_data(viewport[:]))
	gl.GetIntegerv(gl.COLOR_WRITEMASK, raw_data(mask[:]))
	gl.GetIntegerv(gl.BLEND_SRC_RGB, &blend[0])
	gl.GetIntegerv(gl.BLEND_DST_RGB, &blend[1])
	gl.GetIntegerv(gl.BLEND_SRC_ALPHA, &blend[2])
	gl.GetIntegerv(gl.BLEND_DST_ALPHA, &blend[3])
	gl.GetIntegerv(gl.BLEND_EQUATION_RGB, &equations[0])
	gl.GetIntegerv(gl.BLEND_EQUATION_ALPHA, &equations[1])
	for cap, i in caps {gl.GetIntegerv(cap, &enabled[i])}

	gl.BindFramebuffer(gl.FRAMEBUFFER, 0)
	gl.Viewport(0, 0, width, height)
	gl.ColorMask(gl.TRUE, gl.TRUE, gl.TRUE, gl.TRUE)
	for cap in caps[1:] {gl.Disable(cap)}
	gl.Enable(gl.BLEND)
	gl.BlendEquationSeparate(gl.FUNC_ADD, gl.FUNC_ADD)
	gl.BlendFuncSeparate(gl.ONE, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA)
	gl.BindVertexArray(osd.vao)
	gl.UseProgram(osd.program)
	gl.Uniform2f(osd.u_view, f32(width), f32(height))
	gl.Uniform1f(osd.u_pq_alpha, is_pq ? 1 : 0)

	for it in items[:count] {
		if it.asset > 0 && it.asset <= ui.GPU_OSD_MAX_ASSETS {
			idx := int(it.asset - 1)
			gl.BindTexture(gl.TEXTURE_2D, osd.textures[idx])
			sync.mutex_lock(&osd.mutex)
			slot := osd.assets[idx]
			sync.mutex_unlock(&osd.mutex)
			if slot.pixels == nil {continue}
			if osd.uploaded[idx] != slot.gen {
				gl.TexImage2D(
					gl.TEXTURE_2D,
					0,
					gl.RGBA8,
					slot.w,
					slot.h,
					0,
					gl.RGBA,
					gl.UNSIGNED_BYTE,
					slot.pixels,
				)
				gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
				gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
				gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
				gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
				osd.uploaded[idx] = slot.gen
			}
		}
		gl.Uniform4f(osd.u_box, it.box.x, it.box.y, it.box.w, it.box.h)
		gl.Uniform4f(osd.u_tint, it.color[0], it.color[1], it.color[2], it.color[3])
		gl.Uniform1f(osd.u_angle, it.angle)
		gl.Uniform1f(osd.u_radius, it.asset > 0 ? -1 : it.radius)
		gl.DrawArrays(gl.TRIANGLE_STRIP, 0, 4)
	}

	gl.UseProgram(u32(program))
	gl.BindVertexArray(u32(vao))
	gl.BindFramebuffer(gl.FRAMEBUFFER, u32(fbo))
	gl.Viewport(viewport[0], viewport[1], viewport[2], viewport[3])
	gl.ColorMask(mask[0] != 0, mask[1] != 0, mask[2] != 0, mask[3] != 0)
	gl.BlendEquationSeparate(u32(equations[0]), u32(equations[1]))
	gl.BlendFuncSeparate(u32(blend[0]), u32(blend[1]), u32(blend[2]), u32(blend[3]))
	for cap, i in caps {
		if enabled[i] != 0 {gl.Enable(cap)} else {gl.Disable(cap)}
	}
	gl.BindTexture(gl.TEXTURE_2D, u32(texture))
	gl.ActiveTexture(u32(active))
}
