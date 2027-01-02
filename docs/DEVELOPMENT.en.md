# ASMR Club Client Developer Guide

[简体中文](DEVELOPMENT.md) | **English**　·　[User Guide](../README.en.md) | [用户文档](../README.md)

This guide is for contributors working on development, testing, and release maintenance. For product features and usage, see the [User Guide](../README.en.md); for project conventions aimed at AI collaborators, see [AGENTS.md](../AGENTS.md).

## Overview

ASMR Club Client is a Flutter local audio player. Its core flow scans a directory chosen by the user, recognizes `entry.json` and audio files in Bilibili caches (preferring `audio.m4s`, with `.mp3` as a fallback), and persists media metadata to a SQLite playlist.

- The main implementation and native adapters target Android; other platform folders are mostly Flutter scaffolding.
- Privacy boundary: only the directory explicitly chosen by the user is scanned, and it must never expand into a full-disk scan.
- UI text and comments are primarily in Chinese.

## Tech Stack

- **Framework**: Flutter (Dart)
- **State management**: Provider
- **Local database**: sqflite
- **Audio playback**: just_audio, audio_session, audio_service
- **Files and permissions**: file_picker, permission_handler, path_provider
- **Network images and caching**: cached_network_image, flutter_cache_manager
- **Search**: flutter_typeahead
- **Native integration**: MethodChannel and EventChannel (path resolution, SAF directory authorization, and scan progress on Android)
- **Other**: url_launcher, flutter_markdown, package_info_plus, text_scroll, shared_preferences, share_plus, archive, crypto, flutter_spinkit

## Requirements and Quick Start

- Flutter SDK: 3.11.5 or later (CI uses Flutter 3.41.9)
- Dart SDK: `^3.11.5` (see `pubspec.yaml`)
- Java 17 for Android builds
- Static analysis uses `flutter_lints` (see `analysis_options.yaml`)

```bash
flutter pub get
flutter run
flutter analyze
flutter test
flutter build apk --debug
flutter build apk --release
python -m unittest discover -s tool -p "test_*.py" -v
```

After changing native code, verify directory selection, scanning, and playback on an Android device or emulator.

On Windows, run the isolated local Android integration suite with the PowerShell command below. It generates silent test audio in app-private storage and uses a separate application ID, without changing the installed app's data. See [test instructions](../test/maestro/README.md) for dependencies, reports and limitations, including the system directory picker. The suite is not integrated into CI.

    .\tool\run_maestro.ps1 -Device emulator-5554

## Project Structure

```text
lib/
├── main.dart                       # App entry and Provider setup
├── models/
│   └── music.dart                  # Music model and SQLite mapping
├── pages/
│   ├── home_page.dart              # Home (playlist, mini player, search)
│   ├── scan_page.dart              # Media scan page
│   ├── settings_page.dart          # Settings page
│   ├── about_page.dart             # About page
│   ├── cache_management_page.dart  # Cache management page
│   └── diagnostic_page.dart        # Diagnostic logs page
├── providers/
│   ├── player_provider.dart        # Playback state and system media controls
│   └── theme_provider.dart         # Theme state
├── services/
│   ├── database_service.dart       # SQLite database
│   ├── media_scanner.dart          # Dart-side scanning and deduplicated writes
│   └── diagnostics/                # Diagnostic logging services
└── widgets/
    └── immersive_player.dart       # Immersive player

android/app/src/main/kotlin/com/example/asmr_club_client/
├── MainActivity.kt                 # Native scan, SAF access, and channel handlers
└── DiagnosticLogger.kt             # Native diagnostic logging
```

## Architecture

### App Entry and Navigation

- `lib/main.dart`: initializes `AudioService` (falling back to a regular `PlayerProvider` on failure) and injects `PlayerProvider` and `ThemeProvider` through `MultiProvider`.
- Routes: `/` main navigation, `/scan` scan page, `/about` about page, `/cache-management` cache management page.
- The main navigation has two bottom tabs, **Home** and **Settings**. The back button is intercepted by `PopScope`: it first closes the immersive player, then shows the exit confirmation.

### Data and State

- `lib/models/music.dart`: the `Music` model has `id`, `title`, `path`, `coverUrl`, and `author`, and converts between SQLite maps and objects.
- `lib/services/database_service.dart`: singleton `DatabaseService`; database `asmr_club.db` is currently at version 3. The `music` table deduplicates by `path`, `playlists` and `playlist_music` store playlists and membership, and `search_history` stores search history. The upgrade adds existing tracks to the scan playlist; schema changes require an `onUpgrade` migration.
- `lib/providers/player_provider.dart`: `PlayerProvider` extends both `BaseAudioHandler` and `ChangeNotifier`, maintaining separate browsed and playback playlists, the current index, playback mode, search, immersive state, and system notification.
- `lib/providers/theme_provider.dart`: the theme mode is stored in `SharedPreferences` under `isDarkMode`, defaulting to light mode.

