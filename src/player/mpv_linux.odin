#+build linux
package player

import ui "../browser"
import "../nfs"
import pref "../preferences"
import subs "../subtitles"
import "base:runtime"
import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:time"
import sdl "vendor:sdl3"

AMLOGIC_VPU_CARD :: "/dev/dri/by-path/platform-ff900000.vpu-card"
AMLOGIC_HDMI_AUDIO :: "alsa/hdmi:CARD=ODROIDN2,DEV=0"
OSD_SHM_PATH :: "/dev/shm/xenon-osd"
MPV_Handle :: struct {}

MPV_Format :: enum c.int {
	NONE       = 0,
	STRING     = 1,
	OSD_STRING = 2,
	FLAG       = 3,
	INT64      = 4,
	DOUBLE     = 5,
}

MPV_Event_ID :: enum c.int {
	NONE            = 0,
	SHUTDOWN        = 1,
	LOG_MESSAGE     = 2,
	END_FILE        = 7,
	FILE_LOADED     = 8,
	VIDEO_RECONFIG  = 17,
	PROPERTY_CHANGE = 22,
}

MPV_End_File_Reason :: enum c.int {
	EOF      = 0,
	STOP     = 2,
	QUIT     = 3,
	ERROR    = 4,
	REDIRECT = 5,
}

MPV_Event :: struct {
	event_id:       MPV_Event_ID,
	error:          c.int,
	reply_userdata: u64,
	data:           rawptr,
}

MPV_Event_Log_Message :: struct {
	prefix: cstring,
	level:  cstring,
	text:   cstring,
}

MPV_Event_End_File :: struct {
	reason:                   MPV_End_File_Reason,
	error:                    c.int,
	playlist_entry_id:        i64,
	playlist_insert_id:       i64,
	playlist_insert_num_ents: c.int,
}

MPV_ERROR_LOADING_FAILED :: -13
MPV_ERROR_UNSUPPORTED :: -18
MPV_ERROR_GENERIC :: -20

MPV_Stream_Read_Fn :: #type proc "c" (cookie: rawptr, buf: [^]u8, nbytes: u64) -> i64
MPV_Stream_Seek_Fn :: #type proc "c" (cookie: rawptr, offset: i64) -> i64
MPV_Stream_Size_Fn :: #type proc "c" (cookie: rawptr) -> i64
MPV_Stream_Close_Fn :: #type proc "c" (cookie: rawptr)
MPV_Stream_Cancel_Fn :: #type proc "c" (cookie: rawptr)

MPV_Stream_CB_Info :: struct {
	cookie:    rawptr,
	read_fn:   MPV_Stream_Read_Fn,
	seek_fn:   MPV_Stream_Seek_Fn,
	size_fn:   MPV_Stream_Size_Fn,
	close_fn:  MPV_Stream_Close_Fn,
	cancel_fn: MPV_Stream_Cancel_Fn,
}

MPV_Stream_Open_Ro_Fn :: #type proc "c" (
	user_data: rawptr,
	uri: cstring,
	info: ^MPV_Stream_CB_Info,
) -> c.int

foreign import libmpv "system:mpv"
foreign libmpv {
	mpv_create :: proc() -> ^MPV_Handle ---
	mpv_initialize :: proc(ctx: ^MPV_Handle) -> c.int ---
	mpv_terminate_destroy :: proc(ctx: ^MPV_Handle) ---
	mpv_set_option_string :: proc(ctx: ^MPV_Handle, name: cstring, data: cstring) -> c.int ---
	mpv_set_property_string :: proc(ctx: ^MPV_Handle, name: cstring, data: cstring) -> c.int ---
	mpv_command :: proc(ctx: ^MPV_Handle, args: [^]cstring) -> c.int ---
	mpv_get_property :: proc(ctx: ^MPV_Handle, name: cstring, format: MPV_Format, data: rawptr) -> c.int ---
	mpv_get_property_string :: proc(ctx: ^MPV_Handle, name: cstring) -> cstring ---
	mpv_free :: proc(data: rawptr) ---
	mpv_wait_event :: proc(ctx: ^MPV_Handle, timeout: f64) -> ^MPV_Event ---
	mpv_error_string :: proc(err: c.int) -> cstring ---
	mpv_request_log_messages :: proc(ctx: ^MPV_Handle, min_level: cstring) -> c.int ---
	mpv_stream_cb_add_ro :: proc(ctx: ^MPV_Handle, protocol: cstring, user_data: rawptr, open_fn: MPV_Stream_Open_Ro_Fn) -> c.int ---
}

