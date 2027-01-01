# LocalMediaPlayer

**A local media library and player for iOS: videos and photos mixed in albums, cinema-style playback, fully offline. Objective-C + UIKit, powered by MobileVLCKit, for iOS 16.0 and later.**

[简体中文](README.md) | English

[![License](https://img.shields.io/badge/License-AGPL--3.0-blue?style=flat-square)](LICENSE) [![Release](https://img.shields.io/badge/Release-v1.5.3-brightgreen?style=flat-square)](https://github.com/XuQue-GH/LocalMediaPlayer/releases/tag/v1.5.3) [![Platform](https://img.shields.io/badge/Platform-iOS%2016%2B-lightgrey?style=flat-square)](https://github.com/XuQue-GH/LocalMediaPlayer/releases) [![Language](https://img.shields.io/badge/Language-Objective--C-orange?style=flat-square)](https://github.com/XuQue-GH/LocalMediaPlayer)

## Download

Grab the unsigned IPA from [Releases](https://github.com/XuQue-GH/LocalMediaPlayer/releases/tag/v1.5.3) and install it with TrollStore. Requires iOS 16.0 or later.

## Preview

<p align="center">
  <img src="docs/album.png" width="240" alt="Album home (mockup)">
  <img src="docs/player.png" width="240" alt="Player (mockup)">
</p>

<p align="center">Code-drawn interface mockups, not real screenshots.</p>

## Features

- **Albums**: videos and photos mixed in the same album, two-column 1:1 cover grid, custom covers (pick a photo or a video frame), scroll prefetching thumbnails
- **Import**: from Photos (PHPicker, no full-library permission needed) or Files; MKV / WebM / AVI / MP4 / MOV and JPG / PNG / HEIC
- **Cinema playback**: no title on screen, large central controls, progress bar only at the bottom; speed, loop, orientation, auto-next and fit mode live in the top-right menu
- **Blurred letterbox**: the black bars show a blurred background that follows the picture frame by frame
- **Gestures always on**: double-tap left/right to skip 5s, long-press for 2x, drag to scrub with thumbnail preview
- **Offline by design**: no requests, no uploads, no analytics or crash SDKs; AirPlay casting for MP4/MOV via the system route picker
- **Diagnostics**: local-only logs you can copy or export when something goes wrong

## Build

Cross-compiled on Linux with `build.sh`. Dependencies: iPhoneOS16.5.sdk, clang + ld64.lld, `MobileVLCKit.framework` 3.3.16.3.

```bash
VLC_FRAMEWORK=/opt/vlc/MobileVLCKit.framework SDK=/path/to/iPhoneOS16.5.sdk bash build.sh
```

Outputs `LocalMediaPlayer-1.5.3.ipa` (unsigned), ready for TrollStore.

## Contributing

Issues and PRs are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). The Chinese README has the full feature list and changelog.

## Acknowledgements

- [MobileVLCKit](https://code.videolan.org/videolan/VLCKit) — playback engine

## License

Open source under [AGPL-3.0](LICENSE).
