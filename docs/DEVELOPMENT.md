# ASMR Club Client 开发者文档

**简体中文** | [English](DEVELOPMENT.en.md)　·　[用户文档](../README.md) | [User Guide (English)](../README.en.md)

本文面向参与开发、测试与发布维护的贡献者。产品功能与使用说明见[用户文档](../README.md)；面向 AI 协作者的项目约定见 [AGENTS.md](../AGENTS.md)。

## 项目概览

ASMR Club Client 是一个 Flutter 本地音频播放器。核心场景是扫描用户选择的目录，识别 Bilibili 缓存中的 `entry.json` 与音频文件（优先 `audio.m4s`，兼容 `.mp3`），并将媒体元数据持久化到 SQLite 播放列表。

- 主要实现与原生适配集中在 Android，其他平台目录目前主要是 Flutter 脚手架。
- 隐私边界是只扫描用户明确选择的目录，不应扩大为全盘扫描。
- 项目以中文 UI 文案和中文注释为主。

## 技术栈

- **框架**：Flutter（Dart）
- **状态管理**：Provider
- **本地数据库**：sqflite
- **音频播放**：just_audio、audio_session、audio_service
- **文件与权限**：file_picker、permission_handler、path_provider
- **网络图片与缓存**：cached_network_image、flutter_cache_manager
- **搜索**：flutter_typeahead
- **原生交互**：MethodChannel 与 EventChannel（Android 端路径解析、SAF 目录授权、扫描进度推送）
- **其他**：url_launcher、flutter_markdown、package_info_plus、text_scroll、shared_preferences、share_plus、archive、crypto、flutter_spinkit

## 环境要求与快速开始

- Flutter SDK：3.11.5 及以上（CI 使用 Flutter 3.41.9）
- Dart SDK：`^3.11.5`（见 `pubspec.yaml`）
- Android 构建使用 Java 17
- 静态检查使用 `flutter_lints`（见 `analysis_options.yaml`）

```bash
flutter pub get
flutter run
flutter analyze
flutter test
flutter build apk --debug
flutter build apk --release
python -m unittest discover -s tool -p "test_*.py" -v
```

修改原生代码后，至少应在 Android 真机或模拟器上验证目录选择、扫描与播放流程。

Windows 本机 Android 集成测试使用独立测试包：

    .\tool\run_maestro.ps1 -Device emulator-5554

脚本在应用私有目录生成静音测试文件，通过扫描服务导入，并运行歌单和播放相关用例；测试包与正式应用数据隔离，不接入 CI。设备选择、依赖、报告和未覆盖的系统目录授权等内容见[测试说明](../test/maestro/README.md)。

## 项目结构

```text
lib/
├── main.dart                       # 应用入口与 Provider 注入
├── models/
│   └── music.dart                  # Music 模型与 SQLite 映射
├── pages/
│   ├── home_page.dart              # 首页（播放列表、迷你播放器、搜索）
│   ├── scan_page.dart              # 媒体扫描页
│   ├── settings_page.dart          # 设置页
│   ├── about_page.dart             # 关于页
│   ├── cache_management_page.dart  # 缓存管理页
│   └── diagnostic_page.dart        # 诊断日志页
├── providers/
│   ├── player_provider.dart        # 播放状态与系统媒体控制
│   └── theme_provider.dart         # 主题状态
├── services/
│   ├── database_service.dart       # SQLite 数据库
│   ├── media_scanner.dart          # Dart 侧扫描与去重写入
│   └── diagnostics/                # 诊断日志服务
└── widgets/
    └── immersive_player.dart       # 沉浸式播放器

android/app/src/main/kotlin/com/example/asmr_club_client/
├── MainActivity.kt                 # 原生扫描、SAF 读取与通道实现
└── DiagnosticLogger.kt             # 原生诊断日志
```

## 架构地图

### 应用入口与导航

- `lib/main.dart`：初始化 `AudioService`（失败时回退到普通 `PlayerProvider`），通过 `MultiProvider` 注入 `PlayerProvider` 和 `ThemeProvider`。
- 路由：`/` 主导航、`/scan` 扫描页、`/about` 关于页、`/cache-management` 缓存管理页。
- 主导航包含“首页”“设置”两个底部 Tab；返回键由 `PopScope` 拦截，先关闭沉浸式播放器，再弹出退出确认。

### 数据与状态

- `lib/models/music.dart`：`Music` 模型字段为 `id`、`title`、`path`、`coverUrl`、`author`，负责 SQLite Map 与对象互转。
- `lib/services/database_service.dart`：单例 `DatabaseService`，数据库 `asmr_club.db` 当前版本为 3；`music` 表按 `path` 唯一去重，`playlists` 与 `playlist_music` 保存歌单及关联，`search_history` 保存搜索历史。升级时将已有歌曲加入文件扫描歌单；修改表结构时必须提升版本并补充 `onUpgrade` 迁移。
- `lib/providers/player_provider.dart`：`PlayerProvider` 同时继承 `BaseAudioHandler` 和 `ChangeNotifier`，分别维护浏览歌单与播放队列，并负责当前索引、播放模式、搜索、沉浸式状态及系统媒体通知。
- `lib/providers/theme_provider.dart`：主题模式保存在 `SharedPreferences` 的 `isDarkMode` 键中，默认浅色。

