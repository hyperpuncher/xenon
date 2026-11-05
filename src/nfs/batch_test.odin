#+test
package nfs

import "core:slice"
import "core:testing"

@(test)
cancelled_batch_does_not_start_any_network_operations :: proc(t: ^testing.T) {
	cancelled := true
	requests := [2]Read_Request{{path = "/a.nfo", size = 20}, {path = "/b.nfo", size = 20}}
	read_many(nil, requests[:], &cancelled)
	for request in requests {testing.expect_value(t, request.error, i32(-125)); testing.expect(t, request.data == nil)}
}

@(test)
oversized_metadata_is_rejected_before_allocation_or_network_access :: proc(t: ^testing.T) {
	cancelled: bool
	requests := [1]Read_Request{{path = "/oversized.nfo", size = 3 * 1024 * 1024}}
	read_many(nil, requests[:], &cancelled)
	testing.expect_value(t, requests[0].error, i32(-27))
	testing.expect(t, requests[0].data == nil)
}

@(test)
cached_metadata_does_not_start_network_operations :: proc(t: ^testing.T) {
	cancelled: bool
	first := []u8{1, 2, 3}
	second := []u8{4, 5}
	requests := [2]Read_Request {
		{path = "/a.nfo", size = 3, data = first},
		{path = "/b.nfo", size = 2, data = second},
	}
	read_many(nil, requests[:], &cancelled)
	testing.expect(
		t,
		slice.equal(requests[0].data, first) && slice.equal(requests[1].data, second),
	)
	for request in requests {testing.expect_value(t, request.error, i32(0))}
}
