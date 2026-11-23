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
	nfos:                              []nfs.Read_Request,
	pending_series, episode_directory: string,
	episodes:                          library.Catalog,
	episodes_ready:                    bool,
}

library_config: Library_Config
library_load: Library_Load
library_cache: cache.Store
loaded_series: [dynamic]string
wake_event: u32

init_wake :: proc() {
	if wake_event == 0 {
		wake_event = sdl.RegisterEvents(1)
	}
}

wake_ui :: proc() {
	if wake_event == 0 {return}
	event: sdl.Event
	event.type = sdl.EventType(wake_event)
	_ = sdl.PushEvent(&event)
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
	for candidate in ([]string{"library.json", "app/tv/library.json"}) {
		if data, err := os.read_entire_file(candidate, context.allocator); err == nil {
			return data, true
		}
	}
	return nil, false
}

start_library :: proc(config_path: string = "") {
	init_wake()
	ui.play_enabled, ui.async_images, ui.loading = true, true, true
	ui.request_episodes = request_series
	data, ok := read_library_config_bytes(config_path)
	if !ok {
		ui.loading = false
		ui.notice = "cannot read library.json"
		return
	}
	defer delete(data)
	if json.unmarshal(data, &library_config) != nil ||
	   !strings.has_prefix(library_config.export_url, "nfs://") ||
	   !strings.has_prefix(library_config.media_root, "/") {
		ui.loading = false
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
		ui.loading = false
		fmt.printf("library snapshot at_ms=%d items=%d\n", sdl.GetTicks(), len(ui.catalog.items))
		if !start_artwork() {ui.notice = "cannot start artwork readers"}
	}
	library_load.worker = thread.create(load_library)
	if library_load.worker == nil {
		ui.loading = false
		ui.notice = "cannot start library reader"
		return
	}
	thread.start(library_load.worker)
}

@(private)
index_library :: proc(directory: string, episodes: bool) -> library.Catalog {
	start := sdl.GetTicks()
	source := library.Source {
		data     = &library_load,
		list     = list_nfs,
		read     = read_nfo,
		prefetch = prefetch_nfos,
	}
	catalog :=
		episodes ? library.scan_episodes(directory, source) : library.scan(directory, source, include_episodes = false)
	fmt.printf(
		"library index ms=%d nfos=%d items=%d issues=%d episodes=%v\n",
		sdl.GetTicks() - start,
		len(library_load.nfos),
		len(catalog.items),
		len(catalog.issues),
		episodes,
	)
	for issue in catalog.issues {fmt.eprintln(issue)}
	for request in library_load.nfos {delete(request.data)}
	delete(library_load.nfos); library_load.nfos = nil
	return catalog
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
		episodes := index_library(directory, true)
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
	load.nfos = make([]nfs.Read_Request, len(files))
	hits := 0
	for file, i in files {
		load.nfos[i] = {
			path = file.path,
			size = file.size,
		}
		bytes, found := cache.get(&library_cache, file.path, {file.size, file.modified_ns})
		if found {load.nfos[i].data = bytes; hits += 1}
	}
	fmt.printf("metadata cache hits=%d files=%d\n", hits, len(files))
	if hits == len(files) {return}
	nfs.read_many(load.client, load.nfos, &load.cancelled)
	if !sync.atomic_load(&load.cancelled) {
		for file, i in files {
			request := load.nfos[i]
			if request.error == 0 && request.data != nil {
				_ = cache.put(
					&library_cache,
					file.path,
					{file.size, file.modified_ns},
					request.data,
				)
			}
		}
	}
}

@(private)
read_nfo :: proc(data: rawptr, path: string, _: u64) -> ([]u8, bool) {
	load := cast(^Library_Load)data
	for &request in load.nfos {
		if request.path != path {continue}
		if request.error != 0 || sync.atomic_load(&load.cancelled) {return nil, false}
		bytes := request.data; request.data = nil
		return bytes, true
	}
	return nil, false
}

request_series :: proc(directory: string) -> bool {
	for loaded in loaded_series {if loaded == directory {return true}}
	sync.mutex_lock(&library_load.mutex)
	if library_load.client == nil && library_load.error != "" {
		sync.mutex_unlock(&library_load.mutex)
		return true
	}
	if library_load.pending_series == directory || library_load.episode_directory == directory {
		sync.mutex_unlock(&library_load.mutex)
		return false
	}
	library_load.pending_series = directory
	sync.cond_signal(&library_load.changed)
	sync.mutex_unlock(&library_load.mutex)
	return false
}

poll_library :: proc(renderer: ^sdl.Renderer, playing: bool = false) -> bool {
	dirty := false
	if library_load.worker == nil {return false}
	sync.mutex_lock(&library_load.mutex)
	attach :=
		library_load.ready &&
		(!library_load.refresh_ok ||
				(ui.series_index < 0 && !playing && ui.resume.path == "" && ui.play_request == ""))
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
		ui.loading = false
		ui.notice = library_load.error
		if !artwork.started && len(ui.catalog.items) > 0 && !start_artwork() {
			ui.notice = "cannot start artwork readers"
		}
		fmt.printf("library refresh at_ms=%d ok=%v\n", sdl.GetTicks(), library_load.refresh_ok)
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
			ui.loading = false
			ui.refresh_items()
			if len(ui.visible) == 0 {ui.notice = "no episodes could be loaded"}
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
	library.destroy(&library_load.warm)
	ui.catalog = {}
	delete(loaded_series); loaded_series = nil
	delete(library_load.error); library_load.error = ""
	delete(library_config.export_url); library_config.export_url = ""
	delete(library_config.media_root); library_config.media_root = ""
}
