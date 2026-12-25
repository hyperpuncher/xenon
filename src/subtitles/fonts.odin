#+build linux:default
package subtitles

// Embedded Rubik Medium upright and italic faces used by mpv (Linux/Odroid)
// and libass (webOS). Android loads the same files from APK assets.
RUBIK_TTF :: #load("../../app/fonts/Rubik-Medium.ttf")
RUBIK_ITALIC_TTF :: #load("../../app/fonts/Rubik-MediumItalic.ttf")
