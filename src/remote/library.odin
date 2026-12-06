package remote

import ui "../browser"
import "../cache"
import "../library"
import "../nfs"
import pref "../preferences"
import "../storage"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:thread"
import sdl "vendor:sdl3"

REFRESH_COOLDOWN_MS :: 5_000

Library_Config :: struct {
	export_url, media_root: string,
}

Library_Load :: struct {
	worker:             ^thread.Thread,
	mutex:              sync.Mutex,
	changed:            sync.Cond,
	cancelled:          bool,
	client:             ^nfs.NFS_Context,
	// UI-owned active catalog and state.
	active_catalog:     library.Catalog,
	has_catalog:        bool,
	shown_error:        string,
	active_generation:  u64,
	last_refresh_ms:    u64,
	// Refresh handoff (protected by mutex).
	refresh_requested:  bool,
	refresh_in_flight:  bool,
	refresh_series:     string,
	ready:              bool,
	refresh_ok:         bool,
	pending_catalog:    library.Catalog,
	pending_series_dir: string,
	pending_error:      string,
	// Lazy episode scan handoff (protected by mutex).
	wanted_series:      string,
	wanted_gen:         u64,
	episode_directory:  string,
	episodes:           library.Catalog,
	episodes_ready:     bool,
	episodes_gen:       u64,
}

library_config: Library_Config
library_load: Library_Load
library_cache: cache.Store
loaded_series: [dynamic]string
wake_event: u32

// The result stays in the worker's slot. The event only interrupts the UI wait.
@(private)
wake_ui :: proc() {
	if wake_event == 0 {return}
	event: sdl.Event
	event.type = sdl.EventType(wake_event)
	_ = sdl.PushEvent(&event)
}

@(private)
clear_loaded_series :: proc() {
	for directory in loaded_series {delete(directory)}
	clear(&loaded_series)
}

@(private)
has_series :: proc(catalog: library.Catalog, directory: string) -> bool {
	for item in catalog.items {
		if item.kind == .Series && item.directory == directory {return true}
	}
	return false
}

@(private)
append_loaded_series :: proc(directory: string) {
	for existing in loaded_series {if existing == directory {return}}
	append(&loaded_series, strings.clone(directory))
}

@(private)
merge_episodes :: proc(target, episodes: ^library.Catalog) {
	append(&target.items, ..episodes.items[:])
	append(&target.issues, ..episodes.issues[:])
	if target.artwork == nil && len(episodes.artwork) > 0 {
		target.artwork = make(map[string]library.File_Version)
	}
	for path, version in episodes.artwork {
		if current, found := &target.artwork[path]; found {
			current^ = version
			delete(path)
		} else {
			target.artwork[path] = version
		}
	}
	delete(episodes.artwork)
	episodes.artwork = nil
	delete(episodes.items)
	episodes.items = nil
	delete(episodes.issues)
	episodes.issues = nil
}

export_url :: proc() -> string {
	return library_config.export_url
}

media_url :: proc(path: string) -> string {
	return nfs.file_url(library_config.export_url, path)
}

@(private = "file")
nfs_test: struct {
	worker:             ^thread.Thread,
	done:               bool,
	ok:                 bool,
	url, root, message: string,
}

@(private = "file")
run_nfs_test :: proc(_: ^thread.Thread) {
	client, err := nfs.connect(nfs_test.url)
	defer delete(err)
	if client == nil {
		nfs_test.message =
			err != "" ? fmt.aprintf("Mount failed: %s", err) : strings.clone("Could not connect to NFS share")
	} else {
		defer nfs.nfs_destroy_context(client)
		if entries, listed := list_nfs_entries(client, nfs_test.root); listed {
			nfs_test.ok = true
			nfs_test.message = fmt.aprintf("Connected (%d entries)", len(entries))
			for entry in entries {delete(entry.name)}
			delete(entries)
		} else {
			nfs_test.message = fmt.aprintf("Cannot open media root %s", nfs_test.root)
		}
	}
	sync.atomic_store(&nfs_test.done, true)
	wake_ui()
}

@(private = "file")
close_nfs_test :: proc() {
	if nfs_test.worker != nil {thread.destroy(nfs_test.worker)}
	delete(nfs_test.url)
	delete(nfs_test.root)
	delete(nfs_test.message)
	nfs_test = {}
}

