package main

import "base:runtime"
import "core:c"
import "core:fmt"
import sdl "vendor:sdl3"

Panel_Query :: struct {
	size:        [2]i32,
	done, valid: bool,
}
panel_size: [2]i32

panel_reply :: proc "c" (_: rawptr, message: rawptr, data: rawptr) -> bool {
	context = runtime.default_context()
	query := cast(^Panel_Query)data
	query.size, query.valid = panel_resolution(string(LSMessageGetPayload(message)))
	query.done = true
	return true
}

query_panel_size :: proc() -> [2]i32 {
	for request in ([]struct {
			uri, payload: cstring,
		}{{"luna://com.webos.service.panelcontroller/getPanelResolution", "{}"}, {"luna://com.webos.service.tv.systemproperty/getSystemInfo", "{\"keys\":[\"UHD\"]}"}}) {
		error: LS_Error
		LSErrorInit(&error)
		defer LSErrorFree(&error)
		query: Panel_Query
		token: c.ulong
		if !LSCallOneReply(
			bus,
			request.uri,
			request.payload,
			panel_reply,
			&query,
			&token,
			&error,
		) {continue}
		started := sdl.GetTicks()
		for !query.done && sdl.GetTicks() - started < 1500 {poll_services(); sdl.Delay(1)}
		if !query.done {
			// The callback must not keep a pointer to this stack after a timeout.
			_ = LSCallCancel(bus, token, &error)
		}
		if query.valid {
			fmt.printf("native panel=%dx%d source=%s\n", query.size[0], query.size[1], request.uri)
			return query.size
		}
	}
	fmt.eprintln("native panel resolution unavailable; using SDL display dimensions")
	return {}
}

create_window :: proc() -> ^sdl.Window {
	_ = sdl.GL_SetAttribute(.CONTEXT_PROFILE_MASK, i32(sdl.GL_CONTEXT_PROFILE_ES))
	_ = sdl.GL_SetAttribute(.CONTEXT_MAJOR_VERSION, 2)
	_ = sdl.GL_SetAttribute(.CONTEXT_MINOR_VERSION, 0)
	_ = sdl.GL_SetAttribute(.ALPHA_SIZE, 8)
	properties := sdl.CreateProperties()
	defer sdl.DestroyProperties(properties)
	_ = sdl.SetBooleanProperty(
		properties,
		sdl.PROP_WINDOW_CREATE_WAYLAND_SURFACE_ROLE_CUSTOM_BOOLEAN,
		true,
	)
	_ = sdl.SetBooleanProperty(properties, sdl.PROP_WINDOW_CREATE_OPENGL_BOOLEAN, true)
	_ = sdl.SetBooleanProperty(properties, sdl.PROP_WINDOW_CREATE_TRANSPARENT_BOOLEAN, true)
	_ = sdl.SetBooleanProperty(properties, sdl.PROP_WINDOW_CREATE_HIGH_PIXEL_DENSITY_BOOLEAN, true)
	bounds: sdl.Rect
	if !sdl.GetDisplayBounds(sdl.GetPrimaryDisplay(), &bounds) {return nil}
	// Size the app buffer, not the system compositor output.
	panel_size = query_panel_size()
	width, height := panel_size[0], panel_size[1]
	if width <= 0 || height <= 0 {width, height = bounds.w, bounds.h}
	_ = sdl.SetNumberProperty(properties, sdl.PROP_WINDOW_CREATE_WIDTH_NUMBER, i64(width))
	_ = sdl.SetNumberProperty(properties, sdl.PROP_WINDOW_CREATE_HEIGHT_NUMBER, i64(height))
	return sdl.CreateWindowWithProperties(properties)
}

WL_MINIMIZED :: 1
WL_FULLSCREEN :: 3
window_display, window_surface: rawptr
window_registry, window_shell, window_role_shell: rawptr
window_shell_surface, window_role_surface: rawptr
window_closing: bool
window_visible := true

