package browser

import clay "../../vendor/clay"
import "../library"
import "core:fmt"
import sdl "vendor:sdl3"

Resume :: struct {
	path:       string, // Borrowed from the catalog.
	position:   f64,
	start_over: bool,
}
resume: Resume
resume_lookup: proc(path: string) -> f64
played_lookup: proc(item: library.Item) -> i64
play_start: f64

request_play :: proc() {
	path := catalog.items[visible[selected]].media_path
	notice, play_request = "", ""
	play_start = 0
	if resume_lookup != nil {
		if position := resume_lookup(path); position > 0 {
			resume = {
				path     = path,
				position = position,
			}
			return
		}
	}
	play_request = path
}

cancel_resume :: proc() {resume = {}}

choose_resume :: proc(start_over: bool) {
	play_request = resume.path
	play_start = start_over ? 0 : resume.position
	cancel_resume()
}

resume_key :: proc(key: sdl.Keycode) {
	switch key {
	case sdl.K_ESCAPE, sdl.K_AC_BACK:
		cancel_resume()
	case sdl.K_LEFT, sdl.K_UP:
		resume.start_over = false
	case sdl.K_RIGHT, sdl.K_DOWN:
		resume.start_over = true
	case sdl.K_TAB:
		resume.start_over = !resume.start_over
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		choose_resume(resume.start_over)
	}
}

resume_dialog :: proc() {
	if resume.path == "" {return}
	if clay.UI(clay.ID("resume-overlay"))(
	{
		layout = {
			sizing = {clay.SizingFixed(1920), clay.SizingFixed(1080)},
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = {0, 0, 0, 160},
		floating = {attachTo = .Root, zIndex = 10},
	},
	) {
		if clay.UI(clay.ID("resume-dialog"))(
		{
			layout = {
				sizing = {clay.SizingFixed(760), clay.SizingFit()},
				padding = clay.PaddingAll(40),
				childGap = 28,
				layoutDirection = .TopToBottom,
			},
			backgroundColor = SURFACE,
			cornerRadius = clay.CornerRadiusAll(24),
		},
		) {
			label("continue watching?", 1)
			if clay.UI()(
			{layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}, childGap = 16}},
			) {
				for start_over, i in ([]bool{false, true}) {
					active := resume.start_over == start_over
					hovered := clay.PointerOver(clay.ID("resume-choice", u32(i)))
					if clay.UI(clay.ID("resume-choice", u32(i)))(
					{
						layout = {
							sizing = {clay.SizingGrow(), clay.SizingFixed(64)},
							padding = {18, 18, 0, 0},
							childAlignment = {x = .Center, y = .Center},
						},
						backgroundColor = active ? TEXT : (hovered ? MUTED : FOCUS),
						cornerRadius = clay.CornerRadiusAll(14),
					},
					) {label(start_over ? "start from beginning" : fmt.tprintf("resume at %s", time_label(resume.position)), 0, active || hovered ? SURFACE : TEXT, .None)}
				}
			}
		}
	}
}
