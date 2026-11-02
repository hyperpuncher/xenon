package main

import "./browser"
import "core:fmt"
import "core:os"

main :: proc() {
	if len(os.args) != 2 && (len(os.args) != 4 || os.args[2] != "--snapshot") {
		fmt.eprintln("usage: xenon <media-root> [--snapshot <output.png>]")
		os.exit(2)
	}
	snapshot := len(os.args) == 4 ? os.args[3] : ""
	if !browser.desktop(os.args[1], snapshot) {os.exit(1)}
}
