package remote

import ui "../browser"
import "../cache"
import "../library"
import "../nfs"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:thread"
import sdl "vendor:sdl3"

Library_Config :: struct {
	export_url, media_root: string,
}

Library_Load :: struct {
	worker:                            ^thread.Thread,
	mutex:                             sync.Mutex,
	changed:                           sync.Cond,
	ready, cancelled:                  bool,
	client:                            ^nfs.NFS_Context,
	catalog, warm:                     library.Catalog,
	using_snapshot, refresh_ok:        bool,
	error:                             string,
	pending_series, episode_directory: string,
	episodes:                          library.Catalog,
	episodes_ready:                    bool,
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

export_url :: proc() -> string {
	return library_config.export_url
}

media_url :: proc(path: string) -> string {
	return nfs.file_url(library_config.export_url, path)
}

read_library_config_bytes :: proc(explicit_path: string) -> ([]u8, bool) {
	if explicit_path != "" {
		data, err := os.read_entire_file(explicit_path, context.allocator)
		return data, err == nil
	}
	if pref := sdl.GetPrefPath("hyperpuncher", "xenon"); pref != nil {
		defer sdl.free(rawptr(pref))
		p, jerr := filepath.join({string(cstring(pref)), "library.json"}, context.allocator)
		if jerr == nil {
			defer delete(p)
			if data, err := os.read_entire_file(p, context.allocator); err == nil {
				return data, true
			}
		}
	}
	when ODIN_PLATFORM_SUBTARGET == .Android {
		if ext := sdl.GetAndroidExternalStoragePath(); ext != nil {
			p, jerr := filepath.join({string(ext), "library.json"}, context.allocator)
			if jerr == nil {
				defer delete(p)
				if data, err := os.read_entire_file(p, context.allocator); err == nil {
					return data, true
				}
			}
		}
	}
	if home := os.get_env("HOME", context.allocator); home != "" {
		defer delete(home)
		p, jerr := filepath.join({home, ".config", "xenon", "library.json"}, context.allocator)
		if jerr == nil {
			defer delete(p)
			if data, err := os.read_entire_file(p, context.allocator); err == nil {
				return data, true
			}
		}
	}
	data, err := os.read_entire_file("library.json", context.allocator)
	return data, err == nil
}

start_library :: proc(config_path: string = "") {
	sync.atomic_store(&library_load.cancelled, false)
	library_load.ready = false
	library_load.episodes_ready = false
	library_load.refresh_ok = false
	library_load.using_snapshot = false
	wake_event = sdl.RegisterEvents(1)
	ui.play_enabled, ui.async_images = true, true
	data, ok := read_library_config_bytes(config_path)
	if !ok {
		ui.notice = "cannot read library.json"
		return
	}
	defer delete(data)
	if json.unmarshal(data, &library_config) != nil ||
	   !strings.has_prefix(library_config.export_url, "nfs://") ||
	   !strings.has_prefix(library_config.media_root, "/") {
		ui.notice = "invalid library settings"
		return
	}
	if directory := sdl.GetPrefPath("hyperpuncher", "xenon"); directory != nil {
		path := strings.concatenate({string(cstring(directory)), "cache-v1"})
		if !cache.init(&library_cache, path, library_config.export_url) {
			fmt.eprintln("library disk cache unavailable:", path)
		}
		delete(path)
		sdl.free(rawptr(directory))
	}
	library_load.warm, library_load.using_snapshot = library.read_snapshot(
		&library_cache,
		library_config.media_root,
	)
	if library_load.using_snapshot {
		ui.replace_catalog(library_load.warm)
		fmt.printf("library snapshot at_ms=%d items=%d\n", sdl.GetTicks(), len(ui.catalog.items))
		if !start_artwork() {ui.notice = "cannot start artwork readers"}
	}
	library_load.worker = thread.create(load_library)
	if library_load.worker == nil {
		ui.notice = "cannot start library reader"
		return
	}
	ui.catalog_loading = !library_load.using_snapshot
	ui.request_episodes = request_series
	thread.start(library_load.worker)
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
reconnect_library :: proc() -> bool {
	client, err := nfs.connect(library_config.export_url)
	delete(err)
	old: ^nfs.NFS_Context
	if sync.guard(&library_load.mutex) {
		old = library_load.client
		library_load.client = client
	}
	if old != nil {nfs.nfs_destroy_context(old)}
	return client != nil
}

@(private)
load_library :: proc(_: ^thread.Thread) {
	client, err := nfs.connect(library_config.export_url)
	sync.mutex_lock(&library_load.mutex)
	library_load.client, library_load.error = client, err
	sync.mutex_unlock(&library_load.mutex)
	defer if library_load.client != nil {nfs.nfs_destroy_context(library_load.client)}
	if library_load.client != nil {
		library_load.catalog = index_library(
			strings.trim_right(library_config.media_root, "/"),
			false,
		)
		library_load.refresh_ok = len(library_load.catalog.issues) == 0
		if library_load.refresh_ok {
			_ = library.write_snapshot(
				&library_cache,
				library_config.media_root,
				library_load.catalog,
			)
		} else {
			library_load.error = strings.clone("library refresh failed")
		}
	}
	sync.mutex_lock(&library_load.mutex)
	library_load.ready = true
	sync.mutex_unlock(&library_load.mutex)
	wake_ui()
	sync.mutex_lock(&library_load.mutex)
	if library_load.client == nil {sync.mutex_unlock(&library_load.mutex); return}
	for !sync.atomic_load(&library_load.cancelled) {
		for !sync.atomic_load(&library_load.cancelled) &&
		    (library_load.episodes_ready || library_load.pending_series == "") {
			sync.cond_wait(&library_load.changed, &library_load.mutex)
		}
		if sync.atomic_load(&library_load.cancelled) {break}
		directory := library_load.pending_series
		library_load.pending_series = ""
		library_load.episode_directory = directory
		sync.mutex_unlock(&library_load.mutex)
		episodes: library.Catalog
		if library_load.client != nil || reconnect_library() {
			episodes = index_library(directory, true)
			if len(episodes.issues) > 0 && !sync.atomic_load(&library_load.cancelled) {
				fmt.eprintln("library episode scan failed; reconnecting NFS")
				if reconnect_library() {
					library.destroy(&episodes)
					episodes = index_library(directory, true)
				}
			}
		} else {
			append(&episodes.issues, strings.clone("cannot connect to NFS"))
		}
		sync.mutex_lock(&library_load.mutex)
		library_load.episodes = episodes
		library_load.episodes_ready = true
		sync.mutex_unlock(&library_load.mutex)
		wake_ui()
		sync.mutex_lock(&library_load.mutex)
	}
	sync.mutex_unlock(&library_load.mutex)
}

@(private)
list_nfs :: proc(data: rawptr, path: string) -> (entries: [dynamic]library.Entry, ok: bool) {
	load := cast(^Library_Load)data
	if sync.atomic_load(&load.cancelled) {return}
	name := strings.clone_to_cstring(path == "" ? "/" : path)
	defer delete(name)
	directory: ^nfs.NFS_Dir
	if nfs.nfs_opendir(load.client, name, &directory) < 0 {return}
	defer nfs.nfs_closedir(load.client, directory)
	for {
		entry := nfs.nfs_readdir(load.client, directory)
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
prefetch_nfos :: proc(data: rawptr, files: []library.NFO_File) {
	load := cast(^Library_Load)data
	requests := make([]nfs.Read_Request, len(files))
	defer delete(requests)
	hits := 0
	for file, i in files {
		requests[i] = {
			path = file.path,
			size = file.size,
		}
		bytes, found := cache.get(&library_cache, file.path, {file.size, file.modified_ns})
		if found {requests[i].data = bytes; hits += 1}
	}
	fmt.printf("metadata cache hits=%d files=%d\n", hits, len(files))
	if hits != len(files) {nfs.read_many(load.client, requests, &load.cancelled)}
	cancelled := sync.atomic_load(&load.cancelled)
	for &file, i in files {
		request := requests[i]
		file.data, file.read_ok = request.data, request.error == 0 && !cancelled
		if hits != len(files) && file.read_ok && file.data != nil {
			_ = cache.put(&library_cache, file.path, {file.size, file.modified_ns}, file.data)
		}
	}
}

request_series :: proc(directory: string) -> bool {
	for loaded in loaded_series {if loaded == directory {return false}}
	sync.mutex_lock(&library_load.mutex)
	defer sync.mutex_unlock(&library_load.mutex)
	if library_load.client == nil && library_load.error != "" {return false}
	if library_load.pending_series != directory && library_load.episode_directory != directory {
		library_load.pending_series = directory
		sync.cond_signal(&library_load.changed)
	}
	return true
}

poll_library :: proc(renderer: ^sdl.Renderer, playing: bool = false) -> bool {
	dirty := false
	if library_load.worker == nil {return false}
	sync.mutex_lock(&library_load.mutex)
	attach :=
		library_load.ready &&
		(!library_load.refresh_ok || (ui.series_index < 0 && !playing && ui.play_request == ""))
	if attach {library_load.ready = false}
	episodes_ready, directory, episodes :=
		library_load.episodes_ready, library_load.episode_directory, library_load.episodes
	library_load.episodes_ready, library_load.episodes = false, {}
	if episodes_ready {
		library_load.episode_directory = ""
		sync.cond_signal(&library_load.changed)
	}
	sync.mutex_unlock(&library_load.mutex)
	if attach {
		if library_load.refresh_ok || !library_load.using_snapshot {
			ui.replace_catalog(library_load.catalog)
			library_load.using_snapshot = false
			clear(&loaded_series)
		} else {library.destroy(&library_load.catalog)}
		ui.catalog_loading = false
		ui.notice = library_load.error
		if !artwork.started && len(ui.catalog.items) > 0 && !start_artwork() {
			ui.notice = "cannot start artwork readers"
		}
		fmt.printf(
			"library refresh at_ms=%d ok=%v err=%q\n",
			sdl.GetTicks(),
			library_load.refresh_ok,
			library_load.error,
		)
		dirty = true
	}
	if episodes_ready {
		target := library_load.using_snapshot ? &library_load.warm : &library_load.catalog
		append(&target.items, ..episodes.items[:])
		append(&target.issues, ..episodes.issues[:])
		if target.artwork == nil {target.artwork = make(map[string]library.File_Version)}
		for path, version in episodes.artwork {
			if current, found := &target.artwork[path]; found {
				current^ = version
				delete(path)
			} else {
				target.artwork[path] = version
			}
		}
		delete(episodes.artwork)
		if len(episodes.issues) == 0 {append(&loaded_series, directory)}
		ui.catalog = target^
		delete(episodes.items); delete(episodes.issues)
		if ui.series_index >= 0 && ui.catalog.items[ui.series_index].directory == directory {
			ui.episodes_loading = false
			ui.refresh_items()
			if len(ui.visible) == 0 {
				ui.notice = "no episodes could be loaded"
			} else if ui.notice == "no episodes could be loaded" {
				ui.notice = ""
			}
		}
		dirty = true
	}
	if poll_artwork(renderer, playing) {dirty = true}
	return dirty
}

close_library :: proc() {
	sync.atomic_store(&library_load.cancelled, true)
	sync.mutex_lock(&library_load.mutex)
	sync.cond_signal(&library_load.changed)
	sync.mutex_unlock(&library_load.mutex)
	close_artwork()
	if library_load.worker != nil {thread.destroy(library_load.worker); library_load.worker = nil}
	cache.destroy(&library_cache)
	library.destroy(&library_load.episodes)
	library.destroy(&library_load.catalog)
	// Keep warm catalog paths valid until the artwork workers have stopped.
	library.destroy(&library_load.warm)
	ui.catalog = {}
	delete(loaded_series); loaded_series = nil
	delete(library_load.error); library_load.error = ""
	delete(library_config.export_url); library_config.export_url = ""
	delete(library_config.media_root); library_config.media_root = ""
}
