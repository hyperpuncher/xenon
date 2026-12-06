#+test
package browser

import clay "../../vendor/clay"
import pref "../preferences"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
settings_edit_priorities_block_library_input_and_retain_failed_saves :: proc(t: ^testing.T) {
	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	handle_key(sdl.K_S)
	testing.expect(t, settings_open)
	handle_key(sdl.K_RIGHT)
	testing.expect_value(t, preferences.audio[0], pref.Language.jpn)
	testing.expect_value(t, preferences.audio[1], pref.Language.eng)
	before := selected
	library_wheel({integer_y = -1})
	testing.expect_value(t, selected, before)
	testing.expect_value(t, settings_row, 1)
	assert(draw(renderer))
	button := clay.GetElementData(clay.ID("settings-change", 13)).boundingBox
	x, y: f32
	assert(
		sdl.RenderCoordinatesToWindow(
			renderer,
			button.x + button.width / 2,
			button.y + button.height / 2,
			&x,
			&y,
		),
	)
	library_pointer(renderer, x, y, false, false)
	testing.expect_value(t, preferences.subtitles[0], pref.Language.eng)
	library_pointer(renderer, x, y, true, true)
	testing.expect_value(t, preferences.subtitles[0], pref.Language.jpn)
	testing.expect_value(t, preferences.audio[0], pref.Language.jpn)
	save_settings = proc(_: pref.Config) -> bool {return false}
	handle_key(sdl.K_ESCAPE)
	testing.expect(t, settings_open && settings_dirty && settings_error != "")
	save_settings = nil
	handle_key(sdl.K_ESCAPE)
	testing.expect(t, !settings_open && !settings_dirty)
}

@(test)
nfs_dialog_validates_strips_scheme_saves_config_and_opens_from_settings :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-nfs-dlg-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	cfg_path := fmt.aprintf("%s/config.json", root)
	defer delete(cfg_path)

	surface := sdl.CreateSurface(1280, 800, .RGBA32)
	assert(surface != nil)
	defer sdl.DestroySurface(surface)
	renderer := sdl.CreateSoftwareRenderer(surface)
	assert(renderer != nil)
	defer sdl.DestroyRenderer(renderer)
	assert(init(renderer))
	defer close()
	defer {
		nfs_test_request = nil
		nfs_apply_config = nil
		close_settings_store()
	}

	settings_path = strings.clone(cfg_path)
	save_settings = proc(config: pref.Config) -> bool {return pref.save(settings_path, config)}

	// Open Settings -> enter NFS Library row -> opens NFS popup.
	open_settings()
	settings_row = SETTINGS_NFS_ROW
	assert(draw(renderer))
	handle_key(sdl.K_RETURN)
	testing.expect(t, nfs_dlg.open && !nfs_dlg.required)
	assert(draw(renderer))

	// Invalid input stays open with status error.
	handle_text_input("badhost")
	handle_key(sdl.K_DOWN)
	handle_key(sdl.K_DOWN)
	handle_key(sdl.K_RETURN)
	testing.expect(t, nfs_dlg.open && nfs_dlg.status != "")

	// Clear field 0, paste full nfs:// URL (auto-strips prefix), edit root, save.
	for len(nfs_dlg.fields[0]) > 0 {handle_key(sdl.K_BACKSPACE)}
	handle_text_input("nfs://192.0.2.1/data")
	testing.expect_value(t, string(nfs_dlg.fields[0][:]), "192.0.2.1/data")
	handle_key(sdl.K_DOWN)
	handle_text_input("media")
	testing.expect_value(t, string(nfs_dlg.fields[1][:]), "/media")
	assert(draw(renderer))

	// Async test failure keeps dialog open; success commits config.json and closes dialogs.
	nfs_test_request = proc(_, _: string) -> bool {return true}
	handle_key(sdl.K_RETURN)
	testing.expect(t, nfs_dlg.busy && nfs_dlg.pending_save)
	nfs_dialog_test_done(false, "Mount failed: timeout")
	testing.expect(t, nfs_dlg.open && !nfs_dlg.busy && nfs_dlg.status == "Mount failed: timeout")

	handle_key(sdl.K_RETURN)
	nfs_dialog_test_done(true, "Connected (2 entries)")
	testing.expect(t, !nfs_dlg.open && !settings_open)
	testing.expect_value(t, preferences.export_url, "nfs://192.0.2.1/data")
	testing.expect_value(t, preferences.media_root, "/media")

	reloaded, ok := pref.load(cfg_path)
	defer pref.destroy(&reloaded)
	testing.expect(
		t,
		ok && reloaded.export_url == "nfs://192.0.2.1/data" && reloaded.media_root == "/media",
	)
}