@(private = "file")
start_nfs_test :: proc(export_url, media_root: string) -> bool {
	if nfs_test.worker != nil && !sync.atomic_load(&nfs_test.done) {return false}
	close_nfs_test()
	nfs_test.url = strings.clone(export_url)
	nfs_test.root = strings.clone(media_root)
	nfs_test.worker = thread.create(run_nfs_test)
	if nfs_test.worker == nil {close_nfs_test(); return false}
	thread.start(nfs_test.worker)
	return true
}

@(private = "file")
start_library_session :: proc(export_url, media_root: string) {
	library_load = {}
	delete(library_config.export_url)
	delete(library_config.media_root)
	library_config.export_url = strings.clone(export_url)
	library_config.media_root = strings.clone(media_root)
	if path, ok := storage.app_path(.Cache, "cache-v1"); ok {
		if !cache.init(&library_cache, path, library_config.export_url) {
			fmt.eprintln("library disk cache unavailable:", path)
		}
		delete(path)
	}
	library_load.active_catalog, library_load.has_catalog = library.read_snapshot(
		&library_cache,
		library_config.media_root,
	)
	if library_load.has_catalog {
		ui.replace_catalog(library_load.active_catalog)
		fmt.printf("library snapshot at_ms=%d items=%d\n", sdl.GetTicks(), len(ui.catalog.items))
		if !start_artwork() {ui.notice = "cannot start artwork readers"}
	}
	library_load.worker = thread.create(load_library)
	if library_load.worker == nil {
		ui.notice = "cannot start library reader"
		return
	}
	library_load.refresh_requested = true
	ui.catalog_loading = !library_load.has_catalog
	ui.request_episodes = request_series
	thread.start(library_load.worker)
}

@(private = "file")
apply_nfs_config :: proc(export_url, media_root: string) {
	stop_library_session()
	ui.series_index, ui.season, ui.selected = -1, -1, 0
	ui.detail, ui.episodes_loading = false, false
	ui.refresh_items()
	start_library_session(export_url, media_root)
}

start_library :: proc() {
	library_load = {}
	wake_event = sdl.RegisterEvents(1)
	ui.play_enabled, ui.async_images = true, true
	ui.nfs_test_request = start_nfs_test
	ui.nfs_apply_config = apply_nfs_config
	if !pref.has_nfs(ui.preferences) {
		ui.open_nfs_dialog(required = true)
		return
	}
	start_library_session(ui.preferences.export_url, ui.preferences.media_root)
}

@(private)
queue_refresh :: proc(now: u64) -> bool {
	if library_load.last_refresh_ms != 0 &&
	   now >= library_load.last_refresh_ms &&
	   now - library_load.last_refresh_ms < REFRESH_COOLDOWN_MS {
		return false
	}
	open_series := ""
	if ui.series_index >= 0 && ui.series_index < len(ui.catalog.items) {
		open_series = ui.catalog.items[ui.series_index].directory
	}
	sync.mutex_lock(&library_load.mutex)
	defer sync.mutex_unlock(&library_load.mutex)
	if library_load.refresh_requested || library_load.refresh_in_flight {
		return false
	}
	library_load.refresh_requested = true
	delete(library_load.refresh_series)
	library_load.refresh_series = open_series != "" ? strings.clone(open_series) : ""
	sync.cond_signal(&library_load.changed)
	return true
}

request_refresh :: proc() -> bool {
	if library_load.worker == nil {return false}
	return queue_refresh(sdl.GetTicks())
}

@(private)
index_library :: proc(directory: string, episodes: bool) -> library.Catalog {
	start := sdl.GetTicks()
	source := library.Source {
		data     = &library_load,
		list     = list_nfs,
		prefetch = prefetch_nfos,
	}
	catalog :=
		episodes ? library.scan_episodes(directory, source) : library.scan(directory, source, include_episodes = false)
	fmt.printf(
		"library index ms=%d items=%d issues=%d episodes=%v\n",
		sdl.GetTicks() - start,
		len(catalog.items),
		len(catalog.issues),
		episodes,
	)
	for issue in catalog.issues {fmt.eprintln(issue)}
	return catalog
}

@(private)
reconnect_library :: proc() -> (bool, string) {
	client, err := nfs.connect(library_config.export_url)
	old: ^nfs.NFS_Context
	if sync.guard(&library_load.mutex) {
		old = library_load.client
		library_load.client = client
	}
	if old != nil {nfs.nfs_destroy_context(old)}
	return client != nil, err
}