@(private)
NFS_Stream :: struct {
	client: ^nfs.NFS_Context,
	file:   ^nfs.NFS_File,
	size:   i64,
}

@(private)
nfs_cb_open :: proc "c" (_: rawptr, uri: cstring, info: ^MPV_Stream_CB_Info) -> c.int {
	context = runtime.default_context()
	client := nfs.nfs_init_context()
	if client == nil {return MPV_ERROR_LOADING_FAILED}
	nfs.nfs_set_timeout(client, 10000)
	nfs.nfs_set_autoreconnect(client, 1)
	nfs.nfs_set_readonly(client, 1)
	url := nfs.nfs_parse_url_full(client, uri)
	if url == nil {
		nfs.nfs_destroy_context(client)
		return MPV_ERROR_LOADING_FAILED
	}
	defer nfs.nfs_destroy_url(url)
	if nfs.nfs_mount(client, url.server, url.path) < 0 {
		fmt.eprintln("mpv nfs mount failed:", nfs.nfs_get_error(client))
		nfs.nfs_destroy_context(client)
		return MPV_ERROR_LOADING_FAILED
	}
	file: ^nfs.NFS_File
	if nfs.nfs_open(client, url.file, 0, &file) < 0 {
		fmt.eprintln("mpv nfs open failed:", nfs.nfs_get_error(client))
		nfs.nfs_destroy_context(client)
		return MPV_ERROR_LOADING_FAILED
	}
	end_pos: u64
	size: i64 = MPV_ERROR_UNSUPPORTED
	if nfs.nfs_lseek(client, file, 0, 2, &end_pos) >= 0 {
		size = i64(end_pos)
		_ = nfs.nfs_lseek(client, file, 0, 0, &end_pos)
	}
	stream := new(NFS_Stream)
	stream.client = client
	stream.file = file
	stream.size = size
	info.cookie = stream
	info.read_fn = nfs_cb_read
	info.seek_fn = nfs_cb_seek
	info.size_fn = nfs_cb_size
	info.close_fn = nfs_cb_close
	return 0
}

@(private)
nfs_cb_read :: proc "c" (cookie: rawptr, buf: [^]u8, nbytes: u64) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil || stream.client == nil || stream.file == nil {return -1}
	got := nfs.nfs_read(stream.client, stream.file, buf, c.size_t(nbytes))
	if got < 0 {return -1}
	return i64(got)
}

@(private)
nfs_cb_seek :: proc "c" (cookie: rawptr, offset: i64) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil || stream.client == nil || stream.file == nil {return MPV_ERROR_GENERIC}
	pos: u64
	if nfs.nfs_lseek(stream.client, stream.file, offset, 0, &pos) < 0 {
		return MPV_ERROR_GENERIC
	}
	return i64(pos)
}

@(private)
nfs_cb_size :: proc "c" (cookie: rawptr) -> i64 {
	stream := cast(^NFS_Stream)cookie
	if stream == nil {return MPV_ERROR_UNSUPPORTED}
	return stream.size
}

@(private)
nfs_cb_close :: proc "c" (cookie: rawptr) {
	context = runtime.default_context()
	stream := cast(^NFS_Stream)cookie
	if stream == nil {return}
	if stream.client != nil && stream.file != nil {
		_ = nfs.nfs_close(stream.client, stream.file)
	}
	if stream.client != nil {
		nfs.nfs_destroy_context(stream.client)
	}
	free(stream)
}

@(private)
run_chvt :: proc(vt: string) {
	if p, err := os.process_start({command = {"sudo", "-n", "/usr/bin/chvt", vt}}); err == nil {
		_, _ = os.process_wait(p)
	}
}

@(private)
priority_langs :: proc(order: pref.Priority) -> string {
	b: strings.Builder
	for lang in order {
		if lang == .None {continue}
		info := pref.LANGUAGES[lang]
		if info.code != "" {
			if strings.builder_len(b) > 0 {strings.write_byte(&b, ',')}
			strings.write_string(&b, info.code)
		}
		if info.short != "" {
			if strings.builder_len(b) > 0 {strings.write_byte(&b, ',')}
			strings.write_string(&b, info.short)
		}
		if info.legacy != "" {
			if strings.builder_len(b) > 0 {strings.write_byte(&b, ',')}
			strings.write_string(&b, info.legacy)
		}
	}
	return strings.to_string(b)
}