### Scan Flow

- `lib/pages/scan_page.dart` subscribes to the `com.example.asmr_club_client/scan_progress` `EventChannel` to show discovered items in real time, and calls `MediaScanner.scanBilibiliCache`.
- `lib/services/media_scanner.dart` calls the native `scanBilibiliCacheNative` through the `com.example.asmr_club_client/path_resolver` `MethodChannel`, converts results into `Music`, deduplicates by path through the database, writes them in batches, and returns `success`/`failed` counts.
- `android/app/src/main/kotlin/com/example/asmr_club_client/MainActivity.kt` implements native scanning, SAF (`DocumentFile`) access, `entry.json` metadata parsing, and playable URI resolution:
  - Scanning starts at the user-selected root directory, skips system directories, and limits recursion depth (`depth > 8` stops).
  - Audio matching covers `.mp3` and `audio.m4s`; `audio.m4s` wins when both exist in the same directory.
  - Title, author, and cover come from `title`, `owner_name`, and `cover` in `entry.json`, falling back to the file name and defaults such as “本地音乐”.
  - Scanning runs on a background thread, and progress events are delivered to Flutter on the main thread; never block the Android main thread.

### Playback Flow

- `PlayerProvider.playAt` first obtains a SAF `content://` URI through the native `getPlayableUri` call, falls back to the local file path only on failure, and hands it to `just_audio`.
- Playback, pause, previous/next, single-track loop, list order, list loop, search filtering, and immersive toggling are all maintained in `PlayerProvider`, which notifies the UI through `notifyListeners()`.
- Native channel names, method names, and return fields are a contract between Dart and Kotlin; change both sides together and keep them backward compatible.

## Development Conventions

- Keep the existing layering: pages in `lib/pages/`, reusable widgets in `lib/widgets/`, business services in `lib/services/`, state in `lib/providers/`, models in `lib/models/`.
- Prefer `Provider` + `ChangeNotifier` for state management. Call `notifyListeners()` after async state changes, and guard async widget callbacks with `mounted` to avoid calling `setState` after `dispose`.
- Never bypass the user directory boundary. Scan changes must retain root validation, system directory exclusion, and path deduplication to avoid full-disk scans or duplicates.
- When changing the database, native channels, or playback state, check the related pages, services, and platform code together so both sides stay aligned.
- Follow the existing Chinese copy, comments, and `flutter_lints` style; avoid adding dependencies unless necessary.

## Versioning and Release

- The version comes from `version: Major.Minor.Patch+Build` in `pubspec.yaml`. Change versions only through `tool/release_tools.py`; do not hand-edit version text in `pubspec.yaml`, `README.md`, or `README.en.md`.
- `tool/release_tools.py` updates the version declarations in `pubspec.yaml`, `README.md`, and `README.en.md`, and verifies the version matches `CHANGELOG.md`.
- `CHANGELOG.md` is bundled as a Flutter asset and read by the About page through `rootBundle`. Commit messages follow Conventional Commits, and the changelog format is configured in `cliff.toml`.
- Releases use the repository skill at `.agents/skills/asmr-club-release/SKILL.md`: it determines the version, writes user-facing `CHANGELOG.md` entries, updates version files, waits for CI, pushes the `vX.Y.Z` tag, and verifies the GitHub Release.
- The `0.x` stage never bumps automatically to `1.0.0`; new features or clear behavior improvements bump the minor version, while fixes bump the patch version. Every release increments the build number, and beta releases use `x.y.z-beta.n` on `release/x.y.z` branches.
- Release commits stage only `pubspec.yaml`, `README.md`, `README.en.md`, and `CHANGELOG.md`.
- Android release signing is provided through GitHub Secrets. Never write keys or passwords into the repository.

## CI and Testing

- `.github/workflows/ci.yml`: uses Java 17 and Flutter 3.41.9 on pushes to `main`, pull requests targeting `main`, and manual runs. It runs the release tooling tests, `flutter analyze --no-fatal-infos`, and `flutter test`, then builds a release APK and uploads it as a CI artifact kept for seven days.
- `.github/workflows/release.yml`: triggered by `v*` tags. It verifies release metadata and the changelog, reruns the checks, builds a signed APK with the release key, uploads the APK and SHA-256 file as a draft release, then publishes it.
- Dart tests currently focus on diagnostic logging, while `tool/test_release_tools.py` covers the release tooling. When changing core logic, prefer adding focused unit or widget tests and run `flutter analyze` and `flutter test` in an environment with the Flutter SDK.
- If the current workspace has no `flutter`/`dart` command, do static checks and code review instead, but never claim that builds or tests were run.

## Contributing and License

Issues and Pull Requests are welcome. Before submitting, make sure the relevant checks pass and keep the change focused.

This project is licensed under the MIT License.
