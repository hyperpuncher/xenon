#+test
#+feature dynamic-literals
package library

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
movie_metadata_decodes_entities_and_keeps_server_text :: proc(t: ^testing.T) {
	item, ok := parse_nfo(
		`<movie><title>Love &amp; Robots</title><plot><![CDATA[<a story>]]></plot><year>2024</year><rating>8.5</rating><genre>Drama</genre><genre>Science Fiction</genre><actor><name>not a title</name></actor></movie>`,
	)
	defer destroy_item(item)
	testing.expect(t, ok)
	testing.expect_value(t, item.kind, .Movie)
	testing.expect_value(t, item.title, "Love & Robots")
	testing.expect_value(t, item.plot, "<a story>")
	testing.expect_value(t, item.year, "2024")
	testing.expect_value(t, item.rating, "8.5")
	testing.expect_value(t, item.rating_source, "")
	testing.expect_value(t, item.genres, "Drama / Science Fiction")
}

@(test)
imdb_is_preferred_over_the_default_and_legacy_ratings :: proc(t: ^testing.T) {
	item, ok := parse_nfo(
		`<movie><title>Film</title><rating>8.1</rating><ratings><rating name="themoviedb" default="true"><value>8.1</value></rating><rating name="imdb"><value>7.4</value></rating></ratings></movie>`,
	)
	defer destroy_item(item)
	testing.expect(t, ok)
	testing.expect_value(t, item.rating, "7.4")
	testing.expect_value(t, item.rating_source, "IMDb")
	fallback, fallback_ok := parse_nfo(
		`<movie><title>Film</title><rating>8.1</rating><ratings><rating name="imdb"><value /></rating></ratings></movie>`,
	)
	defer destroy_item(fallback)
	testing.expect(t, fallback_ok)
	testing.expect_value(t, fallback.rating, "8.1")
	testing.expect_value(t, fallback.rating_source, "")
}

@(test)
episode_numbers_and_series_year_come_from_nfo :: proc(t: ^testing.T) {
	item, ok := parse_nfo(
		`<episodedetails><title>Episode</title><season>10</season><episode>2</episode><aired>2022-11-17</aired></episodedetails>`,
	)
	defer destroy_item(item)
	testing.expect(t, ok)
	testing.expect_value(t, item.season, 10)
	testing.expect_value(t, item.episode, 2)
	testing.expect_value(t, item.year, "2022")
	series, series_ok := parse_nfo(
		`<tvshow><title>Series</title><premiered>2022-11-17</premiered></tvshow>`,
	)
	defer destroy_item(series)
	testing.expect(t, series_ok)
	testing.expect_value(t, series.kind, .Series)
	testing.expect_value(t, series.year, "2022")
}

@(test)
multi_episode_nfo_combines_adjacent_episode_details :: proc(t: ^testing.T) {
	nfo := `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<episodedetails>
  <title>eps2.0_unm4sk-pt1.tc</title>
  <season>2</season>
  <episode>1</episode>
  <aired>2016-07-13</aired>
  <plot>First part plot.</plot>
  <fileinfo><streamdetails><video><width>1920</width><height>1080</height></video></streamdetails></fileinfo>
</episodedetails>
<episodedetails>
  <title>eps2.0_unm4sk-pt2.tc</title>
  <season>2</season>
  <episode>2</episode>
  <aired>2016-07-13</aired>
  <plot>Second part plot.</plot>
</episodedetails>
`
	item, ok := parse_nfo(nfo)
	defer destroy_item(item)
	testing.expect(t, ok)
	testing.expect_value(t, item.kind, Kind.Episode)
	testing.expect_value(t, item.season, 2)
	testing.expect_value(t, item.episode, 1)
	testing.expect_value(t, item.episode_end, 2)
	testing.expect_value(t, item.title, "eps2.0_unm4sk-pt1.tc / eps2.0_unm4sk-pt2.tc")
	testing.expect_value(t, item.plot, "First part plot.")
	testing.expect_value(t, item.year, "2016")
	testing.expect_value(t, item.quality, "FHD")

	bad, bad_ok := parse_nfo(
		"<episodedetails><title>A</title></episodedetails>garbage<episodedetails><title>B</title></episodedetails>",
	)
	defer destroy_item(bad)
	testing.expect(t, !bad_ok)

	mixed, mixed_ok := parse_nfo(
		"<episodedetails><title>A</title></episodedetails><movie><title>B</title></movie>",
	)
	defer destroy_item(mixed)
	testing.expect(t, !mixed_ok)
}

