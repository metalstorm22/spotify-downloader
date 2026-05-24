# spotDL macOS

spotDL macOS is a native macOS app for downloading Spotify playlists, albums, tracks, and searches through the spotDL downloader.

This repository is forked from [spotDL/spotify-downloader](https://github.com/spotDL/spotify-downloader) and adds a SwiftUI macOS interface around the existing spotDL command-line workflow.

## Features

- Paste a Spotify URL or search query and download from the app.
- Choose the output folder, audio format, bitrate, and filename template.
- Skip existing files or overwrite them.
- View download status, progress, and logs.
- Install spotDL Python dependencies and FFmpeg from the app.

## Requirements

- macOS 13 or later
- Xcode
- Python environment supported by spotDL
- FFmpeg for audio processing

## Build

Open `SpotDLMac.xcodeproj` in Xcode and run the `SpotDLMac` scheme.

The app expects the spotDL project files to remain in this repository so it can run the downloader from the local project root.

## Attribution

The downloader engine and original project come from [spotDL/spotify-downloader](https://github.com/spotDL/spotify-downloader).

Users are responsible for how they use this software and for complying with applicable laws and platform terms.

## License

This project is licensed under the [MIT](LICENSE) License.
