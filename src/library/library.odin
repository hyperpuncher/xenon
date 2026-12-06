package library

import "../cache"
import "core:encoding/xml"
import "core:strconv"
import "core:strings"
import "core:time"

Kind :: enum {
	Movie,
	Series,
	Episode,
}
Item :: struct {
	kind:                                         Kind,
	title, plot, year, rating, genres:            string,
	rating_source:                                string,
	nfo_path, directory, media_path, poster_path: string,
	fanart_path, logo_path:                       string,
	premiered, runtime, quality, hdr:             string,
	season, episode, episode_end:                 int,
	added_at:                                     i64,
}
File_Version :: cache.Version
Catalog :: struct {
	items:   [dynamic]Item,
	issues:  [dynamic]string,
	artwork: map[string]File_Version,
}

less :: proc(a, b: Item) -> bool {
	if a.kind != b.kind {return a.kind < b.kind}
	if a.kind == .Episode {
		if a.directory != b.directory {return a.directory < b.directory}
		if a.season != b.season {return a.season < b.season}
		if a.episode != b.episode {return a.episode < b.episode}
		if a.episode_end != b.episode_end {return a.episode_end < b.episode_end}
	}
	return strings.compare(a.title, b.title) < 0
}

NFO_OPTIONS :: xml.Options {
	flags = {.Ignore_Unsupported, .Decode_SGML_Entities},
}

@(private = "file")
nfo_xml_slice :: proc(input: string) -> string {
	// Kodi combination NFOs can append scraper URLs after the closing root tag.
	for tag in ([3]string{"</movie>", "</tvshow>", "</episodedetails>"}) {
		if idx := strings.last_index(input, tag); idx >= 0 {
			tail := strings.trim_space(input[idx + len(tag):])
			if tail == "" {return input}
			all_urls := true
			it := tail
			for line in strings.split_lines_iterator(&it) {
				trimmed := strings.trim_space(line)
				if trimmed == "" {continue}
				if !strings.has_prefix(trimmed, "http://") &&
				   !strings.has_prefix(trimmed, "https://") {
					all_urls = false
					break
				}
			}
			if all_urls {return input[:idx + len(tag)]}
		}
	}
	return input
}

@(private = "file")
wrap_multi_episode_nfo :: proc(input: string) -> (wrapped: string, ok: bool) {
	trimmed := strings.trim_prefix(input, "\xef\xbb\xbf")
	trimmed = strings.trim_left_space(trimmed)
	prologue := ""
	body := trimmed
	if strings.has_prefix(body, "<?xml") {
		end := strings.index(body, "?>")
		if end < 0 {return "", false}
		prologue = body[:end + 2]
		body = strings.trim_left_space(body[end + 2:])
	}
	if !strings.has_prefix(body, "<episodedetails") ||
	   strings.count(body, "</episodedetails>") < 2 {
		return "", false
	}
	return strings.concatenate(
			{prologue, "<episodedetails-list>", body, "</episodedetails-list>"},
		),
		true
}

parse_nfo :: proc(input: string) -> (Item, bool) {
	sliced := nfo_xml_slice(input)
	doc, err := xml.parse(sliced, NFO_OPTIONS, error_handler = nil, allocator = context.allocator)
	if err == .None {
		defer xml.destroy(doc)
		return read_document(doc)
	}
	xml.destroy(doc)
	if err != .Unexpected_Token {return {}, false}
	wrapped, can_wrap := wrap_multi_episode_nfo(sliced)
	if !can_wrap {return {}, false}
	defer delete(wrapped)
	multi_doc, multi_err := xml.parse(
		wrapped,
		NFO_OPTIONS,
		error_handler = nil,
		allocator = context.allocator,
	)
	defer xml.destroy(multi_doc)
	if multi_err != .None {return {}, false}
	return read_multi_episode(multi_doc)
}

read_document :: proc(doc: ^xml.Document, root: xml.Element_ID = 0) -> (item: Item, ok: bool) {
	if doc == nil || root >= doc.element_count {return}
	switch doc.elements[root].ident {
	case "movie":
		item.kind = .Movie
	case "tvshow":
		item.kind = .Series
	case "episodedetails":
		item.kind = .Episode
	case:
		return
	}
	item.title = field(doc, root, "title")
	if item.title == "" {return}
	item.plot = field(doc, root, "plot")
	item.year = field(doc, root, "year")
	if item.year == "" {
		date := field(doc, root, item.kind == .Episode ? "aired" : "premiered")
		if len(date) >= 4 {item.year = strings.clone(date[:4])}
		delete(date)
	}
	item.rating = field(doc, root, "rating")
	if ratings, have_ratings := xml.find_child_by_ident(doc, root, "ratings"); have_ratings {
		for i := 0;; i += 1 {
			rating, have_rating := xml.find_child_by_ident(doc, ratings, "rating", i)
			if !have_rating {break}
			name, _ := xml.find_attribute_val_by_key(doc, rating, "name")
			if !strings.equal_fold(name, "imdb") {continue}
			if value, have_value := xml.find_child_by_ident(doc, rating, "value"); have_value {
				preferred := element_text(doc, value)
				if preferred !=
				   "" {delete(item.rating); item.rating = preferred; item.rating_source = "IMDb"; break}
			}
		}
	}
	item.premiered = field(doc, root, "premiered")
	added := field(doc, root, "dateadded")
	item.added_at = added_time(added)
	delete(added)
	item.runtime = field(doc, root, "runtime")
	parent := root
	for tag in ([]string{"fileinfo", "streamdetails", "video"}) {
		child, found := xml.find_child_by_ident(doc, parent, tag)
		if !found {break}
		parent = child
		if tag == "video" {
			width, height: int
			if id, have_width := xml.find_child_by_ident(doc, parent, "width");
			   have_width {width = int_element(doc, id)}
			if id, have_height := xml.find_child_by_ident(doc, parent, "height");
			   have_height {height = int_element(doc, id)}
			switch {
			case width >= 3840 || height >= 2160:
				item.quality = "4K"
			case width >= 1920 || height >= 1080:
				item.quality = "FHD"
			case width >= 1280 || height >= 720:
				item.quality = "HD"
			case width > 0 || height > 0:
				item.quality = "SD"
			}
			if id, have_hdr := xml.find_child_by_ident(doc, parent, "hdrtype");
			   have_hdr {item.hdr = element_text(doc, id)}
		}
	}
	season, episode := field(doc, root, "season"), field(doc, root, "episode")
	item.season, _ = strconv.parse_int(season)
	item.episode, _ = strconv.parse_int(episode)
	delete(season); delete(episode)
	genres: [dynamic]string
	for i := 0;; i += 1 {
		id, found := xml.find_child_by_ident(doc, root, "genre", i)
		if !found {break}
		append(&genres, element_text(doc, id))
	}
	item.genres = strings.join(genres[:], " / ")
	for genre in genres {delete(genre)}
	delete(genres)
	return item, true
}

