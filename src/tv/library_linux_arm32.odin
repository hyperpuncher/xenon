package main

import ui "../browser"
import "../library"
import "../nfs"
import "core:encoding/json"
import "core:fmt"
import "core:os"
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
	catalog:                           library.Catalog,
	error:                             string,
	nfos:                              []nfs.Read_Request,
	pending_series, episode_directory: string,
	episodes:                          library.Catalog,
	episodes_ready:                    bool,
}
library_config: Library_Config
library_load: Library_Load
library_mode, library_dirty: bool
loaded_series: [dynamic]string // Borrowed catalog directory names, not a second catalog.

start_library :: proc() {
	ui.play_enabled, ui.async_images, ui.loading = true, true, true
	ui.request_episodes = request_series
	data, err := os.read_entire_file("library.json", context.allocator)
	if err != nil {ui.loading = false; ui.notice = "cannot read library.json"; return}
	defer delete(data)
	if json.unmarshal(data, &library_config) != nil ||
	   !strings.has_prefix(library_config.export_url, "nfs://") ||
	   !strings.has_prefix(library_config.media_root, "/") {
		ui.loading = false; ui.notice = "invalid library settings"; return
	}
	library_load.worker = thread.create(load_library)
	if library_load.worker ==
	   nil {ui.loading = false; ui.notice = "cannot start library reader"; return}
	thread.start(library_load.worker)
}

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
	for request in library_load.nfos {delete(request.data)}
	delete(library_load.nfos); library_load.nfos = nil
	return catalog
}

load_library :: proc(_: ^thread.Thread) {
	library_load.client, library_load.error = nfs.connect(library_config.export_url)
	defer if library_load.client != nil {nfs.nfs_destroy_context(library_load.client)}
	if library_load.client !=
	   nil {library_load.catalog = index_library(strings.trim_right(library_config.media_root, "/"), false)}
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

list_nfs :: proc(data: rawptr, path: string) -> (entries: [dynamic]library.Entry, ok: bool) {
	load := cast(^Library_Load)data
	if sync.atomic_load(&load.cancelled) {return}
	name := strings.clone_to_cstring(path)
	defer delete(name)
	directory: ^nfs.NFS_Dir
	if nfs.nfs_opendir(load.client, name, &directory) < 0 {return}
	defer nfs.nfs_closedir(load.client, directory)
	for {
		entry := nfs.nfs_readdir(load.client, directory)
		if entry == nil {break}
		name := string(entry.name)
		if name == "." || name == ".." || (entry.type != 1 && entry.type != 2) {continue}
		append(&entries, library.Entry{strings.clone(name), entry.type == 2, entry.size})
	}
	return entries, true
}

prefetch_nfos :: proc(data: rawptr, files: []library.NFO_File) {
	load := cast(^Library_Load)data
	load.nfos = make([]nfs.Read_Request, len(files))
	for file, i in files {load.nfos[i] = {
			path = file.path,
			size = file.size,
		}}
	nfs.read_many(load.client, load.nfos, &load.cancelled)
}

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
	if library_load.pending_series == directory ||
	   library_load.episode_directory ==
		   directory {sync.mutex_unlock(&library_load.mutex); return false}
	library_load.pending_series = directory
	sync.cond_signal(&library_load.changed)
	sync.mutex_unlock(&library_load.mutex)
	return false
}

poll_library :: proc(renderer: ^sdl.Renderer) {
	if library_load.worker == nil {return}
	sync.mutex_lock(&library_load.mutex)
	attach := library_load.ready
	library_load.ready = false
	episodes_ready, directory, episodes :=
		library_load.episodes_ready, library_load.episode_directory, library_load.episodes
	library_load.episodes_ready, library_load.episodes = false, {}
	if episodes_ready {
		library_load.episode_directory = ""
		sync.cond_signal(&library_load.changed)
	}
	sync.mutex_unlock(&library_load.mutex)
	if attach {
		ui.catalog = library_load.catalog
		ui.refresh_items()
		ui.loading = false
		ui.notice = library_load.error
		if library_load.error == "" &&
		   !start_artwork() {ui.notice = "cannot start artwork readers"}
		for issue in ui.catalog.issues {fmt.eprintln(issue)}
		library_dirty = true
	}
	if episodes_ready {
		append(&library_load.catalog.items, ..episodes.items[:])
		append(&library_load.catalog.issues, ..episodes.issues[:])
		if len(episodes.issues) == 0 {append(&loaded_series, directory)}
		ui.catalog = library_load.catalog
		delete(episodes.items); delete(episodes.issues)
		if ui.series_index >= 0 && ui.catalog.items[ui.series_index].directory == directory {
			ui.loading = false
			ui.refresh_items()
			if len(ui.visible) == 0 {ui.notice = "no episodes could be loaded"}
		}
		library_dirty = true
	}
	poll_artwork(renderer)
}

close_library :: proc() {
	sync.atomic_store(&library_load.cancelled, true)
	sync.mutex_lock(&library_load.mutex)
	sync.cond_signal(&library_load.changed)
	sync.mutex_unlock(&library_load.mutex)
	close_artwork()
	if library_load.worker != nil {thread.destroy(library_load.worker)}
	library.destroy(&library_load.episodes)
	library.destroy(&library_load.catalog)
	ui.catalog = {}
	delete(loaded_series)
	delete(library_load.error)
	delete(library_config.export_url); delete(library_config.media_root)
}
