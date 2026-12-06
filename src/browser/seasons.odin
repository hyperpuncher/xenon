package browser

import clay "../../vendor/clay"
import "../library"
import "core:fmt"
import "core:slice"
import "core:strconv"

seasons: [dynamic]int
season: int = -1

collect_seasons :: proc() {
	clear(&seasons)
	if series_index < 0 {return}
	for item in catalog.items {
		if !library.belongs_to(item, catalog.items[series_index]) {continue}
		found := false
		for value in seasons {if value == item.season {found = true; break}}
		if !found {append(&seasons, item.season)}
	}
	slice.sort(seasons[:])
	for value in seasons {if value == season {return}}
	if len(seasons) == 0 {return}
	season = seasons[0]
	for value in seasons {if value > 0 {season = value; break}}
}

later_episode :: proc(a, b: library.Item) -> bool {
	if a.season != b.season {return a.season > b.season}
	if a.episode != b.episode {return a.episode > b.episode}
	return a.episode_end > b.episode_end
}

episode_label :: proc(episode: library.Item) -> string {
	if episode.episode_end > episode.episode {
		return fmt.tprintf(
			"S%02d E%02d-E%02d",
			episode.season,
			episode.episode,
			episode.episode_end,
		)
	}
	return fmt.tprintf("S%02d E%02d", episode.season, episode.episode)
}

last_played_episode :: proc() -> (best: int, ok: bool) {
	if series_index < 0 || played_lookup == nil {return -1, false}
	latest: i64
	for item, i in catalog.items {
		if !library.belongs_to(item, catalog.items[series_index]) {continue}
		stamp := played_lookup(item)
		if stamp <= 0 {continue}
		if !ok || stamp > latest || (stamp == latest && later_episode(item, catalog.items[best])) {
			best, latest, ok = i, stamp, true
		}
	}
	return
}

season_index :: proc() -> int {
	for value, i in seasons {if value == season {return i}}
	return 0
}

choose_season :: proc(value: int) {
	season = value
	selected = 0
	refresh_items()
}

count_label :: proc() -> string {
	if series_index >= 0 {
		total := 0
		for index in visible {
			item := catalog.items[index]
			total += item.episode_end > item.episode ? item.episode_end - item.episode + 1 : 1
		}
		return fmt.tprintf("%d %s", total, total == 1 ? "episode" : "episodes")
	}
	return fmt.tprintf("%d titles", len(visible))
}

// The selected season's first known air year, not the selected episode's year.
season_year :: proc() -> (year: string) {
	first := 0
	for index in visible {
		candidate := catalog.items[index].year
		value, ok := strconv.parse_int(candidate)
		if len(candidate) == 4 && ok && value > 0 && (first == 0 || value < first) {
			year, first = candidate, value
		}
	}
	return
}

season_tabs :: proc() {
	if clay.UI()({layout = {childGap = 4, childAlignment = {y = .Center}}}) {
		start := max(0, season_index() - 2)
		for value in seasons[start:min(start + 5, len(seasons))] {
			active := value == season
			id := clay.ID("season", u32(value))
			hovered, held := clay.PointerOver(id), pressed(id)
			if clay.UI(id)(
			{
				layout = {padding = clay.PaddingAll(3)},
				backgroundColor = active && focus == .Season && !hovered ? TEXT : clay.Color{},
				cornerRadius = clay.CornerRadiusAll(12),
			},
			) {
				if clay.UI()(
				{
					layout = {padding = {12, 12, 4, 4}},
					backgroundColor = button_background(active, hovered, held),
					cornerRadius = clay.CornerRadiusAll(9),
				},
				) {
					label(
						value == 0 ? "specials" : fmt.tprintf("season %d", value),
						0,
						active || hovered || held ? TEXT : MUTED,
						.None,
					)
				}
			}
		}
	}
}
