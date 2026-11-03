#+test
package main

import p "../playback"
import "core:encoding/json"
import "core:testing"

@(test)
native_load_requests_preserve_all_existing_audio_variants :: proc(t: ^testing.T) {
	// Captured from the old formatter before replacing it with typed requests.
	fixture :: #load("testdata/native-load.json", string)
	expected, err := json.parse(fixture, .JSON)
	assert(err == .None)
	defer json.destroy_value(expected)
	variants := expected.(json.Object)
	for name, i in ([4]string{"aac", "ac3", "eac3", "dts"}) {
		codec := i32(i + 1)
		info := p.Info {
			width         = 3840,
			height        = 2160,
			fps_num       = 24000,
			fps_den       = 1001,
			video_codec   = 2,
			audio_codec   = codec,
			sample_rate   = 44100,
			channels      = codec == 1 ? 2 : 6,
			audio_profile = codec == 3 ? 30 : 2,
		}
		data, ok := native_load_request("org.hyperpuncher.xenon", info, 84.384)
		defer delete(data)
		if !testing.expect(t, ok) {return}
		actual, parse_error := json.parse(data, .JSON)
		if !testing.expect(t, parse_error == .None) {return}
		defer json.destroy_value(actual)
		canonical, encode_error := json.marshal(actual, {sort_maps_by_key = true})
		assert(encode_error == nil)
		defer delete(canonical)
		reference, reference_error := json.marshal(variants[name], {sort_maps_by_key = true})
		assert(reference_error == nil)
		defer delete(reference)
		testing.expect(t, string(canonical) == string(reference), name)
	}
}
