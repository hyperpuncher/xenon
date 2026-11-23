package player

Request :: struct {
	url:       string,
	title:     string,
	start_sec: f64,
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