@(private = "file")
read_multi_episode :: proc(doc: ^xml.Document) -> (item: Item, ok: bool) {
	if doc == nil || doc.element_count == 0 || doc.elements[0].ident != "episodedetails-list" {
		return
	}
	count := 0
	min_ep, max_ep: int
	for value in doc.elements[0].value {
		if text, is_text := value.(string); is_text {
			if strings.trim_space(text) != "" {destroy_item(item); return {}, false}
			continue
		}
		child, is_elem := value.(xml.Element_ID)
		if !is_elem || doc.elements[child].ident != "episodedetails" {
			destroy_item(item)
			return {}, false
		}
		part, part_ok := read_document(doc, child)
		if !part_ok {
			destroy_item(part)
			destroy_item(item)
			return {}, false
		}
		if count == 0 {
			item = part
			min_ep, max_ep = part.episode, part.episode
		} else {
			if part.episode > 0 {
				if min_ep == 0 {
					min_ep, max_ep = part.episode, part.episode
				} else {
					min_ep = min(min_ep, part.episode)
					max_ep = max(max_ep, part.episode)
				}
			}
			if part.title != "" && part.title != item.title {
				combined := strings.concatenate({item.title, " / ", part.title})
				delete(item.title)
				item.title = combined
			}
			for pair in ([6][2]^string{{&item.plot, &part.plot}, {&item.year, &part.year}, {&item.premiered, &part.premiered}, {&item.runtime, &part.runtime}, {&item.hdr, &part.hdr}, {&item.genres, &part.genres}}) {
				if pair[0]^ == "" && pair[1]^ != "" {pair[0]^, pair[1]^ = pair[1]^, ""}
			}
			if item.rating == "" && part.rating != "" {
				item.rating, part.rating = part.rating, ""
				item.rating_source = part.rating_source
			}
			if item.quality == "" && part.quality != "" {item.quality = part.quality}
			if item.added_at == 0 && part.added_at > 0 {item.added_at = part.added_at}
			destroy_item(part)
		}
		count += 1
	}
	if count < 2 {destroy_item(item); return {}, false}
	item.episode = min_ep
	if max_ep > min_ep {item.episode_end = max_ep}
	return item, true
}

// Kodi NFO dates can omit the zone. Treat those dates consistently as UTC.
added_time :: proc(value: string) -> i64 {
	if value == "" {return 0}
	buf: [20]u8
	text := value
	if len(value) == 19 {
		copy(buf[:19], value)
		buf[19] = 'Z'
		text = string(buf[:])
	}
	stamp, consumed := time.iso8601_to_time_utc(text)
	if consumed == 0 || consumed != len(text) {return 0}
	return max(0, time.to_unix_nanoseconds(stamp))
}

int_element :: proc(doc: ^xml.Document, id: xml.Element_ID) -> int {
	text := element_text(doc, id)
	defer delete(text)
	value, _ := strconv.parse_int(text)
	return value
}

field :: proc(doc: ^xml.Document, parent: xml.Element_ID, name: string) -> string {
	id, found := xml.find_child_by_ident(doc, parent, name)
	if !found {return ""}
	return element_text(doc, id)
}

element_text :: proc(doc: ^xml.Document, id: xml.Element_ID) -> string {
	text: strings.Builder
	defer strings.builder_destroy(&text)
	for value in doc.elements[id].value {
		if part, ok := value.(string); ok {strings.write_string(&text, part)}
	}
	return strings.clone(strings.trim_space(strings.to_string(text)))
}

belongs_to :: proc(episode, series: Item) -> bool {
	if episode.kind != .Episode || series.kind != .Series {return false}
	if episode.directory == series.directory {return true}
	return(
		strings.has_prefix(episode.directory, series.directory) &&
		len(episode.directory) > len(series.directory) &&
		episode.directory[len(series.directory)] == '/' \
	)
}
