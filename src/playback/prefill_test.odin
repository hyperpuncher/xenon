#+test
package playback

import queue "core:container/queue"
import "core:sync"
import "core:testing"

@(test)
exhausted_seek_does_not_wait_for_audio_that_has_ended :: proc(t: ^testing.T) {
	path := fixture("short-audio.mp4")
	defer delete(path)
	s := open(string(path), 2.5)
	if !testing.expect(t, s != nil) {return}
	defer close(s)
	if !testing.expect(t, wait_until_buffered(s, 2.9, true)) {return}
	sync.mutex_lock(&s.mutex)
	defer sync.mutex_unlock(&s.mutex)
	testing.expect_value(t, s.error, 0)
	if queue.len(s.packets[1]) > 0 {
		last_audio := queue.back(&s.packets[1]).info
		testing.expect(t, last_audio.pts + last_audio.duration <= 2.5)
	}
	ready, exhausted := prefill(s, 2.5)
	testing.expect(
		t,
		!ready && exhausted,
		"audio pre-roll before the target cannot finish prefill at EOF",
	)
}

@(test)
short_playable_tail_is_ready_until_its_packets_are_consumed :: proc(t: ^testing.T) {
	path := fixture("avc-aac.mp4")
	defer delete(path)
	s := open(string(path), 2.9)
	if !testing.expect(t, s != nil) {return}
	defer close(s)
	if !testing.expect(t, wait_until_buffered(s, 2.9, true)) {return}
	sync.mutex_lock(&s.mutex)
	defer sync.mutex_unlock(&s.mutex)
	ready, exhausted := prefill(s, 2.9)
	testing.expect(t, ready && !exhausted, "a playable EOF tail need not contain half a second")
	clear_packets(s)
	ready, exhausted = prefill(s, 2.9)
	testing.expect(t, !ready && exhausted)
}