@(private)
run_episode_scan :: proc(directory: string) -> (episodes: library.Catalog) {
	if library_load.client == nil {
		connected, err := reconnect_library()
		delete(err)
		if !connected {
			append(&episodes.issues, strings.clone("cannot connect to NFS"))
			return
		}
	}
	episodes = index_library(directory, true)
	if len(episodes.issues) > 0 && !sync.atomic_load(&library_load.cancelled) {
		fmt.eprintln("library episode scan failed; reconnecting NFS")
		connected, err := reconnect_library()
		delete(err)
		if connected {
			library.destroy(&episodes)
			episodes = index_library(directory, true)
		}
	}
	return
}

@(private)
run_refresh :: proc(
	series_dir: string,
) -> (
	catalog: library.Catalog,
	included_series: string,
	ok: bool,
	err: string,
) {
	if library_load.client == nil {
		connected, connect_err := reconnect_library()
		if !connected {return {}, "", false, connect_err}
	}
	root := strings.trim_right(library_config.media_root, "/")
	catalog = index_library(root, false)
	if len(catalog.issues) > 0 && !sync.atomic_load(&library_load.cancelled) {
		fmt.eprintln("library scan failed; reconnecting NFS")
		connected, connect_err := reconnect_library()
		if connected {
			library.destroy(&catalog)
			catalog = index_library(root, false)
		} else {
			library.destroy(&catalog)
			return {}, "", false, connect_err
		}
	}
	if len(catalog.issues) != 0 || sync.atomic_load(&library_load.cancelled) {
		return catalog, "", false, strings.clone("library refresh failed")
	}
	_ = library.write_snapshot(&library_cache, library_config.media_root, catalog)
	if series_dir != "" {
		if !has_series(catalog, series_dir) {
			return catalog, strings.clone(series_dir), true, ""
		}
		episodes := run_episode_scan(series_dir)
		if len(episodes.issues) == 0 && !sync.atomic_load(&library_load.cancelled) {
			merge_episodes(&catalog, &episodes)
			return catalog, strings.clone(series_dir), true, ""
		}
		library.destroy(&episodes)
	}
	return catalog, "", true, ""
}

@(private)
load_library :: proc(_: ^thread.Thread) {
	defer {
		old: ^nfs.NFS_Context
		sync.mutex_lock(&library_load.mutex)
		old = library_load.client
		library_load.client = nil
		sync.mutex_unlock(&library_load.mutex)
		if old != nil {nfs.nfs_destroy_context(old)}
	}
	sync.mutex_lock(&library_load.mutex)
	for !sync.atomic_load(&library_load.cancelled) {
		for !sync.atomic_load(&library_load.cancelled) &&
		    !library_load.refresh_requested &&
		    (library_load.episodes_ready || library_load.wanted_series == "") {
			sync.cond_wait(&library_load.changed, &library_load.mutex)
		}
		if sync.atomic_load(&library_load.cancelled) {break}

		if library_load.refresh_requested {
			library_load.refresh_requested = false
			library_load.refresh_in_flight = true
			series_dir := library_load.refresh_series
			library_load.refresh_series = ""
			if library_load.ready {
				library.destroy(&library_load.pending_catalog)
				delete(library_load.pending_series_dir)
				library_load.pending_series_dir = ""
				delete(library_load.pending_error)
				library_load.pending_error = ""
				library_load.ready = false
			}
			sync.mutex_unlock(&library_load.mutex)

			catalog, included_series, ok, err := run_refresh(series_dir)
			delete(series_dir)

			sync.mutex_lock(&library_load.mutex)
			library_load.refresh_in_flight = false
			if sync.atomic_load(&library_load.cancelled) {
				library.destroy(&catalog)
				delete(included_series)
				delete(err)
				break
			}
			library_load.pending_catalog = catalog
			library_load.pending_series_dir = included_series
			library_load.pending_error = err
			library_load.refresh_ok = ok
			library_load.ready = true
			sync.mutex_unlock(&library_load.mutex)
			wake_ui()
			sync.mutex_lock(&library_load.mutex)
			continue
		}

		directory := library_load.wanted_series
		gen := library_load.wanted_gen
		library_load.wanted_series = ""
		delete(library_load.episode_directory)
		library_load.episode_directory = strings.clone(directory)
		library_load.episodes_gen = gen
		sync.mutex_unlock(&library_load.mutex)

		episodes := run_episode_scan(directory)
		delete(directory)

		sync.mutex_lock(&library_load.mutex)
		if sync.atomic_load(&library_load.cancelled) {
			library.destroy(&episodes)
			break
		}
		library_load.episodes = episodes
		library_load.episodes_ready = true
		sync.mutex_unlock(&library_load.mutex)
		wake_ui()
		sync.mutex_lock(&library_load.mutex)
	}
	sync.mutex_unlock(&library_load.mutex)
}

