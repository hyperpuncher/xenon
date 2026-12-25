#+test
package player

import ui "../browser"
import "core:testing"

@(test)
report_progress_filters_unknown_positions_and_marks_finished :: proc(t: ^testing.T) {
	State :: struct {
		calls:    int,
		position: f64,
		finished: bool,
	}
	state: State
	cb :: proc(data: rawptr, position: f64, finished: bool) {
		s := cast(^State)data
		s.calls += 1
		s.position = position
		s.finished = finished
	}
	req := Request {
		save_progress = cb,
		progress_data = &state,
	}

	report_progress(req, -1, 1000)
	testing.expect_value(t, state.calls, 0)

	report_progress(req, 120, 1000)
	testing.expect_value(t, state.calls, 1)
	testing.expect_value(t, state.position, 120)
	testing.expect(t, !state.finished)

	report_progress(req, 960, 1000)
	testing.expect_value(t, state.calls, 2)
	testing.expect(t, state.finished)

	report_progress(req, -1, 0, eof = true)
	testing.expect_value(t, state.calls, 3)
	testing.expect(t, state.finished)
}

@(test)
paused_playback_restart_marks_controls_dirty :: proc(t: ^testing.T) {
	req: Request
	res: Result
	controls: ui.Player_Controls
	started := false
	paused := false
	ev := MPV_Event {
		event_id = .PLAYBACK_RESTART,
	}

	testing.expect(t, !handle_mpv_event(nil, &ev, req, &res, &controls, &started, &paused, true))
	testing.expect(t, started)
	testing.expect(t, controls.dirty)

	controls.dirty = false
	testing.expect(t, !handle_mpv_event(nil, &ev, req, &res, &controls, &started, &paused, true))
	testing.expect(t, !controls.dirty)

	paused = true
	testing.expect(t, !handle_mpv_event(nil, &ev, req, &res, &controls, &started, &paused, true))
	testing.expect(t, controls.dirty)
}
