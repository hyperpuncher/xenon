package library

import "core:fmt"
import "core:path/filepath"
import "core:slice"
import "core:strings"

NFO_File :: struct {
	path:      string,
	size:      u64,
	directory: int,
}
Scan_Directory :: struct {
	path:    string,
	entries: [dynamic]Entry,
	movies:  bool,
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
	if source.read == nil {source.read = read_local}
	directories: [dynamic]Scan_Directory
	files: [dynamic]NFO_File
	defer {
		for file in files {delete(file.path)}
		delete(files)
		for directory in directories {for entry in directory.entries {delete(entry.name)}; delete(directory.entries); delete(directory.path)}
		delete(directories)
	}
	if episodes_only {discover(&result, &directories, source, root, false, true, 0)} else {
		for group in ([]string{"movies", "tv"}) {
			path := fmt.aprintf("%s/%s", root, group)
			discover(&result, &directories, source, path, group == "movies", include_episodes, 0)
			delete(path)
		}
	}
	for directory, index in directories {
		for entry in directory.entries {
			if entry.directory ||
			   filepath.ext(entry.name) != ".nfo" ||
			   (episodes_only && entry.name == "tvshow.nfo") {continue}
			append(
				&files,
				NFO_File{fmt.aprintf("%s/%s", directory.path, entry.name), entry.size, index},
			)
		}
	}
	if source.prefetch != nil {source.prefetch(source.data, files[:])}
	for file in files {
		directory := directories[file.directory]
		data, ok := source.read(source.data, file.path, file.size)
		if !ok {append(&result.issues, fmt.aprintf("cannot read %s", file.path)); continue}
		item, valid := parse_nfo(string(data))
		delete(data)
		if !valid {append(&result.issues, fmt.aprintf("invalid NFO: %s", file.path)); continue}
		if directory.movies != (item.kind == .Movie) ||
		   (!include_episodes && item.kind == .Episode) ||
		   (episodes_only && item.kind != .Episode) {destroy_item(item); continue}
		item.nfo_path, item.directory = strings.clone(file.path), strings.clone(directory.path)
		stem := strings.trim_suffix(filepath.base(file.path), ".nfo")
		if item.kind != .Series {
			for ext in ([]string{".mkv", ".mp4", ".m2ts", ".avi", ".m4v", ".ts"}) {
				name := strings.concatenate({stem, ext})
				if contains(
					directory.entries[:],
					name,
				) {item.media_path = fmt.aprintf("%s/%s", directory.path, name)}
				delete(name)
				if item.media_path != "" {break}
			}
			if item.media_path ==
			   "" {append(&result.issues, fmt.aprintf("no matching media: %s", file.path)); destroy_item(item); continue}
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
) {
	entries, ok := source.list(source.data, path)
	if !ok {append(&result.issues, fmt.aprintf("cannot read %s", path)); return}
	append(directories, Scan_Directory{strings.clone(path), entries, movies})
	if !movies && !episodes && depth >= 1 {return}
	for entry in entries {
		if !entry.directory || strings.has_prefix(entry.name, ".") {continue}
		child := fmt.aprintf("%s/%s", path, entry.name)
		discover(result, directories, source, child, movies, episodes, depth + 1)
		delete(child)
	}
}