@(private)
list_nfs_entries :: proc(
	client: ^nfs.NFS_Context,
	path: string,
	cancelled: ^bool = nil,
) -> (
	entries: [dynamic]library.Entry,
	ok: bool,
) {
	if client == nil || (cancelled != nil && sync.atomic_load(cancelled)) {return}
	name := strings.clone_to_cstring(path == "" ? "/" : path)
	defer delete(name)
	directory: ^nfs.NFS_Dir
	if nfs.nfs_opendir(client, name, &directory) < 0 {return}
	defer nfs.nfs_closedir(client, directory)
	for {
		entry := nfs.nfs_readdir(client, directory)
		if entry == nil {break}
		entry_name := string(entry.name)
		if entry_name == "." || entry_name == ".." || (entry.type != 1 && entry.type != 2) {
			continue
		}
		append(
			&entries,
			library.Entry {
				strings.clone(entry_name),
				entry.type == 2,
				entry.size,
				i64(entry.mtime.sec) * 1_000_000_000 + i64(entry.mtime.usec) * 1000,
			},
		)
	}
	return entries, true
}

@(private)
list_nfs :: proc(data: rawptr, path: string) -> ([dynamic]library.Entry, bool) {
	load := cast(^Library_Load)data
	return list_nfs_entries(load.client, path, &load.cancelled)
}

@(private)
prefetch_nfos :: proc(data: rawptr, files: []library.NFO_File) {
	load := cast(^Library_Load)data
	requests := make([]nfs.Read_Request, len(files))
	defer delete(requests)
	hits := 0
	for &file, i in files {
		requests[i] = {
			path = file.path,
			size = file.size,
		}
		bytes, found := cache.get(&library_cache, file.path, {file.size, file.modified_ns})
		if found {requests[i].data = bytes; file.read_ok = true; hits += 1}
	}
	fmt.printf("metadata cache hits=%d files=%d\n", hits, len(files))
	if hits != len(files) {nfs.read_many(load.client, requests, &load.cancelled)}
	cancelled := sync.atomic_load(&load.cancelled)
	for &file, i in files {
		request := requests[i]
		was_cached := file.read_ok
		file.data, file.read_ok = request.data, request.error == 0 && !cancelled
		if !was_cached && file.read_ok && file.data != nil {
			_ = cache.put(&library_cache, file.path, {file.size, file.modified_ns}, file.data)
		}
	}
}

request_series :: proc(directory: string) -> bool {
	for loaded in loaded_series {if loaded == directory {return false}}
	sync.mutex_lock(&library_load.mutex)
	defer sync.mutex_unlock(&library_load.mutex)
	if library_load.worker == nil {return false}
	gen := library_load.active_generation
	already_wanted := library_load.wanted_series == directory && library_load.wanted_gen == gen
	already_active :=
		library_load.episode_directory == directory && library_load.episodes_gen == gen
	if !already_wanted && !already_active {
		delete(library_load.wanted_series)
		library_load.wanted_series = strings.clone(directory)
		library_load.wanted_gen = gen
		sync.cond_signal(&library_load.changed)
	}
	return true
}

