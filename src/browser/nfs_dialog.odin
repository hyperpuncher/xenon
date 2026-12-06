package browser

import clay "../../vendor/clay"
import pref "../preferences"
import "core:strings"
import "core:unicode/utf8"
import sdl "vendor:sdl3"

NFS_DIALOG_WIDTH :: 780
NFS_FIELD_BG :: clay.Color{36, 36, 36, 255}
NFS_PLACEHOLDER :: clay.Color{116, 116, 116, 255}
NFS_FIELD_BORDER :: clay.Color{236, 236, 236, 140}

NFS_Dialog :: struct {
	open, required, busy, pending_save, text_active: bool,
	row, btn:                                        int, // row: 0 URL, 1 Root, 2 Buttons; btn: 0 Test, 1 Connect/Save
	fields:                                          [2][dynamic]u8,
	status:                                          string,
}

nfs_dlg: NFS_Dialog
text_input_window: ^sdl.Window
nfs_test_request: proc(export_url, media_root: string) -> bool
nfs_apply_config: proc(export_url, media_root: string)

nfs_dialog_open :: proc() -> bool {return nfs_dlg.open}

@(private = "file")
set_nfs_status :: proc(msg: string) {
	delete(nfs_dlg.status)
	nfs_dlg.status = msg != "" ? strings.clone(msg) : ""
}

@(private = "file")
set_nfs_text_input :: proc(active: bool) {
	if text_input_window == nil {nfs_dlg.text_active = active; return}
	if active && !nfs_dlg.text_active {
		_ = sdl.StartTextInput(text_input_window)
		nfs_dlg.text_active = true
	} else if !active && nfs_dlg.text_active {
		_ = sdl.StopTextInput(text_input_window)
		nfs_dlg.text_active = false
	}
}

@(private = "file")
sync_nfs_text_input :: proc() {
	when ODIN_PLATFORM_SUBTARGET == .Android {
		if nfs_dlg.row >= 2 {set_nfs_text_input(false)}
	} else {
		set_nfs_text_input(nfs_dlg.open && nfs_dlg.row < 2 && !nfs_dlg.busy)
	}
}

open_nfs_dialog :: proc(required := false) {
	close_nfs_dialog()
	nfs_dlg.open, nfs_dlg.required, nfs_dlg.btn = true, required, 1
	url := strings.trim_prefix(preferences.export_url, "nfs://")
	root := preferences.media_root != "" ? preferences.media_root : "/"
	append(&nfs_dlg.fields[0], ..transmute([]u8)url)
	append(&nfs_dlg.fields[1], ..transmute([]u8)root)
	sync_nfs_text_input()
}

close_nfs_dialog :: proc() {
	set_nfs_text_input(false)
	delete(nfs_dlg.status)
	for &buf in nfs_dlg.fields {delete(buf)}
	nfs_dlg = {}
}

nfs_dialog_text :: proc(text: string) {
	if !nfs_dlg.open || nfs_dlg.busy || nfs_dlg.row >= 2 {return}
	buf, limit := &nfs_dlg.fields[nfs_dlg.row], nfs_dlg.row == 0 ? 256 : 128
	clean := text
	if nfs_dlg.row == 0 && len(buf^) == 0 {
		trimmed := strings.trim_space(clean)
		if len(trimmed) >= 6 && strings.equal_fold(trimmed[:6], "nfs://") {clean = trimmed[6:]}
	}
	for r in clean {
		if r < 0x20 || r == 0x7f {continue}
		enc, n := utf8.encode_rune(r)
		if len(buf^) + n > limit {break}
		append(buf, ..enc[:n])
	}
	if nfs_dlg.status != "" {set_nfs_status("")}
}

@(private = "file")
nfs_dialog_backspace :: proc() {
	if !nfs_dlg.open || nfs_dlg.busy || nfs_dlg.row >= 2 {return}
	buf := &nfs_dlg.fields[nfs_dlg.row]
	if len(buf^) == 0 {return}
	_, width := utf8.decode_last_rune(buf[:])
	resize(buf, max(0, len(buf^) - max(width, 1)))
	if nfs_dlg.status != "" {set_nfs_status("")}
}

@(private = "file")
nfs_dialog_paste :: proc() {
	if !nfs_dlg.open || nfs_dlg.busy || nfs_dlg.row >= 2 {return}
	clip := sdl.GetClipboardText()
	if clip == nil {return}
	defer sdl.free(rawptr(clip))
	nfs_dialog_text(string(cstring(clip)))
}

@(private = "file")
commit_nfs_config :: proc(export_url, media_root: string) {
	pref.set_nfs(&preferences, export_url, media_root)
	settings_dirty = true
	if !write_settings() {set_nfs_status("Could not save config.json"); return}
	if nfs_apply_config != nil {nfs_apply_config(preferences.export_url, preferences.media_root)}
	close_nfs_dialog()
	if settings_open {settings_open, focus = false, .Grid}
}

