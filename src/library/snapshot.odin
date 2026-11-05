package library

import "../cache"
import "core:encoding/json"
import "core:fmt"

// A source-scoped catalog can be shown before the next server scan completes.
read_snapshot :: proc(store: ^cache.Store, root: string) -> (Catalog, bool) {
	key := fmt.aprintf("catalog-v1:%s", root)
	defer delete(key)
	data, found := cache.get(store, key, {})
	if !found {return {}, false}
	defer delete(data)
	catalog: Catalog
	err := json.unmarshal(data, &catalog, .JSON)
	valid := err == nil && len(catalog.issues) == 0
	for &item in catalog.items {
		// These two Item fields normally borrow static labels, including on teardown.
		quality, rating_source := item.quality, item.rating_source
		item.quality, item.rating_source = "", ""
		for label in ([]string{"4K", "FHD", "HD", "SD"}) {
			if quality == label {item.quality = label; break}
		}
		if rating_source == "IMDb" {item.rating_source = "IMDb"}
		valid =
			valid &&
			(quality == "" || item.quality != "") &&
			(rating_source == "" || item.rating_source != "") &&
			(item.kind == .Movie || item.kind == .Series || item.kind == .Episode) &&
			item.title != "" &&
			item.nfo_path != "" &&
			item.directory != "" &&
			(item.kind == .Series || item.media_path != "")
		delete(quality); delete(rating_source)
	}
	if !valid {destroy(&catalog); return {}, false}
	return catalog, true
}

write_snapshot :: proc(store: ^cache.Store, root: string, catalog: Catalog) -> bool {
	// A failed or partial scan must not replace the last complete startup page.
	if len(catalog.issues) != 0 {return false}
	data, err := json.marshal(catalog)
	if err != nil {return false}
	defer delete(data)
	key := fmt.aprintf("catalog-v1:%s", root)
	defer delete(key)
	return cache.put(store, key, {}, data, replace = true)
}
