package playback

import queue "core:container/queue"
import "core:strings"
import "core:sync"
import "core:thread"

MAX_BYTES :: 16 * 1024 * 1024
Session :: struct {
	reader:              ^Reader,
	worker:              ^thread.Thread,
	mutex:               sync.Mutex,
	changed:             sync.Cond,
	packets:             [2]queue.Queue(^Packet),
	info:                Info,
	ready, stopped, eof: bool,
	error, audio_stream: i32,
	bytes:               i64,
	position:            f64,
	start:               f64,
}

// One worker owns the demuxer. Hold mutex when reading shared state or queues.
open :: proc(source: string, position: f64 = 0, audio_stream: i32 = -1) -> ^Session {
	s := new(Session)
	path := strings.clone_to_cstring(source)
	s.reader = reader_create(path)
	delete(path)
	if s.reader == nil {free(s); return nil}
	s.audio_stream, s.position, s.start = audio_stream, position, position
	s.worker = thread.create(work)
	if s.worker == nil {reader_close(s.reader); free(s); return nil}
	s.worker.data = s
	thread.start(s.worker)
	return s
}

work :: proc(worker: ^thread.Thread) {
	s := cast(^Session)worker.data
	result := reader_open(s.reader, s.audio_stream, s.start)
	sync.mutex_lock(&s.mutex)
	if result < 0 {s.error = result; sync.mutex_unlock(&s.mutex); return}
	reader_info(s.reader, &s.info)
	s.ready = true
	sync.mutex_unlock(&s.mutex)
	for {
		packet := reader_next(s.reader, &result)
		if packet == nil {
			sync.mutex_lock(&s.mutex)
			if !s.stopped {if result == EOF {s.eof = true} else {s.error = result}}
			sync.mutex_unlock(&s.mutex)
			return
		}
		info: Packet_Info
		packet_info(packet, &info)
		if info.size >
		   MAX_BYTES {packet_free(packet); sync.mutex_lock(&s.mutex); s.error = -12; sync.mutex_unlock(&s.mutex); return}
		sync.mutex_lock(&s.mutex)
		for !s.stopped && (s.bytes + i64(info.size) > MAX_BYTES || info.pts > s.position + 10) {
			sync.cond_wait(&s.changed, &s.mutex)
		}
		if s.stopped {sync.mutex_unlock(&s.mutex); packet_free(packet); return}
		ok, _ := queue.push_back(&s.packets[info.track], packet)
		if ok {s.bytes += i64(info.size)} else {s.error = -12; packet_free(packet)}
		sync.mutex_unlock(&s.mutex)
		if !ok {return}
	}
}

stop :: proc(s: ^Session) {
	if s == nil {return}
	sync.mutex_lock(&s.mutex)
	if s.stopped {sync.mutex_unlock(&s.mutex); return}
	s.stopped = true
	reader_cancel(s.reader)
	sync.cond_broadcast(&s.changed)
	sync.mutex_unlock(&s.mutex)
	thread.join(s.worker)
}

close :: proc(s: ^Session) {
	if s == nil {return}
	stop(s)
	for &packets in s.packets {
		for queue.len(packets) > 0 {packet_free(queue.pop_front(&packets))}
		queue.destroy(&packets)
	}
	reader_close(s.reader)
	thread.destroy(s.worker)
	free(s)
}

video_name :: proc(codec: i32) -> string {
	switch codec {case 1:
		return "H264"; case 2:
		return "H265"; case 3:
		return "VP9"; case 4:
		return "AV1"}
	return ""
}
audio_name :: proc(codec: i32) -> string {
	switch codec {case 1:
		return "AAC"; case 2:
		return "AC3"; case 3:
		return "AC3 PLUS"; case 4:
		return "DTS"}
	return ""
}
