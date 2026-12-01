package player

import sdl "vendor:sdl3"

External_Sub :: struct {
	url:   string,
	title: string,
	lang:  string,
}

Request :: struct {
	url:        string,
	export_url: string,
	title:      string,
	start_sec:  f64,
	subtitles:  []External_Sub,
	renderer:   ^sdl.Renderer,
}

Result :: struct {
	position: f64,
	duration: f64,
	finished: bool,
	err:      string,
}

play :: proc(req: Request) -> Result {
	return play_platform(req)
}
