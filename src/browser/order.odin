package browser

import "../library"
import pref "../preferences"
import "core:slice"
import "core:strings"

SORT_ICONS := [pref.Sort]string {
	.Alphabetic  = "app/icons/arrow-down-a-z.svg",
	.Newest      = "app/icons/calendar-arrow-down.svg",
	.Last_Played = "app/icons/rotate-ccw-clock.svg",
}
LIBRARY_SAVE_ERROR :: "Could not save library settings"

restore_library_view :: proc() {
	tab = preferences.library_tab == .Series ? .Series : .Movie
	selected, series_index, season = 0, -1, -1
	refresh_items()
}

save_library_view :: proc() {
	preferences.library_tab = tab == .Series ? .Series : .Movies
	settings_dirty = true
	if !write_settings() {notice = LIBRARY_SAVE_ERROR}
}

select_tab :: proc(kind: library.Kind) {
	if tab == kind {return}
	tab, selected = kind, 0
	refresh_items()
	save_library_view()
}

cycle_sort :: proc() {
	preferences.sort = pref.Sort((int(preferences.sort) + 1) % len(SORT_ICONS))
	selected = 0
	refresh_items()
	save_library_view()
}

sort_visible :: proc() {
	if len(visible) < 2 {return}
	Sort_Key :: struct {
		title: string,
		stamp: i64,
	}
	keys := make([]Sort_Key, len(catalog.items))
	defer {for key in keys {delete(key.title)}; delete(keys)}
	for index in visible {
		item := catalog.items[index]
		keys[index].title = strings.to_lower(item.title)
		switch preferences.sort {
		case .Alphabetic:
		case .Newest:
			keys[index].stamp = item.added_at
		case .Last_Played:
			if played_lookup != nil {keys[index].stamp = played_lookup(item)}
		}
	}
	// Compute history keys once per item, not once per comparison.
	slice.sort_by_with_data(visible[:], proc(a, b: int, data: rawptr) -> bool {
			keys := cast(^[]Sort_Key)data
			x, y := keys^[a], keys^[b]
			if x.stamp != y.stamp {return x.stamp > y.stamp}
			if x.title != y.title {return strings.compare(x.title, y.title) < 0}
			left, right := catalog.items[a].nfo_path, catalog.items[b].nfo_path
			if left != right {return strings.compare(left, right) < 0}
			return a < b
		}, &keys)
}
