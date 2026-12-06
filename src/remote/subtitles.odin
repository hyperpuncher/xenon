package remote

import "../library"
import "../nfs"
import "../player"
import pref "../preferences"
import "core:fmt"
import "core:slice"
import "core:strings"

@(private = "file")
sub_exts := [?]string{".srt", ".ass", ".ssa", ".vtt", ".sub", ".sup"}

@(private = "file")
SUB_DIRS :: [?]string{"subs", "subtitles", "sub"}

@(private = "file")
subtitle_client: ^nfs.NFS_Context

@(private)
close_subtitles :: proc() {
	if subtitle_client != nil {
		nfs.nfs_destroy_context(subtitle_client)
		subtitle_client = nil
	}
}

@(private = "file")
has_ext :: proc(name: string, exts: []string) -> bool {
	lower := strings.to_lower(name, context.temp_allocator)
	for ext in exts {
		if strings.has_suffix(lower, ext) {return true}
	}
	return false
}

@(private = "file")
strip_ext :: proc(name: string) -> string {
	if dot := strings.last_index_byte(name, '.'); dot > 0 {return name[:dot]}
	return name
}

@(private = "file")
is_sep :: proc(ch: u8) -> bool {
	return ch == '.' || ch == '-' || ch == '_' || ch == ' ' || ch == '(' || ch == '['
}

// Match "Movie.en.srt" against "Movie", rejecting "S01E010.srt" against "S01E01".
@(private)
stem_matches :: proc(file_name, video_stem: string) -> bool {
	sub_stem := strings.to_lower(strip_ext(file_name), context.temp_allocator)
	vid_stem := strings.to_lower(video_stem, context.temp_allocator)
	if !strings.has_prefix(sub_stem, vid_stem) {return false}
	if len(sub_stem) == len(vid_stem) {return true}
	return is_sep(sub_stem[len(vid_stem)])
}

@(private)
guess_sub_lang_and_title :: proc(file_name, video_stem: string) -> (lang, title: string) {
	stem := strip_ext(file_name)
	rest := stem
	if stem_matches(file_name, video_stem) && len(stem) > len(video_stem) {
		rest = strings.trim_left(stem[len(video_stem):], ".-_ ")
	}

	found_lang := ""
	fallback_lang := ""
	scan := rest != "" ? rest : stem
	for len(scan) > 0 {
		for len(scan) > 0 && is_sep(scan[0]) {scan = scan[1:]}
		end := 0
		for end < len(scan) && !is_sep(scan[end]) {end += 1}
		tok := scan[:end]
		scan = scan[end:]
		if lang_id := pref.language(tok); lang_id != .None {
			code := pref.LANGUAGES[lang_id].code
			if len(tok) >= 3 {
				found_lang = code
				break
			}
			if fallback_lang == "" {fallback_lang = code}
		}
	}
	if found_lang == "" {found_lang = fallback_lang}

	ext := ""
	if dot := strings.last_index_byte(file_name, '.'); dot >= 0 {
		ext = strings.to_upper(file_name[dot + 1:], context.temp_allocator)
	}
	clean_title := rest != "" ? rest : stem
	if ext != "" {
		title = fmt.aprintf("%s (%s)", clean_title, ext)
	} else {
		title = strings.clone(clean_title)
	}
	lang = strings.clone(found_lang)
	return lang, title
}

@(private = "file")
destroy_entries :: proc(entries: ^[dynamic]library.Entry) {
	for entry in entries {delete(entry.name)}
	delete(entries^)
	entries^ = nil
}

@(private = "file")
list_sub_dir :: proc(dir_path: string) -> ([dynamic]library.Entry, bool) {
	had_client := subtitle_client != nil
	if !had_client {
		client, err := nfs.connect(library_config.export_url)
		delete(err)
		subtitle_client = client
	}
	if entries, ok := list_nfs_entries(subtitle_client, dir_path); ok {
		return entries, true
	}
	if !had_client {return nil, false}
	// Reconnect once if an idle NFS connection dropped.
	close_subtitles()
	client, err := nfs.connect(library_config.export_url)
	delete(err)
	subtitle_client = client
	return list_nfs_entries(subtitle_client, dir_path)
}

@(private = "file")
collect_dir_subs :: proc(
	out: ^[dynamic]player.External_Sub,
	dir_path: string,
	entries: []library.Entry,
	video_stem: string,
	require_match: bool,
) {
	for entry in entries {
		if entry.directory || !has_ext(entry.name, sub_exts[:]) {continue}
		if require_match && !stem_matches(entry.name, video_stem) {continue}
		full_path := fmt.aprintf("%s/%s", strings.trim_right(dir_path, "/"), entry.name)
		url := nfs.file_url(library_config.export_url, full_path)
		delete(full_path)
		lang, title := guess_sub_lang_and_title(entry.name, video_stem)
		append(out, player.External_Sub{url = url, title = title, lang = lang})
	}
}

find_subtitles :: proc(media_path: string) -> [dynamic]player.External_Sub {
	out: [dynamic]player.External_Sub
	if media_path == "" || library_config.export_url == "" {return out}
	slash := strings.last_index_byte(media_path, '/')
	if slash <= 0 {return out}
	dir := media_path[:slash]
	video_name := media_path[slash + 1:]
	video_stem := strip_ext(video_name)

	entries, ok := list_sub_dir(dir)
	if !ok {return out}
	defer destroy_entries(&entries)

	video_count := 0
	for entry in entries {
		if !entry.directory && has_ext(entry.name, library.VIDEO_EXTS[:]) {video_count += 1}
	}
	single_video := video_count <= 1

	collect_dir_subs(&out, dir, entries[:], video_stem, !single_video)

	for entry in entries {
		if !entry.directory {continue}
		lower_d := strings.to_lower(entry.name, context.temp_allocator)
		is_sub_dir := false
		for candidate in SUB_DIRS {
			if lower_d == candidate {is_sub_dir = true; break}
		}
		if !is_sub_dir {continue}
		sub_dir := fmt.aprintf("%s/%s", dir, entry.name)
		defer delete(sub_dir)
		sub_entries, sok := list_sub_dir(sub_dir)
		if !sok {continue}
		collect_dir_subs(&out, sub_dir, sub_entries[:], video_stem, !single_video)
		for child in sub_entries {
			if child.directory && strings.equal_fold(child.name, video_stem) {
				nested := fmt.aprintf("%s/%s", sub_dir, child.name)
				if nested_entries, nok := list_sub_dir(nested); nok {
					collect_dir_subs(&out, nested, nested_entries[:], video_stem, false)
					destroy_entries(&nested_entries)
				}
				delete(nested)
			}
		}
		destroy_entries(&sub_entries)
	}

	slice.sort_by(out[:], proc(a, b: player.External_Sub) -> bool {
		return a.url < b.url
	})
	return out
}

destroy_subtitles :: proc(subs: ^[dynamic]player.External_Sub) {
	for s in subs {
		delete(s.url)
		delete(s.title)
		delete(s.lang)
	}
	delete(subs^)
	subs^ = nil
}
