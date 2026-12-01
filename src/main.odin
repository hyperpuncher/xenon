#+build linux:default
package main

import "./browser"
import "core:fmt"
import "core:os"

main :: proc() {
	if len(os.args) == 1 {
		if !run_app() {os.exit(1)}
		return
	}
	if len(os.args) == 3 && os.args[1] == "--library" {
		if !run_app(os.args[2]) {os.exit(1)}
		return
	}
	if len(os.args) == 2 || (len(os.args) == 4 && os.args[2] == "--snapshot") {
		snapshot := len(os.args) == 4 ? os.args[3] : ""
		if !browser.desktop(os.args[1], snapshot) {os.exit(1)}
		return
	}
	fmt.eprintln(
		"usage: xenon [--library <library.json> | <media-root> [--snapshot <output.png>]]",
	)
	os.exit(2)
}
