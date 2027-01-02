# ASMR Club Client

[简体中文](README.md) | **English**　·　**User Guide** | [Developer Docs](docs/DEVELOPMENT.en.md)

A lightweight local audio player built with Flutter, focused on a clean and distraction-free listening experience. It recognizes audio and metadata in Bilibili caches you select and builds a local playlist.

## Screenshots

| Home (Playlist) | Immersive Player | Settings | Audio Import |
| --- | --- | --- | --- |
| <img src="docs/screenshots/首页.jpg" width="180" alt="Home"> | <img src="docs/screenshots/播放器.jpg" width="180" alt="Player"> | <img src="docs/screenshots/设置.jpg" width="180" alt="Settings"> | <img src="docs/screenshots/扫描.jpg" width="180" alt="Scan"> |

## ✨ Features

- **Local media scanning**: Recursively scans only the directory you choose, recognizes audio files and metadata in Bilibili caches, and shows discovery progress in real time.
- **Privacy first**: Only processes content inside directories you have authorized, with strict scope checks that avoid full-disk scans and duplicate entries.
- **Immersive playback**: Seamlessly switch between the bottom mini player and full-screen immersive mode, with marquee titles for long names and smart duration formatting (HH:MM:SS).
- **My playlists**: Create and delete custom playlists and add the current track from the full-screen player. Browsing another playlist does not interrupt playback. Scanned tracks are kept in the protected scan playlist.
- **Persistent storage**: Manages playlists with a SQLite database and supports resuming playback, remembering the list, and silent background writes.
- **Multiple formats**: Supports `.m4s` and `.mp3` audio, preferring `audio.m4s` in the same directory and falling back to `.mp3`.
- **Smart search**: Provides search suggestions, search history, and matching by title or author.
- **Image caching**: Uses `cached_network_image` to improve cover loading, with error handling and placeholders.
- **Cache management**: A dedicated page for clearing search history and checking storage usage.
- **Thoughtful interactions**: A confirmation dialog prevents accidental exits, and a quick button scrolls back to the top.

## 📥 Download & Installation

- Download the latest stable APK from [GitHub Releases](https://github.com/2sky2night/asmr-club-client/releases/latest).
- The app currently targets Android; release APKs are signed with a dedicated key, and each release also includes a SHA-256 checksum file.
- If Android prompts you during installation, allow installing apps from that source through the standard system flow.

## 🚀 Getting Started

1. Open the app, go to the **Scan** page, and choose your Bilibili cache directory (the directory containing `entry.json` and audio files).
2. Wait for the scan to finish. Discovered audio is deduplicated by path and added to the scan playlist.
3. Open the playlist list from the side menu, or add the current track to a custom playlist from the full-screen player.
4. Tap an item to play. You can switch to immersive mode in the player, change the theme, and view diagnostic logs in **Settings**.

## 🔒 Privacy & Security

We take user privacy seriously:

1. **Least privilege**: The app only accesses folders you explicitly choose and their subdirectories. On Android 11 and later, access is granted through the system folder picker, reading the chosen cache directory directly without copying files or requesting “All files access”; older Android versions read the chosen directory with storage permission.
2. **Scope protection**: Only content inside authorized directories is processed, and directory boundaries are validated to prevent access to unauthorized locations.
3. **Local processing**: All metadata parsing and playback happen locally on your device. No user data is uploaded automatically.
4. **Diagnostic logs on your terms**: Logs are stored only in the app's private directory. A diagnostic package leaves the device only when you explicitly export it or confirm an upload. Before writing, paths, audio titles, authors, search terms, and URLs are redacted.

## 🩺 Diagnostic Logs

- **Local recording**: Diagnostic logs stay in the app's private directory, and old or oversized logs are cleaned up automatically.
- **Export for troubleshooting**: Go to **Settings → Diagnostic Logs** to export a diagnostic package and share it with the developer through the system share sheet. No network connection is required.
- **Optional in-app submission**: In versions that support online submission, a diagnostic package is submitted only after you enter a description and confirm. Offline or failed submissions are retried automatically later.
- **Release builds**: Current stable releases only support exporting diagnostic logs and never submit them online. Either way, logs never leave your device automatically.

## 🤝 Feedback & Contributing

Feel free to report issues or suggest ideas through [GitHub Issues](https://github.com/2sky2night/asmr-club-client/issues), or submit a Pull Request. For development, testing, and release work, see the [Developer Docs](docs/DEVELOPMENT.en.md).

## 📋 Version & Changelog

**Current version:** `0.5.0+6` (v0.5.0)

See [CHANGELOG.md](CHANGELOG.md) for the full changelog.

## 📄 License

This project is licensed under the MIT License.

---

*Made with ❤️ by 2sky2night*