### 扫描链路

- `lib/pages/scan_page.dart` 订阅 `com.example.asmr_club_client/scan_progress` 的 `EventChannel` 展示实时发现的条目，并调用 `MediaScanner.scanBilibiliCache`。
- `lib/services/media_scanner.dart` 通过 `com.example.asmr_club_client/path_resolver` 的 `MethodChannel` 调用原生 `scanBilibiliCacheNative`，把返回结果转换为 `Music`，经数据库按路径去重后批量写入，并返回 `success`/`failed` 统计。
- `android/app/src/main/kotlin/com/example/asmr_club_client/MainActivity.kt` 实现原生扫描、SAF（`DocumentFile`）读取、`entry.json` 元数据解析和可播放 URI 解析：
  - 扫描从用户选择的根目录开始，跳过系统目录，并限制递归深度（`depth > 8` 时停止）。
  - 音频文件匹配 `.mp3` 和 `audio.m4s`；同一目录存在 `audio.m4s` 时优先使用它。
  - 标题、作者、封面来自 `entry.json` 的 `title`、`owner_name`、`cover`；缺失时使用文件名和“本地音乐”等默认值。
  - 扫描在后台线程执行，进度事件通过主线程推送到 Flutter，不应阻塞 Android 主线程。

### 播放链路

- `PlayerProvider.playAt` 先通过原生 `getPlayableUri` 获取 SAF `content://` URI，失败时才回退到本地文件路径，再交给 `just_audio` 播放。
- 播放、暂停、上一首/下一首、单曲循环、列表顺序、列表循环、搜索过滤和沉浸式切换都在 `PlayerProvider` 中维护，并通过 `notifyListeners()` 通知 UI。
- 原生通道名称、方法名和返回字段是 Dart 与 Kotlin 的接口契约，修改时需同步两端并保持向后兼容。

## 开发约定

- 保持现有分层：页面在 `lib/pages/`，可复用组件在 `lib/widgets/`，业务服务在 `lib/services/`，状态在 `lib/providers/`，模型在 `lib/models/`。
- 状态管理优先沿用 `Provider` + `ChangeNotifier`；异步状态变化后调用 `notifyListeners()`，Widget 异步回调使用 `mounted` 保护，避免在 `dispose` 后 `setState`。
- 不要绕过用户目录边界；改动扫描逻辑时保留根目录校验、系统目录排除和路径去重，避免引入全盘扫描或重复条目。
- 改动数据库、原生通道或播放状态时，同步检查相关页面、服务与平台端调用，避免只改单侧。
- 遵循现有中文文案、注释和 `flutter_lints` 风格；非必要不新增依赖。

## 版本号与发布

- 版本号以 `pubspec.yaml` 的 `version: Major.Minor.Patch+Build` 为准；版本号只通过 `tool/release_tools.py` 修改，不手工编辑 `pubspec.yaml`、`README.md` 或 `README.en.md` 的版本文本。
- `tool/release_tools.py` 会同步 `pubspec.yaml`、`README.md`、`README.en.md` 的版本声明，并校验版本号与 `CHANGELOG.md` 一致。
- `CHANGELOG.md` 作为 Flutter asset 打包，由关于页通过 `rootBundle` 读取；提交信息遵循 Conventional Commits，日志格式由根目录 `cliff.toml` 配置。
- 发布使用仓库内的 `.agents/skills/asmr-club-release/SKILL.md` skill：自动确定版本号、生成面向用户的 `CHANGELOG.md`、更新版本文件、等待 CI 后打 `vX.Y.Z` 标签并核验 GitHub Release。
- `0.x` 阶段不会自动升到 `1.0.0`；新功能或明显行为增强升次版本号，仅修复问题升修订号；每次发布递增构建号，体验版使用 `x.y.z-beta.n` 与 `release/x.y.z` 分支。
- 发布提交只暂存 `pubspec.yaml`、`README.md`、`README.en.md` 和 `CHANGELOG.md`。
- Android 正式签名由 GitHub Secrets 提供，不得把密钥或密码写入仓库。

## CI 与测试

- `.github/workflows/ci.yml`：使用 Java 17 与 Flutter 3.41.9，在向 `main` 推送、向 `main` 提交 PR 或手动触发时运行发布工具测试、`flutter analyze --no-fatal-infos`、`flutter test`，随后构建 release APK 并上传七天有效的 CI 产物。
- `.github/workflows/release.yml`：由 `v*` 标签触发，校验发布元数据与更新日志、重新运行检查、使用正式签名构建 APK，并以草稿方式上传产物与 SHA-256 文件后再公开 Release。
- 当前 Dart 测试主要覆盖诊断日志，`tool/test_release_tools.py` 覆盖发布工具；改动核心逻辑时优先补充针对性的单元/Widget 测试，并在有 Flutter SDK 的环境中运行 `flutter analyze` 和 `flutter test`。
- 当前工作区没有 `flutter`/`dart` 命令时，可先完成静态检查和代码审查，但不要声称已运行构建或测试。

## 贡献与许可证

欢迎提交 Issue 或 Pull Request。提交前请确保相关检查通过，并保持改动范围聚焦。

本项目遵循 MIT 许可证。