@(private)
mpv_cmd :: proc(mpv: ^MPV_Handle, args: ..cstring) -> c.int {
	buf: [14]cstring
	n := min(len(args), len(buf) - 1)
	for i in 0 ..< n {buf[i] = args[i]}
	buf[n] = nil
	return mpv_command(mpv, raw_data(buf[:]))
}

@(private)
mpv_prop_str :: proc(mpv: ^MPV_Handle, name: cstring) -> string {
	s := mpv_get_property_string(mpv, name)
	if s == nil {return ""}
	defer mpv_free(rawptr(s))
	return strings.clone(string(s))
}

@(private)
load_external_subtitles :: proc(
	mpv: ^MPV_Handle,
	subtitles: []External_Sub,
	order: pref.Priority,
) {
	if len(subtitles) == 0 {return}
	current := mpv_prop_str(mpv, "current-tracks/sub/lang")
	defer delete(current)
	best := pref.rank(order, current)
	// A sidecar wins a language tie, but the first successful sidecar keeps its place.
	external_selected := false
	for sub in subtitles {
		rank := pref.rank(order, sub.lang)
		prefer := rank > 0 && (rank > best || (rank == best && !external_selected))
		url := strings.clone_to_cstring(sub.url, context.temp_allocator)
		title := strings.clone_to_cstring(sub.title, context.temp_allocator)
		lang := strings.clone_to_cstring(sub.lang, context.temp_allocator)
		if mpv_cmd(mpv, "sub-add", url, prefer ? "select" : "auto", title, lang) >= 0 && prefer {
			best, external_selected = rank, true
		}
	}
}

@(private)
populate_tracks :: proc(mpv: ^MPV_Handle) {
	ui.clear_track_menu(&ui.audio_menu)
	ui.clear_track_menu(&ui.subtitle_menu)
	count: i64
	if mpv_get_property(mpv, "track-list/count", .INT64, &count) != 0 || count <= 0 {return}
	for i in 0 ..< count {
		kind := mpv_prop_str(mpv, fmt.ctprintf("track-list/%d/type", i))
		defer delete(kind)
		if kind != "audio" && kind != "sub" {continue}
		id: i64
		if mpv_get_property(mpv, fmt.ctprintf("track-list/%d/id", i), .INT64, &id) != 0 {continue}
		selected: c.int
		_ = mpv_get_property(mpv, fmt.ctprintf("track-list/%d/selected", i), .FLAG, &selected)
		lang := mpv_prop_str(mpv, fmt.ctprintf("track-list/%d/lang", i))
		defer delete(lang)
		codec := mpv_prop_str(mpv, fmt.ctprintf("track-list/%d/codec", i))
		defer delete(codec)
		title := mpv_prop_str(mpv, fmt.ctprintf("track-list/%d/title", i))
		defer delete(title)

		code := lang == "" ? "UND" : strings.to_upper(lang, context.temp_allocator)
		label: string
		if kind == "audio" {
			ch: i64
			_ = mpv_get_property(
				mpv,
				fmt.ctprintf("track-list/%d/demux-channel-count", i),
				.INT64,
				&ch,
			)
			if title != "" {
				label = fmt.aprintf("%s · %s", code, title)
			} else if ch > 0 && codec != "" {
				label = fmt.aprintf(
					"%s · %s %dch",
					code,
					strings.to_upper(codec, context.temp_allocator),
					ch,
				)
			} else if codec != "" {
				label = fmt.aprintf(
					"%s · %s",
					code,
					strings.to_upper(codec, context.temp_allocator),
				)
			} else {
				label = strings.clone(code)
			}
			append(
				&ui.audio_menu.options,
				ui.Track_Option{stream = i32(id), label = label, supported = true},
			)
			if selected != 0 {ui.audio_menu.selected = i32(id)}
		} else {
			if title != "" {
				label = fmt.aprintf("%s · %s", code, title)
			} else if codec != "" {
				label = fmt.aprintf(
					"%s · %s",
					code,
					strings.to_upper(codec, context.temp_allocator),
				)
			} else {
				label = strings.clone(code)
			}
			append(
				&ui.subtitle_menu.options,
				ui.Track_Option{stream = i32(id), label = label, supported = true},
			)
			if selected != 0 {ui.subtitle_menu.selected = i32(id)}
		}
	}
}

