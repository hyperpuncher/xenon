package playback

import "core:strings"

sidecar_format :: proc(url: string) -> cstring {
	path := url
	if query := strings.index_byte(path, '?'); query >= 0 {path = path[:query]}
	path = strings.to_lower(path, context.temp_allocator)
	if strings.has_suffix(path, ".srt") {return "srt"}
	if strings.has_suffix(path, ".ass") || strings.has_suffix(path, ".ssa") {return "ass"}
	return nil
}

// A sidecar is a separate demuxer with one subtitle stream and no media queues.
open_sidecar :: proc(url: string) -> (reader: ^Reader, track: Subtitle_Track) {
	format := sidecar_format(url)
	if format == nil {return nil, {}}
	input := av_find_input_format(format)
	if input == nil {return nil, {}}
	path := strings.clone_to_cstring(url)
	defer delete(path)
	r := reader_create(path)
	defer if reader == nil {reader_close(r)}
	if open_input(r, input, 2 * 1024 * 1024) < 0 {return nil, {}}
	r.indices = {-1, -1}
	find_subtitles(r, {})
	if len(r.info.subtitles) != 1 {return nil, {}}
	track = r.info.subtitles[0]
	if !reader_select_subtitle(r, track.index) {return nil, {}}
	reader = r
	return
}
