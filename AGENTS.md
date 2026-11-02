# project notes

- use Odin, Clay, SDL3, and just.
- read relevant upstream documentation and examples in full before changes.
- keep metadata and artwork on the existing server. do not add metadata scraping.
- do not add video or audio re-encoding or subtitle burn-in.
- use Geist in the browser. reserve Geist Mono for player numbers.
- keep the app heading and footer out of the library interface.
- use Lucide film and tv icons for library tabs.
- use neutral interface colors and a partly transparent selected-tab background. keep artwork colors unchanged.
- use PNG for test screenshots.
- prefer IMDb ratings from NFO files. do not label other ratings as IMDb.
- show durations in hours and minutes.
- run `just fmt`, `just check`, and `just test` after changes.
- TV tests through ares are authorized for this work. preserve LeanTube, firmware, system libraries, and settings. do not change server access rules without permission.
- keep the reader, network access, queues, and player control in Odin. use C only for Clay and the small upstream LG C++ interface.
- use capability checks for webOS behavior, not TV model names.
- do not commit or publish without permission.
