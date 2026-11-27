package remote

import "../nfs"
import "../player"
import "core:fmt"
import "core:slice"
import "core:strings"

@(private = "file")
sub_exts := [?]string{".srt", ".ass", ".ssa", ".vtt", ".sub", ".sup"}

@(private = "file")
video_exts := [?]string{".mkv", ".mp4", ".m2ts", ".avi", ".m4v", ".ts"}

@(private = "file")
SUB_DIRS :: [?]string{"subs", "subtitles", "sub"}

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
	lower := strings.to_lower(rest != "" ? rest : stem, context.temp_allocator)

	Lang_Map :: struct {
		token: string,
		code:  string,
	}
	LANGS :: [?]Lang_Map {
		{"english", "eng"},
		{"eng", "eng"},
		{"en", "eng"},
		{"russian", "rus"},
		{"rus", "rus"},
		{"ru", "rus"},
		{"spanish", "spa"},
		{"spa", "spa"},
		{"es", "spa"},
		{"french", "fre"},
		{"fre", "fre"},
		{"fra", "fre"},
		{"fr", "fre"},
		{"german", "ger"},
		{"ger", "ger"},
		{"deu", "ger"},
		{"de", "ger"},
		{"japanese", "jpn"},
		{"jpn", "jpn"},
		{"ja", "jpn"},
		{"ukrainian", "ukr"},
		{"ukr", "ukr"},
		{"uk", "ukr"},
		{"polish", "pol"},
		{"pol", "pol"},
		{"pl", "pol"},
		{"italian", "ita"},
		{"ita", "ita"},
		{"it", "ita"},
		{"portuguese", "por"},
		{"por", "por"},
		{"pt", "por"},
	}

	found_lang := ""
	scan := lower
	for len(scan) > 0 {
		for len(scan) > 0 && is_sep(scan[0]) {scan = scan[1:]}
		end := 0
		for end < len(scan) && !is_sep(scan[end]) {end += 1}
		tok := scan[:end]
		scan = scan[end:]
		for entry in LANGS {
			if tok == entry.token {
				found_lang = entry.code
				break
			}
		}
		if found_lang != "" {break}
	}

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
list_nfs_dir :: proc(
	client: ^nfs.NFS_Context,
	dir_path: string,
) -> (
	files: [dynamic]string,
	dirs: [dynamic]string,
	ok: bool,
) {
	cpath := strings.clone_to_cstring(dir_path)
	defer delete(cpath)
	handle: ^nfs.NFS_Dir
	if nfs.nfs_opendir(client, cpath, &handle) < 0 {return nil, nil, false}
	defer nfs.nfs_closedir(client, handle)
	for {
		entry := nfs.nfs_readdir(client, handle)
		if entry == nil {break}
		name := string(entry.name)
		if name == "." || name == ".." {continue}
		if entry.type == 1 {
			append(&files, strings.clone(name))
		} else if entry.type == 2 {
			append(&dirs, strings.clone(name))
		}
	}
	return files, dirs, true
}

@(private = "file")
collect_dir_subs :: proc(
	out: ^[dynamic]player.External_Sub,
	dir_path: string,
	files: []string,
	video_stem: string,
	require_match: bool,
) {
	for name in files {
		if !has_ext(name, sub_exts[:]) {continue}
		if require_match && !stem_matches(name, video_stem) {continue}
		full_path := fmt.aprintf("%s/%s", strings.trim_right(dir_path, "/"), name)
		url := nfs.file_url(library_config.export_url, full_path)
		delete(full_path)
		lang, title := guess_sub_lang_and_title(name, video_stem)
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

	client, err := nfs.connect(library_config.export_url)
	defer delete(err)
	if client == nil {return out}
	defer nfs.nfs_destroy_context(client)

	files, dirs, ok := list_nfs_dir(client, dir)
	if !ok {return out}
	defer {
		for f in files {delete(f)}; delete(files)
		for d in dirs {delete(d)}; delete(dirs)
	}

	video_count := 0
	for f in files {
		if has_ext(f, video_exts[:]) {video_count += 1}
	}
	single_video := video_count <= 1

	collect_dir_subs(&out, dir, files[:], video_stem, !single_video)

	for d in dirs {
		lower_d := strings.to_lower(d, context.temp_allocator)
		is_sub_dir := false
		for candidate in SUB_DIRS {
			if lower_d == candidate {is_sub_dir = true; break}
		}
		if !is_sub_dir {continue}
		sub_dir := fmt.aprintf("%s/%s", dir, d)
		defer delete(sub_dir)
		sfiles, sdirs, sok := list_nfs_dir(client, sub_dir)
		if !sok {continue}
		collect_dir_subs(&out, sub_dir, sfiles[:], video_stem, !single_video)
		for sd in sdirs {
			if strings.equal_fold(sd, video_stem) {
				nested := fmt.aprintf("%s/%s", sub_dir, sd)
				nfiles, ndirs, nok := list_nfs_dir(client, nested)
				if nok {
					collect_dir_subs(&out, nested, nfiles[:], video_stem, false)
					for f in nfiles {delete(f)}; delete(nfiles)
					for nd in ndirs {delete(nd)}; delete(ndirs)
				}
				delete(nested)
			}
		}
		for f in sfiles {delete(f)}; delete(sfiles)
		for sd in sdirs {delete(sd)}; delete(sdirs)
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
