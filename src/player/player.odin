package player

import "../progress"
import sdl "vendor:sdl3"

External_Sub :: struct {
	url:   string,
	title: string,
	lang:  string,
}

Request :: struct {
	url:           string,
	export_url:    string,
	title:         string,
	start_sec:     f64,
	subtitles:     []External_Sub,
	renderer:      ^sdl.Renderer,
	save_progress: proc(data: rawptr, position: f64, finished: bool),
	progress_data: rawptr,
}

Result :: struct {
	position: f64,
	duration: f64,
	finished: bool,
	err:      string,
}

report_progress :: proc(req: Request, position, duration: f64, eof: bool = false) {
	if req.save_progress == nil {return}
	finished := progress.is_finished(position, duration, eof)
	if !finished && position < 0 {return}
	req.save_progress(req.progress_data, position, finished)
}

play :: proc(req: Request) -> Result {
	res := play_platform(req)
	if res.err == "" {
		res.finished = progress.is_finished(res.position, res.duration, res.finished)
	}
	return res
}