@(private)
evdev_to_sdl :: proc(code: u16) -> sdl.Keycode {
	switch code {
	case KEY_ESC, KEY_BACKSPACE, KEY_BACK, KEY_EXIT, BTN_RIGHT:
		return sdl.K_ESCAPE
	case KEY_STOP, KEY_STOPCD, KEY_Q:
		return sdl.K_MEDIA_STOP
	case KEY_ENTER, KEY_KPENTER, KEY_OK:
		return sdl.K_RETURN
	case KEY_SPACE, KEY_PLAYPAUSE, KEY_PLAY, KEY_PAUSE:
		return sdl.K_SPACE
	case KEY_LEFT, KEY_REWIND:
		return sdl.K_LEFT
	case KEY_RIGHT, KEY_FASTFORWARD:
		return sdl.K_RIGHT
	case KEY_UP:
		return sdl.K_UP
	case KEY_DOWN:
		return sdl.K_DOWN
	case KEY_A, KEY_AUDIO:
		return sdl.K_A
	case KEY_S, KEY_V, KEY_SUBTITLE:
		return sdl.K_S
	case KEY_O, KEY_I, KEY_INFO:
		return sdl.K_I
	}
	return 0
}

@(private)
push_osd_overlay :: proc(mpv: ^MPV_Handle, ov: ^ui.Overlay_State, view: ui.Player_View) {
	if !view.visible && !view.loading {
		mpv_cmd(mpv, "overlay-remove", "1")
		return
	}
	if !ui.overlay_draw(ov, view) {return}
	byte_len := int(ov.surface.pitch) * int(ov.surface.h)
	pixels := ([^]u8)(ov.surface.pixels)[:byte_len]
	tmp_path :: OSD_SHM_PATH + ".tmp"
	if os.write_entire_file(tmp_path, pixels) != nil {return}
	if os.rename(tmp_path, OSD_SHM_PATH) != nil {
		_ = os.remove(tmp_path)
		return
	}

	osd_w, osd_h: i64
	_ = mpv_get_property(mpv, "osd-width", .INT64, &osd_w)
	_ = mpv_get_property(mpv, "osd-height", .INT64, &osd_h)
	if osd_w <= 0 || osd_h <= 0 {osd_w, osd_h = i64(ov.surface.w), i64(ov.surface.h)}

	sw_str := fmt.ctprintf("%d", ov.surface.w)
	sh_str := fmt.ctprintf("%d", ov.surface.h)
	stride_str := fmt.ctprintf("%d", ov.surface.pitch)
	dw_str := fmt.ctprintf("%d", osd_w)
	dh_str := fmt.ctprintf("%d", osd_h)
	mpv_cmd(
		mpv,
		"overlay-add",
		"1",
		"0",
		"0",
		OSD_SHM_PATH,
		"0",
		"bgra",
		sw_str,
		sh_str,
		stride_str,
		dw_str,
		dh_str,
	)
}

@(private)
display_native_size :: proc() -> (w, h: i32) {
	if mode := sdl.GetDesktopDisplayMode(sdl.GetPrimaryDisplay());
	   mode != nil && mode.w > 0 && mode.h > 0 {
		d := mode.pixel_density > 0 ? mode.pixel_density : 1
		return i32(math.round(f32(mode.w) * d)), i32(math.round(f32(mode.h) * d))
	}
	return 1920, 1080
}

@(private)
pick_drm_rate :: proc(fps: f64) -> string {
	if fps <= 0 {return "23.98"}
	if fps < 23.99 {return "23.98"}
	if fps < 24.5 {return "24"}
	if fps < 27.5 {return "25"}
	if fps < 29.99 {return "29.97"}
	if fps < 40.0 {return "30"}
	if fps < 55.0 {return "50"}
	if fps < 59.97 {return "59.94"}
	return "60"
}

