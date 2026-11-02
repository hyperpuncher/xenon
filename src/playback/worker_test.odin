#+test
package playback

import queue "core:container/queue"
import "core:sync"
import "core:testing"
import "core:time"

@(test)
stop_wakes_a_worker_at_the_read_ahead_limit :: proc(t: ^testing.T) {
	path := fixture("long.mp4")
	defer delete(path)
	session := open(string(path))
	if !testing.expect(t, session != nil) {return}
	defer close(session)
	started := time.tick_now()
	buffered: bool
	for time.tick_since(started) < 5 * time.Second {
		sync.mutex_lock(&session.mutex)
		if queue.len(session.packets[0]) > 0 {
			buffered = queue.back(&session.packets[0]).info.pts > 19
		}
		failed := session.error != 0
		sync.mutex_unlock(&session.mutex)
		if buffered || failed {break}
		time.sleep(10 * time.Millisecond)
	}
	sync.mutex_lock(&session.mutex)
	testing.expect_value(t, session.error, 0)
	testing.expect(t, buffered && !session.eof)
	testing.expect(t, session.bytes > 0 && session.bytes <= MAX_BYTES)
	if buffered {testing.expect(t, queue.back(&session.packets[0]).info.pts <= 20)}
	sync.mutex_unlock(&session.mutex)
	started = time.tick_now()
	stop(session)
	stop(session)
	testing.expect(
		t,
		time.tick_since(started) < time.Second,
		"stop must wake the producer, not wait for a consumer",
	)
}