@(private = "file")
submit_nfs_dialog :: proc(save_after: bool) {
	if nfs_dlg.busy {return}
	url, root, ok := pref.normalize_nfs(
		string(nfs_dlg.fields[0][:]),
		string(nfs_dlg.fields[1][:]),
		context.temp_allocator,
	)
	if !ok {
		set_nfs_status("Enter host and export path (for example 192.168.1.10/data)")
		nfs_dlg.row = 0
		sync_nfs_text_input()
		return
	}
	if nfs_test_request == nil {
		if save_after {commit_nfs_config(url, root)} else {set_nfs_status("Valid NFS path")}
		return
	}
	nfs_dlg.pending_save, nfs_dlg.busy = save_after, true
	set_nfs_text_input(false)
	set_nfs_status("Connecting to NFS share...")
	if !nfs_test_request(url, root) {
		nfs_dlg.busy, nfs_dlg.pending_save = false, false
		set_nfs_status("Could not start NFS connection test")
	}
}

nfs_dialog_test_done :: proc(ok: bool, message: string) {
	if !nfs_dlg.open {return}
	nfs_dlg.busy = false
	if !ok {
		nfs_dlg.pending_save = false
		set_nfs_status(message != "" ? message : "Could not connect to NFS share")
		return
	}
	if nfs_dlg.pending_save {
		nfs_dlg.pending_save = false
		if url, root, valid := pref.normalize_nfs(
			string(nfs_dlg.fields[0][:]),
			string(nfs_dlg.fields[1][:]),
			context.temp_allocator,
		); valid {commit_nfs_config(url, root)}
		return
	}
	set_nfs_status(message != "" ? message : "Connected")
}

nfs_dialog_key :: proc(key: sdl.Keycode, repeated: bool, ctrl := false) {
	if ctrl && key == sdl.K_V {if !repeated {nfs_dialog_paste()}; return}
	switch key {
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		if repeated || nfs_dlg.busy {return}
		when ODIN_PLATFORM_SUBTARGET == .Android {
			if nfs_dlg.text_active {set_nfs_text_input(false); return}
		}
		if !nfs_dlg.required {close_nfs_dialog()}
	case sdl.K_BACKSPACE:
		nfs_dialog_backspace()
	case sdl.K_UP, sdl.K_DOWN, sdl.K_TAB:
		if nfs_dlg.busy || (key == sdl.K_TAB && repeated) {return}
		if key ==
		   sdl.K_UP {nfs_dlg.row = max(0, nfs_dlg.row - 1)} else if key == sdl.K_DOWN {nfs_dlg.row = min(2, nfs_dlg.row + 1)} else {nfs_dlg.row = (nfs_dlg.row + 1) % 3}
		sync_nfs_text_input()
	case sdl.K_LEFT, sdl.K_RIGHT:
		if !nfs_dlg.busy && nfs_dlg.row == 2 {nfs_dlg.btn = key == sdl.K_LEFT ? 0 : 1}
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		if repeated || nfs_dlg.busy {return}
		if nfs_dlg.row < 2 {
			when ODIN_PLATFORM_SUBTARGET == .Android {
				if !nfs_dlg.text_active {set_nfs_text_input(true); return}
				set_nfs_text_input(false)
			}
			if nfs_dlg.row ==
			   0 {nfs_dlg.row = 1; sync_nfs_text_input()} else {submit_nfs_dialog(true)}
		} else {submit_nfs_dialog(nfs_dlg.btn == 1)}
	}
}

nfs_dialog_pointer :: proc() {
	if nfs_dlg.busy {return}
	if !nfs_dlg.required && clay.PointerOver(clay.ID("nfs-close")) {close_nfs_dialog(); return}
	for id, row in ([2]clay.ElementId{clay.ID("nfs-field-url"), clay.ID("nfs-field-root")}) {
		if clay.PointerOver(id) {nfs_dlg.row = row; set_nfs_text_input(true); return}
	}
	for id, btn in ([2]clay.ElementId{clay.ID("nfs-test"), clay.ID("nfs-connect")}) {
		if clay.PointerOver(id) {
			nfs_dlg.row, nfs_dlg.btn = 2, btn
			submit_nfs_dialog(btn == 1)
			return
		}
	}
}

@(private)
dialog_close_button :: proc(renderer: ^sdl.Renderer, id: clay.ElementId) {
	hovered, held := clay.PointerOver(id), pressed(id)
	if clay.UI(id)(
	{
		layout = {
			sizing = {clay.SizingFixed(44), clay.SizingFixed(44)},
			padding = clay.PaddingAll(10),
		},
		backgroundColor = button_background(false, hovered, held),
		cornerRadius = clay.CornerRadiusAll(12),
	},
	) {tinted_icon(renderer, .X, hovered || held ? TEXT : MUTED, 24)}
}