@(private)
probe_video :: proc(url_cstr: cstring) -> (fps: f64, is_pq: bool) {
	mpv := mpv_create()
	if mpv == nil {return 0, false}
	defer mpv_terminate_destroy(mpv)
	_ = mpv_set_option_string(mpv, "config", "no")
	_ = mpv_set_option_string(mpv, "terminal", "no")
	_ = mpv_set_option_string(mpv, "vo", "null")
	_ = mpv_set_option_string(mpv, "ao", "null")
	_ = mpv_set_option_string(mpv, "pause", "yes")
	if mpv_initialize(mpv) < 0 {return 0, false}
	if mpv_stream_cb_add_ro(mpv, "nfs", nil, nfs_cb_open) < 0 {return 0, false}
	mpv_cmd(mpv, "loadfile", url_cstr)
	loaded := false
	for _ in 0 ..< 100 {
		ev := mpv_wait_event(mpv, 0.05)
		if ev == nil {
			if loaded {break}
			continue
		}
		#partial switch ev.event_id {
		case .FILE_LOADED:
			loaded = true
			_ = mpv_get_property(mpv, "container-fps", .DOUBLE, &fps)
			gamma := mpv_prop_str(mpv, "video-params/gamma")
			if gamma == "pq" {is_pq = true}
			delete(gamma)
		case .VIDEO_RECONFIG:
			if fps <= 0 {_ = mpv_get_property(mpv, "container-fps", .DOUBLE, &fps)}
			gamma := mpv_prop_str(mpv, "video-params/gamma")
			if gamma == "pq" {is_pq = true}
			delete(gamma)
			return fps, is_pq
		case .END_FILE, .SHUTDOWN:
			return fps, is_pq
		}
	}
	return fps, is_pq
}

