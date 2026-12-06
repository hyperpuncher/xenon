package library

import "core:fmt"
import "core:path/filepath"
import "core:slice"
import "core:strings"

NFO_File :: struct {
	path:        string,
	size:        u64,
	directory:   int,
	modified_ns: i64,
	data:        []u8,
	read_ok:     bool,
}
Scan_Directory :: struct {
	path:         string,
	entries:      [dynamic]Entry,
	movies:       bool,
	has_episodes: bool,
	// Parent directory entry time: the last time anything was added to, or
	// replaced inside, this show or film folder.
	modified_ns:  i64,
}

// Discover once, batch reads if the source supports it, then parse local bytes.
scan :: proc(
	root: string,
	source: Source = {},
	include_episodes: bool = true,
) -> (
	result: Catalog,
) {
	return scan_paths(root, source, include_episodes, false)
}

scan_episodes :: proc(directory: string, source: Source) -> Catalog {return scan_paths(
		directory,
		source,
		true,
		true,
	)}

scan_paths :: proc(
	root: string,
	source: Source,
	include_episodes, episodes_only: bool,
) -> (
	result: Catalog,
) {
	source := source
	if source.list == nil {source.list = list_local}
	directories: [dynamic]Scan_Directory
	files: [dynamic]NFO_File
	defer {
		for file in files {delete(file.path)}
		delete(files)
		for directory in directories {for entry in directory.entries {delete(entry.name)}; delete(directory.entries); delete(directory.path)}
		delete(directories)
	}
	if episodes_only {discover(&result, &directories, source, root, false, true, 0, 0)} else {
		for group in ([]string{"movies", "tv"}) {
			path := fmt.aprintf("%s/%s", root, group)
			discover(
				&result,
				&directories,
				source,
				path,
				group == "movies",
				include_episodes,
				0,
				0,
			)
			delete(path)
		}
	}
	for directory, index in directories {
		for entry in directory.entries {
			if entry.directory ||
			   filepath.ext(entry.name) != ".nfo" ||
			   (episodes_only && entry.name == "tvshow.nfo") ||
			   (!include_episodes && !directory.movies && entry.name != "tvshow.nfo") ||
			   (entry.name == "tvshow.nfo" && !directory.has_episodes) {continue}
			append(
				&files,
				NFO_File {
					path = fmt.aprintf("%s/%s", directory.path, entry.name),
					size = entry.size,
					directory = index,
					modified_ns = entry.modified_ns,
				},
			)
		}
	}
	if source.prefetch != nil {source.prefetch(source.data, files[:])}
	for file in files {
		directory := directories[file.directory]
		data, ok := file.data, file.read_ok
		if source.prefetch == nil {data, ok = read_local(file.path)}
		defer delete(data)
		if !ok {append(&result.issues, fmt.aprintf("cannot read %s", file.path)); continue}
		item, valid := parse_nfo(string(data))
		if !valid {append(&result.issues, fmt.aprintf("invalid NFO: %s", file.path)); continue}
		if directory.movies != (item.kind == .Movie) ||
		   (!include_episodes && item.kind == .Episode) ||
		   (episodes_only && item.kind != .Episode) {destroy_item(item); continue}
		item.nfo_path, item.directory = strings.clone(file.path), strings.clone(directory.path)
		stem := strings.trim_suffix(filepath.base(file.path), ".nfo")
		// Prefer the NFO added date, then the media file time for a film and the
		// folder time for a show. Never the NFO time: a metadata refresh rewrites
		// it without adding anything.
		if item.kind == .Series {
			if item.added_at == 0 {item.added_at = max(0, directory.modified_ns)}
		} else {
			name := media_file(directory.entries[:], stem)
			if name ==
			   "" {append(&result.issues, fmt.aprintf("no matching media: %s", file.path)); destroy_item(item); continue}
			item.media_path = fmt.aprintf("%s/%s", directory.path, name)
			if item.added_at == 0 {
				for entry in directory.entries {
					if entry.name == name {item.added_at = max(0, entry.modified_ns); break}
				}
			}
		}
		poster :=
			item.kind == .Episode ? strings.concatenate({stem, "-thumb.jpg"}) : strings.clone("poster.jpg")
		if contains(
			directory.entries[:],
			poster,
		) {item.poster_path = fmt.aprintf("%s/%s", directory.path, poster)}
		delete(poster)
		if contains(
			directory.entries[:],
			"fanart.jpg",
		) {item.fanart_path = fmt.aprintf("%s/fanart.jpg", directory.path)}
		if contains(
			directory.entries[:],
			"clearlogo.png",
		) {item.logo_path = fmt.aprintf("%s/clearlogo.png", directory.path)}
		append(&result.items, item)
	}
	slice.sort_by(result.items[:], less)
	return
}

discover :: proc(
	result: ^Catalog,
	directories: ^[dynamic]Scan_Directory,
	source: Source,
	path: string,
	movies, episodes: bool,
	depth: int,
	modified_ns: i64,
) -> (
	has_episodes: bool,
) {
	entries, ok := source.list(source.data, path)
	if !ok {append(&result.issues, fmt.aprintf("cannot read %s", path)); return}
	// Directory attributes also version the artwork, without extra network stats.
	for entry in entries {
		if entry.directory {continue}
		ext := strings.to_lower(filepath.ext(entry.name))
		image := ext == ".jpg" || ext == ".jpeg" || ext == ".png" || ext == ".webp"
		delete(ext)
		if !image {continue}
		if result.artwork == nil {result.artwork = make(map[string]File_Version)}
		result.artwork[fmt.aprintf("%s/%s", path, entry.name)] = {entry.size, entry.modified_ns}
	}
	index := len(directories^)
	append(
		directories,
		Scan_Directory {
			path = strings.clone(path),
			entries = entries,
			movies = movies,
			modified_ns = modified_ns,
		},
	)
	if !movies {
		for entry in entries {
			if entry.directory ||
			   entry.name == "tvshow.nfo" ||
			   filepath.ext(entry.name) != ".nfo" {continue}
			if media_file(entries[:], strings.trim_suffix(entry.name, ".nfo")) !=
			   "" {has_episodes = true; break}
		}
	}
	for entry in entries {
		// Lazy scans only need one NFO/media pair per show, not episode metadata.
		if !movies && !episodes && depth >= 1 && has_episodes {break}
		if !entry.directory || strings.has_prefix(entry.name, ".") {continue}
		child := fmt.aprintf("%s/%s", path, entry.name)
		if discover(
			result,
			directories,
			source,
			child,
			movies,
			episodes,
			depth + 1,
			entry.modified_ns,
		) {has_episodes = true}
		delete(child)
	}
	directories[index].has_episodes = has_episodes
	return
}

VIDEO_EXTS := [?]string{".mkv", ".mp4", ".m2ts", ".avi", ".m4v", ".ts"}

// Return the directory entry, so availability checks and media lookup agree.
media_file :: proc(entries: []Entry, stem: string) -> string {
	for ext in VIDEO_EXTS {
		for entry in entries {
			if !entry.directory &&
			   strings.has_suffix(entry.name, ext) &&
			   strings.trim_suffix(entry.name, ext) == stem {return entry.name}
		}
	}
	return ""
}
