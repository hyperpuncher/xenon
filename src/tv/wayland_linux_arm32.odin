package main

import "core:c"

WL_Message :: struct {
	name, signature: cstring,
	types:           ^^WL_Interface,
}
WL_Interface :: struct {
	name:                  cstring,
	version, method_count: c.int,
	methods:               ^WL_Message,
	event_count:           c.int,
	events:                ^WL_Message,
}
WL_Registry_Listener :: struct {
	global:        proc "c" (data, registry: rawptr, name: u32, interface: cstring, version: u32),
	global_remove: proc "c" (data, registry: rawptr, name: u32),
}
WL_Shell_Listener :: struct {
	ping:       proc "c" (data, surface: rawptr, serial: u32),
	configure:  proc "c" (data, surface: rawptr, edges: u32, width, height: i32),
	popup_done: proc "c" (data, surface: rawptr),
}
WL_Webos_Listener :: struct {
	state_changed:         proc "c" (data, surface: rawptr, state: u32),
	position_changed:      proc "c" (data, surface: rawptr, x, y: i32),
	close:                 proc "c" (data, surface: rawptr),
	exposed:               proc "c" (data, surface, rectangles: rawptr),
	state_about_to_change: proc "c" (data, surface: rawptr, state: u32),
}
foreign import wayland "system:wayland-client"
foreign wayland {
	wl_display_roundtrip :: proc(display: rawptr) -> c.int ---
	wl_display_flush :: proc(display: rawptr) -> c.int ---
	wl_proxy_add_listener :: proc(proxy, listener, data: rawptr) -> c.int ---
	wl_proxy_destroy :: proc(proxy: rawptr) ---
	wl_proxy_get_version :: proc(proxy: rawptr) -> u32 ---
	wl_proxy_marshal_flags :: proc(proxy: rawptr, opcode: u32, interface: ^WL_Interface, version, flags: u32, #c_vararg args: ..any) -> rawptr ---
	wl_registry_interface, wl_shell_interface, wl_shell_surface_interface, wl_surface_interface: WL_Interface
}

// Protocol descriptions from the webOS shell XML, expressed directly in Odin.
webos_types: [4]^WL_Interface
webos_requests := [2]WL_Message {
	{"get_system_pip", "", &webos_types[0]},
	{"get_shell_surface", "no", &webos_types[2]},
}
webos_surface_requests := [5]WL_Message {
	{"set_location_hint", "u", &webos_types[0]},
	{"set_state", "u", &webos_types[0]},
	{"set_property", "ss", &webos_types[0]},
	{"set_key_mask", "u", &webos_types[0]},
	{"set_size", "ii", &webos_types[0]},
}
webos_events := [5]WL_Message {
	{"state_changed", "u", &webos_types[0]},
	{"position_changed", "ii", &webos_types[0]},
	{"close", "", &webos_types[0]},
	{"exposed", "a", &webos_types[0]},
	{"state_about_to_change", "u", &webos_types[0]},
}
wl_webos_shell_interface := WL_Interface{"wl_webos_shell", 1, 2, &webos_requests[0], 0, nil}
webos_surface := WL_Interface {
	"wl_webos_shell_surface",
	1,
	5,
	&webos_surface_requests[0],
	5,
	&webos_events[0],
}

wl_display_get_registry :: proc(display: rawptr) -> rawptr {
	return wl_proxy_marshal_flags(
		display,
		1,
		&wl_registry_interface,
		wl_proxy_get_version(display),
		0,
		rawptr(nil),
	)
}
wl_registry_bind :: proc(
	registry: rawptr,
	name: u32,
	interface: ^WL_Interface,
	version: u32,
) -> rawptr {
	return wl_proxy_marshal_flags(
		registry,
		0,
		interface,
		version,
		0,
		name,
		interface.name,
		version,
		rawptr(nil),
	)
}
wl_shell_get_shell_surface :: proc(shell, surface: rawptr) -> rawptr {
	return wl_proxy_marshal_flags(
		shell,
		0,
		&wl_shell_surface_interface,
		wl_proxy_get_version(shell),
		0,
		rawptr(nil),
		surface,
	)
}
wl_shell_surface_pong :: proc(surface: rawptr, serial: u32) {wl_proxy_marshal_flags(
		surface,
		0,
		nil,
		wl_proxy_get_version(surface),
		0,
		serial,
	)}
wl_shell_surface_set_class :: proc(surface: rawptr, name: cstring) {wl_proxy_marshal_flags(
		surface,
		9,
		nil,
		wl_proxy_get_version(surface),
		0,
		name,
	)}
wl_shell_surface_set_toplevel :: proc(surface: rawptr) {wl_proxy_marshal_flags(
		surface,
		3,
		nil,
		wl_proxy_get_version(surface),
		0,
	)}
wl_webos_shell_get_shell_surface :: proc(shell, surface: rawptr) -> rawptr {
	return wl_proxy_marshal_flags(
		shell,
		1,
		&webos_surface,
		wl_proxy_get_version(shell),
		0,
		rawptr(nil),
		surface,
	)
}
wl_webos_shell_surface_set_property :: proc(
	surface: rawptr,
	name, value: cstring,
) {wl_proxy_marshal_flags(surface, 2, nil, wl_proxy_get_version(surface), 0, name, value)}
wl_webos_shell_surface_set_state :: proc(surface: rawptr, state: u32) {wl_proxy_marshal_flags(
		surface,
		1,
		nil,
		wl_proxy_get_version(surface),
		0,
		state,
	)}