@(test)
combination_nfo_ignores_trailing_urls :: proc(t: ^testing.T) {
	movie_nfo := "<movie><title>Arrival</title><year>2016</year></movie>\nhttps://www.imdb.com/title/tt2543164/\n"
	item, ok := parse_nfo(movie_nfo)
	defer destroy_item(item)
	testing.expect(t, ok)
	testing.expect_value(t, item.kind, Kind.Movie)
	testing.expect_value(t, item.title, "Arrival")

	show_nfo := "<tvshow><title>Dark</title></tvshow>\r\nhttps://www.themoviedb.org/tv/70523\r\nhttp://thetvdb.com/?tab=series&id=334824"
	show, ok_show := parse_nfo(show_nfo)
	defer destroy_item(show)
	testing.expect(t, ok_show)
	testing.expect_value(t, show.kind, Kind.Series)
	testing.expect_value(t, show.title, "Dark")

	garbage, ok_garbage := parse_nfo("<movie><title>Bad</title></movie>\nnot a url")
	defer destroy_item(garbage)
	testing.expect(t, !ok_garbage)
}

@(test)
invalid_metadata_does_not_become_a_library_item :: proc(t: ^testing.T) {
	for source in ([]string{"", "<movie><title>x</wrong></movie>", "<movie><title /></movie>", "<music><title>ignore</title></music>"}) {
		item, ok := parse_nfo(source)
		testing.expect(t, !ok, source)
		destroy_item(item)
	}
}

@(test)
series_matching_respects_directory_boundaries :: proc(t: ^testing.T) {
	series := Item {
		kind      = .Series,
		directory = "/media/tv/Show",
	}
	testing.expect(t, belongs_to({kind = .Episode, directory = "/media/tv/Show/Season 1"}, series))
	testing.expect(
		t,
		!belongs_to({kind = .Episode, directory = "/media/tv/Show Extended/Season 1"}, series),
	)
	testing.expect(t, !belongs_to({kind = .Movie, directory = "/media/tv/Show/Season 1"}, series))
}

@(test)
scan_reads_only_movies_and_tv_and_reports_missing_files :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-test-*", context.allocator)
	testing.expect(t, err == nil)
	if err != nil {return}
	defer delete(root)
	defer os.remove_all(root)
	files := map[string]string {
		"movies/Film/Film.nfo"         = `<movie><title>Film</title></movie>`,
		"movies/Film/Film.m2ts"        = "media fixture",
		"movies/Film/poster.jpg"       = "artwork fixture",
		"movies/Missing/Missing.nfo"   = `<movie><title>Missing</title></movie>`,
		"tv/Show/tvshow.nfo"           = `<tvshow><title>Show</title></tvshow>`,
		"tv/Show/Season 1/Episode.nfo" = `<episodedetails><title>Episode</title><season>1</season><episode>2</episode></episodedetails>`,
		"tv/Show/Season 1/Episode.mkv" = "media fixture",
		"audiobooks/Ignore.nfo"        = `<movie><title>Ignore</title></movie>`,
	}
	defer delete(files)
	for name, data in files {
		path := fmt.aprintf("%s/%s", root, name)
		dir := path[:strings.last_index_byte(path, '/')]
		mkdir_error := os.make_directory_all(dir)
		testing.expect(t, mkdir_error == nil || mkdir_error == .Exist)
		testing.expect(t, os.write_entire_file(path, data) == nil)
		delete(path)
	}
	catalog := scan(root)
	defer destroy(&catalog)
	testing.expect_value(t, len(catalog.items), 3)
	testing.expect_value(t, len(catalog.issues), 1)
	testing.expect(t, strings.contains(catalog.issues[0], "no matching media:"))
	testing.expect_value(t, catalog.items[0].title, "Film")
	testing.expect(t, strings.has_suffix(catalog.items[0].media_path, "Film.m2ts"))
	testing.expect(t, strings.has_suffix(catalog.items[0].poster_path, "poster.jpg"))
	testing.expect_value(t, catalog.items[2].episode, 2)
}
