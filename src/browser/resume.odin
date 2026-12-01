package browser

import "../library"

resume_lookup: proc(path: string) -> f64
played_lookup: proc(item: library.Item) -> i64
play_start: f64

request_play :: proc() {
	path := catalog.items[visible[selected]].media_path
	notice = ""
	play_start = resume_lookup != nil ? max(0, resume_lookup(path)) : 0
	play_request = path
}