poll_library :: proc(renderer: ^sdl.Renderer, playing: bool = false) -> bool {
	dirty := false
	if sync.atomic_load(&nfs_test.done) {
		ok := nfs_test.ok
		msg := strings.clone(nfs_test.message, context.temp_allocator)
		close_nfs_test()
		ui.nfs_dialog_test_done(ok, msg)
		dirty = true
	}
	if library_load.worker == nil &&
	   !library_load.ready &&
	   !library_load.episodes_ready &&
	   !artwork.started {return dirty}
	sync.mutex_lock(&library_load.mutex)
	attach :=
		library_load.ready &&
		(!library_load.refresh_ok ||
				(!playing &&
						ui.play_request == "" &&
						(ui.series_index < 0 ||
								(library_load.pending_series_dir != "" &&
										ui.series_index < len(ui.catalog.items) &&
										ui.catalog.items[ui.series_index].directory ==
											library_load.pending_series_dir))))
	refresh_ok: bool
	pending_catalog: library.Catalog
	pending_series_dir: string
	pending_error: string
	if attach {
		library_load.ready = false
		refresh_ok = library_load.refresh_ok
		pending_catalog = library_load.pending_catalog
		library_load.pending_catalog = {}
		pending_series_dir = library_load.pending_series_dir
		library_load.pending_series_dir = ""
		pending_error = library_load.pending_error
		library_load.pending_error = ""
	}
	episodes_ready := library_load.episodes_ready
	directory: string
	episodes: library.Catalog
	episodes_gen: u64
	if episodes_ready {
		library_load.episodes_ready = false
		directory = library_load.episode_directory
		library_load.episode_directory = ""
		episodes = library_load.episodes
		library_load.episodes = {}
		episodes_gen = library_load.episodes_gen
		sync.cond_signal(&library_load.changed)
	}
	sync.mutex_unlock(&library_load.mutex)
	if attach {
		defer delete(pending_series_dir)
		library_load.last_refresh_ms = sdl.GetTicks()
		if refresh_ok || !library_load.has_catalog {
			old := library_load.active_catalog
			library_load.active_catalog = pending_catalog
			library_load.has_catalog = refresh_ok || len(pending_catalog.items) > 0
			library_load.active_generation += 1
			ui.replace_catalog(library_load.active_catalog)
			library.destroy(&old)
			clear_loaded_series()
			if refresh_ok &&
			   pending_series_dir != "" &&
			   has_series(library_load.active_catalog, pending_series_dir) {
				append_loaded_series(pending_series_dir)
			}
			if refresh_ok && ui.series_index >= 0 && pending_series_dir != "" {
				ui.episodes_loading = false
				if len(ui.visible) == 0 {
					ui.notice = "no episodes could be loaded"
				} else if ui.notice == "no episodes could be loaded" {
					ui.notice = ""
				}
			}
			if refresh_ok {reset_artwork_connection()}
		} else {
			library.destroy(&pending_catalog)
		}
		ui.catalog_loading = false
		old_error := library_load.shown_error
		library_load.shown_error = pending_error
		if pending_error != "" {
			ui.notice = library_load.shown_error
		} else if ui.notice == old_error {
			ui.notice = ""
		}
		delete(old_error)
		if !artwork.started &&
		   library_config.export_url != "" &&
		   len(ui.catalog.items) > 0 &&
		   !start_artwork() {
			ui.notice = "cannot start artwork readers"
		}
		fmt.printf(
			"library refresh at_ms=%d ok=%v err=%q\n",
			sdl.GetTicks(),
			refresh_ok,
			library_load.shown_error,
		)
		dirty = true
	}
	if episodes_ready {
		defer delete(directory)
		if episodes_gen == library_load.active_generation {
			episodes_ok := len(episodes.issues) == 0
			merge_episodes(&library_load.active_catalog, &episodes)
			if episodes_ok {append_loaded_series(directory)}
			ui.catalog = library_load.active_catalog
			if ui.series_index >= 0 &&
			   ui.series_index < len(ui.catalog.items) &&
			   ui.catalog.items[ui.series_index].directory == directory {
				ui.episodes_loading = false
				ui.refresh_items()
				if len(ui.visible) == 0 {
					ui.notice = "no episodes could be loaded"
				} else if ui.notice == "no episodes could be loaded" {
					ui.notice = ""
				}
			}
			dirty = true
		} else {
			library.destroy(&episodes)
		}
	}
	if poll_artwork(renderer, playing) {dirty = true}
	return dirty
}

@(private = "file")
stop_library_session :: proc() {
	sync.atomic_store(&library_load.cancelled, true)
	sync.mutex_lock(&library_load.mutex)
	sync.cond_signal(&library_load.changed)
	sync.mutex_unlock(&library_load.mutex)
	close_artwork()
	close_subtitles()
	if library_load.worker != nil {thread.destroy(library_load.worker); library_load.worker = nil}
	cache.destroy(&library_cache)
	library.destroy(&library_load.episodes)
	library.destroy(&library_load.pending_catalog)
	library.destroy(&library_load.active_catalog)
	ui.catalog = {}
	ui.request_episodes = nil
	clear_loaded_series()
	delete(loaded_series); loaded_series = nil
	delete(library_load.refresh_series)
	delete(library_load.pending_series_dir)
	delete(library_load.pending_error)
	delete(library_load.wanted_series)
	delete(library_load.episode_directory)
	if ui.notice == library_load.shown_error {ui.notice = ""}
	delete(library_load.shown_error)
	library_load = {}
	delete(library_config.export_url); library_config.export_url = ""
	delete(library_config.media_root); library_config.media_root = ""
}

close_library :: proc() {
	close_nfs_test()
	ui.nfs_test_request = nil
	ui.nfs_apply_config = nil
	stop_library_session()
}
