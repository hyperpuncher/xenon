# xenon

lightweight native media browser and player for Linux and webOS

## features

- browse movies and shows with existing NFO metadata and artwork
- play directly from an NFS share without transcoding
- resume playback and use embedded or external subtitles

## built with

- [odin](https://odin-lang.org/)
- [sdl3](https://www.libsdl.org/)
- [clay](https://github.com/nicbarker/clay)

## library setup

copy [the example config](app/library.example.json) and set `export_url` and `media_root` for your library.

- Linux: `~/.config/xenon/library.json`
- webOS: `/media/developer/xenon/library.json`

## development

### Linux

```sh
just build
just dev /path/to/media
just test
```

for the odroid, run `just build arm64 && just install odroid`. add `release`
as the second argument to both recipes to build and install the optimized artifact.

### webOS

```sh
just setup-webos
just build webos
just install webos
```

requires the webOS `ares` tools and a TV configured for developer mode to install.
