package library

// All these strings are owned. Quality and rating_source are static labels.
destroy_item :: proc(item: Item) {
	for value in ([]string{item.title, item.plot, item.year, item.rating, item.genres, item.nfo_path, item.directory, item.media_path, item.poster_path, item.fanart_path, item.logo_path, item.premiered, item.runtime, item.hdr}) {delete(value)}
}

destroy :: proc(catalog: ^Catalog) {
	for item in catalog.items {destroy_item(item)}
	for issue in catalog.issues {delete(issue)}
	delete(catalog.items)
	delete(catalog.issues)
	for path in catalog.artwork {delete(path)}
	delete(catalog.artwork)
	catalog^ = {}
}
