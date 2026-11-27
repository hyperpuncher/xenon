#+test
package playback

import queue "core:container/queue"
import "core:sync"
import "core:testing"
import "core:time"

wait_until_buffered :: proc(s: ^Session, end: f64, eof: bool = false) -> bool {
	start := time.tick_now()
	for time.tick_since(start) < 5 * time.Second {
		sync.mutex_lock(&s.mutex)
		ready :=
			s.ready &&
			(!eof || s.eof) &&
			queue.len(s.packets[0]) > 0 &&
			queue.back(&s.packets[0]).info.pts >= end
		failed := s.error != 0
		sync.mutex_unlock(&s.mutex)
		if ready || failed {return ready && !failed}
		time.sleep(time.Millisecond)
	}
	return false
}

@(test)
seek_wakes_a_full_reader_and_applies_the_latest_target :: proc(t: ^testing.T) {
	path := fixture("long.mp4")
	defer delete(path)
	s := open(string(path))
	if !testing.expect(t, s != nil) {return}
	defer close(s)
	if !testing.expect(t, wait_until_buffered(s, 19)) {return}
	for i in 0 ..< 100 {
		if !testing.expect(t, seek(s, f64(i * 7 % 26))) {return}
		time.sleep(time.Millisecond)
	}
	testing.expect(t, seek(s, 5))
	if !testing.expect(t, wait_until_buffered(s, 24)) {return}
	sync.mutex_lock(&s.mutex)
	testing.expect_value(t, s.error, 0)
	for &packets in s.packets[:2] {
		if !testing.expect(t, queue.len(packets) > 0) {continue}
		// The fixture has a keyframe every three seconds. A seek to five
		// can preroll from the second segment, but must not leak the first.
		for i in 0 ..< queue.len(packets) {
			pts := queue.get(&packets, i).info.pts
			if !testing.expect(t, 2.9 <= pts && pts <= 25, "packet outside final seek window") {
				break
			}
		}
		testing.expect(t, queue.front(&packets).info.pts <= 5)
	}
	sync.mutex_unlock(&s.mutex)
}

@(test)
reader_can_seek_back_after_eof :: proc(t: ^testing.T) {
	path := fixture("avc-aac.mp4")
	defer delete(path)
	s := open(string(path))
	if !testing.expect(t, s != nil) {return}
	defer close(s)
	if !testing.expect(t, wait_until_buffered(s, 2.9, true)) {return}
	testing.expect(t, seek(s, 2))
	if !testing.expect(t, wait_until_buffered(s, 2.9, true)) {return}
	testing.expect(t, seek(s, 0))
	if !testing.expect(t, wait_until_buffered(s, 2.9, true)) {return}
	sync.mutex_lock(&s.mutex)
	testing.expect_value(t, s.error, 0)
	testing.expect_value(t, queue.front(&s.packets[0]).info.pts, f64(0))
	testing.expect(t, queue.len(s.packets[1]) > 0)
	sync.mutex_unlock(&s.mutex)
	stop(s)
	testing.expect(t, !seek(s, 1))
}