@(private)
dialog_button :: proc(
	id: clay.ElementId,
	text: string,
	width: f32,
	primary, focused, disabled: bool,
) {
	active, held := focused || clay.PointerOver(id), pressed(id)
	bg: clay.Color
	fg: clay.Color
	if primary {
		bg =
			disabled ? MUTED : (held ? {214, 214, 214, 255} : (active ? {255, 255, 255, 255} : TEXT))
		fg = SURFACE
	} else {
		bg =
			disabled ? NFS_FIELD_BG : (held ? {96, 96, 96, 200} : (active ? {88, 88, 88, 220} : FOCUS))
		fg = disabled ? MUTED : TEXT
	}
	if clay.UI(id)(
	{
		layout = {
			sizing = {clay.SizingFixed(width), clay.SizingFixed(52)},
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = bg,
		cornerRadius = clay.CornerRadiusAll(14),
	},
	) {label(text, 0, fg, .None)}
}

@(private = "file")
nfs_input_field :: proc(
	id: clay.ElementId,
	row: int,
	title, hint, prefix, value, placeholder: string,
) {
	focused, hovered := nfs_dlg.row == row && !nfs_dlg.busy, clay.PointerOver(id)
	if clay.UI()(
	{
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingFit()},
			childGap = 8,
			layoutDirection = .TopToBottom,
		},
	},
	) {
		if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}}) {
			if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}}) {
				label(title, 0, MUTED, .None)
			}
			label(hint, 0, NFS_PLACEHOLDER, .None)
		}
		if clay.UI()(
		{
			layout = {
				sizing = {clay.SizingGrow(), clay.SizingFixed(64)},
				padding = clay.PaddingAll(2),
			},
			backgroundColor = focused ? NFS_FIELD_BORDER : clay.Color{},
			cornerRadius = clay.CornerRadiusAll(14),
		},
		) {
			if clay.UI(id)(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingGrow()},
					padding = {16, 16, 0, 0},
					childGap = 10,
					childAlignment = {y = .Center},
				},
				backgroundColor = focused ? FOCUS : (hovered ? {48, 48, 48, 220} : NFS_FIELD_BG),
				cornerRadius = clay.CornerRadiusAll(12),
				clip = {horizontal = true},
			},
			) {
				if prefix != "" {
					if clay.UI()(
					{
						layout = {
							sizing = {clay.SizingFit(), clay.SizingFit()},
							padding = {10, 10, 4, 4},
							childAlignment = {y = .Center},
						},
						backgroundColor = TRACK_BADGE_SURFACE,
						cornerRadius = clay.CornerRadiusAll(8),
					},
					) {label(prefix, 0, focused ? TEXT : MUTED, .None)}
				}
				if value != "" {
					shown :=
						focused ? strings.concatenate({value, "|"}, context.temp_allocator) : value
					label(shown, 0, TEXT, .None)
				} else {
					if focused {label("|", 0, TEXT, .None)}
					label(placeholder, 0, NFS_PLACEHOLDER, .None)
				}
			}
		}
	}
}

nfs_dialog :: proc(renderer: ^sdl.Renderer) {
	if !nfs_dlg.open {return}
	if clay.UI(clay.ID("nfs-overlay"))(
	{
		layout = {
			sizing = {clay.SizingFixed(1920), clay.SizingFixed(1080)},
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = {0, 0, 0, 196},
		floating = {attachTo = .Root, zIndex = 25},
	},
	) {
		if clay.UI(clay.ID("nfs-dialog"))(
		{
			layout = {
				sizing = {clay.SizingFixed(NFS_DIALOG_WIDTH), clay.SizingFit()},
				padding = clay.PaddingAll(44),
				childGap = 24,
				layoutDirection = .TopToBottom,
			},
			backgroundColor = SURFACE,
			cornerRadius = clay.CornerRadiusAll(28),
		},
		) {
			if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}}) {
				if clay.UI()(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFit()},
						childGap = 6,
						layoutDirection = .TopToBottom,
					},
				},
				) {
					label("NFS Library", 1)
					label("Enter your NFS share to load movies and series.", 0, MUTED, .None)
				}
				if !nfs_dlg.required {dialog_close_button(renderer, clay.ID("nfs-close"))}
			}
			nfs_input_field(
				clay.ID("nfs-field-url"),
				0,
				"Export URL",
				"host/export",
				"nfs://",
				string(nfs_dlg.fields[0][:]),
				"192.168.1.10/data",
			)
			nfs_input_field(
				clay.ID("nfs-field-root"),
				1,
				"Media Root",
				"default /",
				"",
				string(nfs_dlg.fields[1][:]),
				"/",
			)
			if clay.UI()(
			{
				layout = {
					sizing = {clay.SizingGrow(), clay.SizingFit()},
					childGap = 16,
					childAlignment = {y = .Center},
				},
			},
			) {
				if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}}}) {
					if nfs_dlg.status != "" {label(nfs_dlg.status, 0, MUTED)}
				}
				dialog_button(
					clay.ID("nfs-test"),
					"Test",
					128,
					false,
					nfs_dlg.row == 2 && nfs_dlg.btn == 0,
					nfs_dlg.busy,
				)
				dialog_button(
					clay.ID("nfs-connect"),
					nfs_dlg.busy ? "Connecting..." : (nfs_dlg.required ? "Connect" : "Save"),
					180,
					true,
					nfs_dlg.row == 2 && nfs_dlg.btn == 1,
					nfs_dlg.busy,
				)
			}
		}
	}
}
