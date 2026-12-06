# xenon

lightweight native media browser and player for Linux, Android TV, and webOS

## features

- browse movies and shows with existing NFO metadata and artwork
- play directly from an NFS share without transcoding
- resume playback and use embedded or external subtitles

## built with

- [odin](https://odin-lang.org/)
- [sdl3](https://www.libsdl.org/)
- [clay](https://github.com/nicbarker/clay)

## library setup

configure your NFS share on first launch in the app, or copy [the example config](app/config.example.json) and set `export_url` and `media_root`:

- Linux: `~/.config/xenon/config.json`
- Android TV: `/sdcard/Android/data/org.hyperpuncher.xenon/files/config.json`
- webOS: `/media/developer/xenon/config.json`

## development

### Linux

```sh
just build
just dev /path/to/media
just test
```

for the odroid, run `just build arm64 && just install odroid`. add `release`
as the second argument to both recipes to build and install the optimized artifact.

### Android TV

```sh
just setup-android
just build android release
just install android release
```

requires Gradle 9.9+, Java, and Android SDK command-line tools.

### webOS

```sh
just setup-webos
just build webos
just install webos
```

requires the webOS `ares` tools and a TV configured for developer mode to install.