registry_listener := WL_Registry_Listener{registry_add, registry_remove}
role_listener := WL_Shell_Listener{role_ping, role_configure, role_popup_done}
shell_listener := WL_Webos_Listener {
	window_state_changed,
	window_position_changed,
	window_close_requested,
	window_exposed,
	window_state_changing,
}

registry_add :: proc "c" (data, registry: rawptr, name: u32, interface: cstring, version: u32) {
	context = runtime.default_context()
	switch string(interface) {
	case "wl_shell":
		window_role_shell = wl_registry_bind(registry, name, &wl_shell_interface, 1)
	case "wl_webos_shell":
		window_shell = wl_registry_bind(registry, name, &wl_webos_shell_interface, 1)
	}
}
registry_remove :: proc "c" (data, registry: rawptr, name: u32) {}
role_ping :: proc "c" (data, surface: rawptr, serial: u32) {context = runtime.default_context()
	wl_shell_surface_pong(surface, serial)}
role_configure :: proc "c" (data, surface: rawptr, edges: u32, width, height: i32) {}
role_popup_done :: proc "c" (data, surface: rawptr) {}

window_state_changed :: proc "c" (data, surface: rawptr, state: u32) {
	context = runtime.default_context()
	window_visible = state != WL_MINIMIZED
	fmt.println("window state:", state)
}
window_position_changed :: proc "c" (data, surface: rawptr, x, y: i32) {}
window_close_requested :: proc "c" (data, surface: rawptr) {window_closing = true}
window_exposed :: proc "c" (data, surface, rectangles: rawptr) {}
window_state_changing :: proc "c" (data, surface: rawptr, state: u32) {}

attach_window :: proc(app_id: cstring, display, surface: rawptr) -> bool {
	webos_types[2], webos_types[3] = &webos_surface, &wl_surface_interface
	window_display, window_surface = display, surface
	if display == nil || surface == nil {return false}
	window_registry = wl_display_get_registry(display)
	wl_proxy_add_listener(window_registry, &registry_listener, nil)
	if wl_display_roundtrip(display) < 0 ||
	   window_shell == nil ||
	   window_role_shell == nil {return false}

	// Match SDL-webOS: wl_shell supplies the role; the LG shell adds properties.
	window_role_surface = wl_shell_get_shell_surface(window_role_shell, surface)
	if window_role_surface == nil {return false}
	wl_proxy_add_listener(window_role_surface, &role_listener, nil)
	wl_shell_surface_set_class(window_role_surface, app_id)
	wl_shell_surface_set_toplevel(window_role_surface)
	window_shell_surface = wl_webos_shell_get_shell_surface(window_shell, surface)
	if window_shell_surface == nil {return false}
	wl_proxy_add_listener(window_shell_surface, &shell_listener, nil)
	wl_webos_shell_surface_set_property(window_shell_surface, "appId", app_id)
	wl_webos_shell_surface_set_property(
		window_shell_surface,
		"_WEBOS_ACCESS_POLICY_KEYS_BACK",
		"true",
	)
	// Leave KEYS_EXIT unclaimed: webOS handles long-back exit.
	wl_webos_shell_surface_set_state(window_shell_surface, WL_FULLSCREEN)
	wl_display_flush(display)
	return true
}

raise_window :: proc() {
	if window_shell_surface == nil {return}
	wl_webos_shell_surface_set_state(window_shell_surface, WL_FULLSCREEN)
	wl_display_flush(window_display)
}

close_window :: proc() {
	proxies := [5]rawptr {
		window_shell_surface,
		window_role_surface,
		window_role_shell,
		window_shell,
		window_registry,
	}
	for proxy in proxies {
		if proxy != nil {wl_proxy_destroy(proxy)}
	}
	window_shell_surface, window_role_surface = nil, nil
	window_role_shell, window_shell, window_registry = nil, nil, nil
	window_display, window_surface = nil, nil
}
