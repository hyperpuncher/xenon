#+test
package player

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
