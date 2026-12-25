#+build linux:default
package player

import "core:c"
import "core:fmt"
import "core:strings"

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
	NONE             = 0,
	SHUTDOWN         = 1,
	LOG_MESSAGE      = 2,
	END_FILE         = 7,
	FILE_LOADED      = 8,
	VIDEO_RECONFIG   = 17,
	PLAYBACK_RESTART = 21,
	PROPERTY_CHANGE  = 22,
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

MPV_Event_Property :: struct {
	name:   cstring,
	format: MPV_Format,
	data:   rawptr,
}

MPV_Render_Context :: struct {}

MPV_Render_Param_Type :: enum c.int {
	INVALID            = 0,
	API_TYPE           = 1,
	OPENGL_INIT_PARAMS = 2,
	OPENGL_FBO         = 3,
	FLIP_Y             = 4,
	WL_DISPLAY         = 9,
}

MPV_Render_Param :: struct {
	type: MPV_Render_Param_Type,
	data: rawptr,
}

MPV_OpenGL_Init_Params :: struct {
	get_proc_address:     proc "c" (ctx: rawptr, name: cstring) -> rawptr,
	get_proc_address_ctx: rawptr,
}

MPV_OpenGL_FBO :: struct {
	fbo:             c.int,
	w, h:            c.int,
	internal_format: c.int,
}

MPV_RENDER_UPDATE_FRAME :: u64(1)
MPV_Wakeup_CB :: #type proc "c" (d: rawptr)
MPV_Render_Update_FN :: #type proc "c" (cb_ctx: rawptr)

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
	mpv_observe_property :: proc(ctx: ^MPV_Handle, reply_userdata: u64, name: cstring, format: MPV_Format) -> c.int ---
	mpv_set_wakeup_callback :: proc(ctx: ^MPV_Handle, cb: MPV_Wakeup_CB, d: rawptr) ---
	mpv_stream_cb_add_ro :: proc(ctx: ^MPV_Handle, protocol: cstring, user_data: rawptr, open_fn: MPV_Stream_Open_Ro_Fn) -> c.int ---
	mpv_render_context_create :: proc(res: ^^MPV_Render_Context, mpv: ^MPV_Handle, params: [^]MPV_Render_Param) -> c.int ---
	mpv_render_context_set_update_callback :: proc(ctx: ^MPV_Render_Context, cb: MPV_Render_Update_FN, cb_ctx: rawptr) ---
	mpv_render_context_update :: proc(ctx: ^MPV_Render_Context) -> u64 ---
	mpv_render_context_render :: proc(ctx: ^MPV_Render_Context, params: [^]MPV_Render_Param) -> c.int ---
	mpv_render_context_report_swap :: proc(ctx: ^MPV_Render_Context) ---
	mpv_render_context_free :: proc(ctx: ^MPV_Render_Context) ---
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
mpv_prop_str :: proc(mpv: ^MPV_Handle, name: cstring, allocator := context.allocator) -> string {
	s := mpv_get_property_string(mpv, name)
	if s == nil {return ""}
	defer mpv_free(rawptr(s))
	return strings.clone(string(s), allocator)
}

@(private)
mpv_track_str :: proc(mpv: ^MPV_Handle, index: i64, field: string) -> string {
	return mpv_prop_str(
		mpv,
		fmt.ctprintf("track-list/%d/%s", index, field),
		context.temp_allocator,
	)
}

@(private)
mpv_track_flag :: proc(mpv: ^MPV_Handle, index: i64, field: string) -> bool {
	val: c.int
	return(
		mpv_get_property(mpv, fmt.ctprintf("track-list/%d/%s", index, field), .FLAG, &val) == 0 &&
		val != 0 \
	)
}

@(private)
mpv_track_int :: proc(mpv: ^MPV_Handle, index: i64, field: string) -> (i64, bool) {
	val: i64
	ok := mpv_get_property(mpv, fmt.ctprintf("track-list/%d/%s", index, field), .INT64, &val) == 0
	return val, ok
}
