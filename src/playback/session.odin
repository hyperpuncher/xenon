package playback

import pref "../preferences"
import queue "core:container/queue"
import "core:math"
import "core:strings"
import "core:sync"
import "core:thread"

MAX_BYTES :: 150 * 1024 * 1024
MAX_SECONDS :: 20.0
Session :: struct {
	reader:                              ^Reader,
	worker:                              ^thread.Thread,
	mutex:                               sync.Mutex,
	changed:                             sync.Cond,
	packets:                             [3]queue.Queue(^Packet),
	info:                                Info,
	ready, stopped, eof, seek_requested: bool,
	error, audio_stream:                 i32,
	subtitle_stream:                     i32,
	bytes:                               i64,
	position, start:                     f64,
	preferences:                         pref.Config,
	initial_subtitle:                    i32,
}

// Call with the mutex held. EOF cannot refill a missing video or audio queue.
prefill :: proc(s: ^Session, target: f64) -> (ready, exhausted: bool) {
	ready = true
	for &packets, track in s.packets[:2] {
		if queue.len(packets) == 0 {return false, s.eof}
		head, tail := queue.front(&packets).info, queue.back(&packets).info
		// Audio before the target is discarded by the player, not fed as pre-roll.
		if track == 1 && tail.pts + tail.duration <= target {return false, s.eof}
		if !s.eof && tail.pts + tail.duration - max(target, head.pts) < 0.5 {ready = false}
	}
	return ready, false
}

// One worker owns the demuxer. Hold mutex when reading shared state or queues.
open :: proc(
	source: string,
	position: f64 = 0,
	audio_stream: i32 = -1,
	preferences: pref.Config = pref.DEFAULT,
	subtitle: i32 = -2,
) -> ^Session {
	s := new(Session)
	path := strings.clone_to_cstring(source)
	s.reader = reader_create(path)
	delete(path)
	if s.reader == nil {free(s); return nil}
	s.audio_stream, s.position, s.start = audio_stream, position, position
	s.preferences, s.initial_subtitle = preferences, subtitle
	s.worker = thread.create(work)
	if s.worker == nil {reader_close(s.reader); free(s); return nil}
	s.worker.data = s
	thread.start(s.worker)
	return s
}

// Call with the mutex held, or after the worker has stopped.
clear_packets :: proc(s: ^Session) {
	for &packets in s.packets {
		for queue.len(packets) > 0 {packet_free(queue.pop_front(&packets))}
	}
	s.bytes = 0
}

// Keep the NFS connection, demuxer, stream metadata, and seek index open.
seek :: proc(s: ^Session, target: f64) -> bool {
	if s == nil || target < 0 || math.is_nan(target) || math.is_inf(target) {return false}
	sync.mutex_lock(&s.mutex)
	defer sync.mutex_unlock(&s.mutex)
	if s.stopped || s.error != 0 {return false}
	clear_packets(s)
	s.position, s.start = target, target
	s.ready, s.eof, s.seek_requested = false, false, true
	sync.cond_signal(&s.changed)
	return true
}

work :: proc(worker: ^thread.Thread) {
	s := cast(^Session)worker.data
	sync.mutex_lock(&s.mutex)
	start := s.start
	sync.mutex_unlock(&s.mutex)
	result := reader_open(s.reader, s.audio_stream, start, s.preferences, s.initial_subtitle)
	sync.mutex_lock(&s.mutex)
	defer sync.mutex_unlock(&s.mutex)
	reader_info(s.reader, &s.info)
	if result < 0 {s.error = result; return}
	s.subtitle_stream = s.info.subtitle_stream
	s.ready = !s.seek_requested
	for !s.stopped {
		if s.seek_requested {
			target := s.start
			s.seek_requested = false
			subtitle := s.subtitle_stream
			sync.mutex_unlock(&s.mutex)
			if subtitle !=
			   s.reader.info.subtitle_stream {_ = reader_select_subtitle(s.reader, subtitle)}
			result = reader_seek(s.reader, target)
			sync.mutex_lock(&s.mutex)
			if s.seek_requested {continue}
			if result < 0 {s.error = result; return}
			s.info.subtitle_stream = s.reader.info.subtitle_stream
			s.ready = true
		}
		if s.eof {sync.cond_wait(&s.changed, &s.mutex); continue}
		sync.mutex_unlock(&s.mutex)
		packet := reader_next(s.reader, &result)
		sync.mutex_lock(&s.mutex)
		if s.stopped || s.seek_requested {packet_free(packet); continue}
		if packet == nil {
			if result != EOF {s.error = result; return}
			s.eof = true
			continue
		}
		info := packet.info
		if packet.bytes > MAX_BYTES {packet_free(packet); s.error = -12; return}
		for !s.stopped &&
		    !s.seek_requested &&
		    (s.bytes + packet.bytes > MAX_BYTES || info.pts > s.position + MAX_SECONDS) {
			sync.cond_wait(&s.changed, &s.mutex)
		}
		if s.stopped || s.seek_requested {packet_free(packet); continue}
		ok, _ := queue.push_back(&s.packets[info.track], packet)
		if !ok {packet_free(packet); s.error = -12; return}
		s.bytes += packet.bytes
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
	clear_packets(s)
	for &packets in s.packets {queue.destroy(&packets)}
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
