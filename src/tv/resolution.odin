package main

import "core:encoding/json"

// Panel dimensions take precedence. Older webOS exposes the UHD capability.
panel_resolution :: proc(payload: string) -> (size: [2]i32, ok: bool) {
	value, err := json.parse(payload, .JSON, parse_integers = true)
	if err != .None {return}
	defer json.destroy_value(value)
	object, object_ok := value.(json.Object)
	if !object_ok {return}
	success, _ := object["returnValue"].(json.Boolean)
	if !bool(success) {return}
	width, have_width := object["width"].(json.Integer)
	height, have_height := object["height"].(json.Integer)
	if have_width &&
	   have_height &&
	   width > 0 &&
	   height > 0 &&
	   width <= i64(max(i32)) &&
	   height <= i64(max(i32)) {
		return {i32(width), i32(height)}, true
	}
	#partial switch uhd in object["UHD"] {
	case json.Boolean:
		return bool(uhd) ? [2]i32{3840, 2160} : [2]i32{1920, 1080}, true
	case json.String:
		if uhd == "true" {return {3840, 2160}, true}
		if uhd == "false" {return {1920, 1080}, true}
	}
	return
}