play_platform :: proc(req: Request) -> Result {
	res := Result {
		position = -1,
	}
	kms := os.exists(AMLOGIC_VPU_CARD)

	url_cstr := strings.clone_to_cstring(req.url)
	defer delete(url_cstr)

	disp_w, disp_h := display_native_size()
	drm_mode_str: string
	defer delete(drm_mode_str)
	drm_mode: cstring = "preferred"
	is_pq := false
	if kms {
		_ = posix.setenv("MPV_NO_DOVI_EL", "1", true)
		fps: f64
		fps, is_pq = probe_video(url_cstr)
		drm_mode_str = fmt.aprintf("%dx%d@%s", disp_w, disp_h, pick_drm_rate(fps))
		drm_mode = strings.clone_to_cstring(drm_mode_str)
		run_chvt("7")
		time.sleep(60 * time.Millisecond)
	}
	defer if drm_mode_str != "" {delete(drm_mode)}
	defer if kms {
		_ = posix.unsetenv("MPV_DRM_HDR10")
		_ = posix.unsetenv("MPV_NO_DOVI_EL")
		run_chvt("1")
	}

	// mpv takes a font directory, so keep the embedded font there until it exits.
	font_dir, font_error := os.make_directory_temp("", "xenon-fonts-*", context.allocator)
	font_path: string
	defer if font_error == nil {
		_ = os.remove(font_path)
		_ = os.remove(font_dir)
		delete(font_path)
		delete(font_dir)
	}
	if font_error == nil {font_path = strings.concatenate({font_dir, "/Rubik-Medium.ttf"})}

	mpv := mpv_create()
	if mpv == nil {
		res.err = strings.clone("cannot create mpv instance")
		return res
	}
	defer mpv_terminate_destroy(mpv)

	_ = mpv_set_option_string(mpv, "config", "no")
	_ = mpv_set_option_string(mpv, "terminal", "no")
	_ = mpv_set_option_string(mpv, "osd-level", kms ? "0" : "1")
	_ = mpv_set_option_string(mpv, "sub-auto", "fuzzy")
	_ = mpv_set_option_string(mpv, "embeddedfonts", "no")
	if font_error == nil && os.write_entire_file(font_path, subs.RUBIK_TTF) == nil {
		dir := strings.clone_to_cstring(font_dir)
		_ = mpv_set_option_string(mpv, "sub-fonts-dir", dir)
		delete(dir)
	}
	_ = mpv_set_option_string(mpv, "sub-font", "Rubik Medium")
	_ = mpv_set_option_string(mpv, "sub-font-size", "45")
	_ = mpv_set_option_string(mpv, "sub-color", "#FFCC00")
	_ = mpv_set_option_string(mpv, "sub-blur", "0.1")
	_ = mpv_set_option_string(mpv, "sub-border-size", "0")
	_ = mpv_set_option_string(mpv, "sub-border-color", "0.0/0.0/0.0/0.6")
	_ = mpv_set_option_string(mpv, "sub-filter-sdh", "yes")
	_ = mpv_set_option_string(mpv, "sub-filter-sdh-harder", "yes")
	_ = mpv_set_option_string(mpv, "sub-pos", "97.5")
	_ = mpv_set_option_string(mpv, "sub-line-spacing", "-12")
	_ = mpv_set_option_string(mpv, "sub-shadow-color", "0.0/0.0/0.0/0.6")
	_ = mpv_set_option_string(mpv, "sub-shadow-offset", "1.5")
	_ = mpv_set_option_string(mpv, "sub-ass-override", "no")
	if kms && is_pq {
		_ = posix.setenv("MPV_DRM_HDR10", "1", true)
		_ = mpv_set_option_string(mpv, "target-trc", "pq")
		_ = mpv_set_option_string(mpv, "target-prim", "bt.2020")
		_ = mpv_set_option_string(mpv, "target-peak", "1000")
	}

	alang := priority_langs(ui.preferences.audio)
	defer delete(alang)
	if alang != "" {
		cstr := strings.clone_to_cstring(alang)
		defer delete(cstr)
		_ = mpv_set_option_string(mpv, "alang", cstr)
	}
	slang := priority_langs(ui.preferences.subtitles)
	defer delete(slang)
	if slang != "" {
		cstr := strings.clone_to_cstring(slang)
		defer delete(cstr)
		_ = mpv_set_option_string(mpv, "slang", cstr)
	} else {
		_ = mpv_set_option_string(mpv, "sid", "no")
	}
	_ = mpv_set_option_string(mpv, "cache", "yes")
	_ = mpv_set_option_string(mpv, "demuxer-max-bytes", "256MiB")
	_ = mpv_set_option_string(mpv, "demuxer-readahead-secs", "30")

	if kms {
		_ = mpv_set_option_string(mpv, "vo", "gpu")
		_ = mpv_set_option_string(mpv, "gpu-context", "drm")
		_ = mpv_set_option_string(mpv, "hwdec", "v4l2request")
		_ = mpv_set_option_string(mpv, "gpu-hwdec-interop", "drmprime-overlay")
		_ = mpv_set_option_string(mpv, "drm-device", AMLOGIC_VPU_CARD)
		_ = mpv_set_option_string(mpv, "drm-mode", drm_mode)
		_ = mpv_set_option_string(mpv, "ao", "alsa")
		_ = mpv_set_option_string(mpv, "audio-device", AMLOGIC_HDMI_AUDIO)
		_ = mpv_set_option_string(mpv, "audio-spdif", "ac3,eac3,dts,dts-hd,truehd")
		_ = mpv_set_option_string(mpv, "audio-channels", "auto")
	} else {
		_ = mpv_set_option_string(mpv, "vo", "gpu-next")
		_ = mpv_set_option_string(mpv, "hwdec", "auto-safe")
		_ = mpv_set_option_string(mpv, "fs", "yes")
		_ = mpv_set_option_string(mpv, "osc", "yes")
		_ = mpv_set_option_string(mpv, "input-default-bindings", "yes")
		_ = mpv_set_option_string(mpv, "input-vo-keyboard", "yes")
	}

	if req.start_sec > 0 {
		start_cstr := fmt.ctprintf("%.3f", req.start_sec)
		_ = mpv_set_option_string(mpv, "start", start_cstr)
	}

	if err := mpv_initialize(mpv); err < 0 {
		res.err = strings.clone(string(mpv_error_string(err)))
		return res
	}
	_ = mpv_request_log_messages(mpv, "warn")

	if err := mpv_stream_cb_add_ro(mpv, "nfs", nil, nfs_cb_open); err < 0 {
		res.err = strings.clone(string(mpv_error_string(err)))
		return res
	}

	ov: ui.Overlay_State
	ov_ok := false
	if kms {ov, ov_ok = ui.overlay_begin(disp_w, disp_h)}
	defer if ov_ok {
		ui.clear_track_menu(&ui.audio_menu)
		ui.clear_track_menu(&ui.subtitle_menu)
		ui.overlay_end(&ov)
		_ = os.remove(OSD_SHM_PATH)
	}

	mpv_cmd(mpv, "loadfile", url_cstr)

	evdev: Evdev_Set
	if kms {evdev = evdev_open()}
	defer if kms {evdev_close(&evdev)}

	controls: ui.Player_Controls
	last_osd_sec: i64 = -1
	loaded := false
	paused := false

	for {
		now := sdl.GetTicks()

		if kms {
			keys: [16]Evdev_Key
			count := evdev_poll(&evdev, keys[:])
			for ev_key in keys[:count] {
				key := evdev_to_sdl(ev_key.code)
				if key == 0 {continue}
				switch ui.player_key(
					&controls,
					key,
					ev_key.repeated,
					res.position,
					res.duration,
					now,
				) {
				case .Stop:
					mpv_cmd(mpv, "stop")
				case .Back:
					if !paused && now < controls.until {
						ui.player_hide_controls(&controls)
					} else {
						mpv_cmd(mpv, "stop")
					}
				case .Toggle_Pause:
					mpv_cmd(mpv, "cycle", "pause")
				case .Play:
					_ = mpv_set_property_string(mpv, "pause", "no")
				case .Pause:
					_ = mpv_set_property_string(mpv, "pause", "yes")
				case .None:
				}
			}

			if target, ok := ui.player_take_due_seek(&controls, now); ok {
				mpv_cmd(mpv, "seek", fmt.ctprintf("%.3f", target), "absolute")
				res.position = target
				controls.dirty = true
			}

			if ui.audio_menu.request != -2 {
				req_id := ui.audio_menu.request
				ui.audio_menu.request = -2
				if req_id >= 0 {
					_ = mpv_set_property_string(mpv, "aid", fmt.ctprintf("%d", req_id))
					ui.audio_menu.selected = req_id
				}
				controls.dirty = true
			}
			if ui.subtitle_menu.request != -2 {
				req_id := ui.subtitle_menu.request
				ui.subtitle_menu.request = -2
				if req_id < 0 {
					_ = mpv_set_property_string(mpv, "sid", "no")
				} else {
					_ = mpv_set_property_string(mpv, "sid", fmt.ctprintf("%d", req_id))
				}
				ui.subtitle_menu.selected = req_id
				controls.dirty = true
			}
		}

		ev := mpv_wait_event(mpv, kms ? 0.02 : 0.05)

		pos, dur: f64
		if mpv_get_property(mpv, "time-pos", .DOUBLE, &pos) == 0 && pos >= 0 {
			res.position = pos
		}
		if mpv_get_property(mpv, "duration", .DOUBLE, &dur) == 0 && dur > 0 {
			res.duration = dur
		}
		paused_flag: c.int
		_ = mpv_get_property(mpv, "pause", .FLAG, &paused_flag)
		paused = paused_flag != 0

		if ev != nil {
			#partial switch ev.event_id {
			case .LOG_MESSAGE:
				if ev.data != nil {
					msg := cast(^MPV_Event_Log_Message)ev.data
					fmt.eprintf("[%s] %s", msg.prefix, msg.text)
				}
			case .FILE_LOADED:
				loaded = true
				load_external_subtitles(mpv, req.subtitles, ui.preferences.subtitles)
				if kms {
					populate_tracks(mpv)
					controls.dirty = true
				}
			case .SHUTDOWN:
				return res
			case .END_FILE:
				if ev.data != nil {
					ef := cast(^MPV_Event_End_File)ev.data

					if ef.reason == .EOF {
						res.finished = true
					} else if ef.reason == .ERROR {
						res.err = strings.clone(string(mpv_error_string(ef.error)))
					}
				}
				return res
			}
		}

		if kms && ov_ok {
			buffering := !loaded
			visible := ui.player_controls_visible(controls, paused, buffering, now)
			shown_pos := ui.player_shown_position(controls, res.position)
			cur_sec := i64(shown_pos)
			if controls.dirty ||
			   visible != controls.visible ||
			   (visible && cur_sec != last_osd_sec) {
				controls.visible = visible
				controls.dirty = false
				last_osd_sec = cur_sec
				push_osd_overlay(
					mpv,
					&ov,
					ui.Player_View {
						position = shown_pos,
						duration = res.duration,
						paused = paused,
						loading = buffering,
						visible = visible,
					},
				)
			}
		}
	}
}
