#+test
package main

import "core:testing"

@(test)
panel_replies_select_native_dimensions_without_model_names :: proc(t: ^testing.T) {
	for sample in ([]struct {
			payload: string,
			size:    [2]i32,
		}{{`{"returnValue":true,"width":3840,"height":2160}`, {3840, 2160}}, {`{"returnValue":true,"width":7680,"height":4320,"UHD":true}`, {7680, 4320}}, {`{"returnValue":true,"width":1366,"height":768}`, {1366, 768}}, {`{"returnValue":true,"UHD":"true"}`, {3840, 2160}}, {`{"returnValue":true,"UHD":true}`, {3840, 2160}}, {`{"returnValue":true,"UHD":"false"}`, {1920, 1080}}, {`{"returnValue":true,"UHD":false}`, {1920, 1080}}}) {
		size, ok := panel_resolution(sample.payload)
		testing.expect(t, ok && size == sample.size, sample.payload)
	}
	for payload in ([]string{`{"returnValue":false,"width":3840,"height":2160}`, `{"returnValue":true,"width":0,"height":2160}`, `{"returnValue":true,"width":3840}`, `{"returnValue":true,"width":4294967296,"height":2160}`, `{"returnValue":true,"UHD":"unknown"}`, `not JSON`}) {
		_, ok := panel_resolution(payload)
		testing.expect(t, !ok, payload)
	}
}
