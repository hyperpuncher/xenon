# xenon

lightweight native media browser and player for webOS

uses existing NFO metadata and artwork, with direct NFS access. no video or
audio re-encoding.

## built with

- [odin](https://odin-lang.org/)
- [sdl3](https://www.libsdl.org/)
- [clay](https://github.com/nicbarker/clay)
- [ffmpeg](https://ffmpeg.org/)
- [libass](https://github.com/libass/libass) 0.17.5 or later
- [libnfs](https://github.com/sahlberg/libnfs)
- [libjpeg-turbo](https://libjpeg-turbo.org/) 3 or later

## development

work in progress. desktop and TV library browsing are available. playback is experimental.

webOS library playback supports external SRT, ASS, and SSA subtitle files.
a sidecar wins over an embedded track when both match the same preferred language.

```sh
just dev /path/to/media
just check
just test
```

## build and install

`just build` builds the local Linux binary. Device builds only write local
artifacts; install copies an existing artifact and does not launch it.

```sh
# ODROID: install sdl3_ttf with pacman, then sync the ARM64 sysroot.
# Include /opt/ffmpeg-amlogic from the device for hardware-enabled libmpv.
ARM64_SYSROOT=/path/to/odroid-sysroot just build odroid
just install odroid

# webOS: prepare the pinned SDK and runtime once, then build the IPK.
just setup-webos
just build webos
just install webos
```

ODROID builds read libraries from the sysroot, not from another project.
Use `FFMPEG_AMLOGIC_PREFIX` if libmpv is staged separately. The ODROID
payload includes this libmpv for Xenon only. The other libraries stay on the device.

Before building and staging mpv 0.42.0, apply
[the DTS-HD resume patch](patches/mpv-dts-hd-resume.patch) and
[the Meson OSD patch](patches/mpv-meson-linear-osd.patch).

webOS builds and diagnostics use the `ares` tools on PATH. Only TV installation
uses the patched `ares-install` from `just setup-webos`, to avoid an SSH
transfer issue with the stock CLI.

Use `just test` for local tests. After installing a webOS build, use
`just tv-smoke` to verify startup, catalog refresh, and artwork on the TV.
The smoke test uses the installed app and stops it when done.

The ODROID payload is in `build/odroid/`; the TV package is
`build/webos/xenon.ipk`. Builds embed fonts and UI icons. The desktop entry,
launcher icons, and license notices are separate files for the OS and users.

Set up the library separately. On Linux, put a copy of
[the example config](app/library.example.json) in
`~/.config/xenon/library.json`. On webOS, put it in
`/media/developer/xenon/library.json`. The installer preserves an existing TV
config and copies the old packaged config there on upgrade if needed.
Leave the NFS version out of the URL to use libnfs’s default (NFSv3).