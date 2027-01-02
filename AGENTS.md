# ASMR Club Client 开发指引

## 项目概览

ASMR Club Client 是一个 Flutter 本地音频播放器，核心场景是扫描用户选择的目录，识别 Bilibili 缓存中的 `entry.json` 与音频文件（优先 `audio.m4s`，兼容 `.mp3`），并将媒体元数据持久化到 SQLite 播放列表。

- 主要实现与原生适配集中在 Android；其他平台目录目前主要是 Flutter 脚手架。
- 隐私边界是只扫描用户明确选择的目录，不应扩大为全盘扫描。
- 项目以中文 UI 文案和中文注释为主。

## 常用命令

```bash
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --debug
flutter build apk --release
```

- `pubspec.yaml` 要求 Dart SDK `^3.11.5`，静态检查使用 `flutter_lints`（见 `analysis_options.yaml`）。
- CI 位于 `.github/workflows/ci.yml`：使用 Java 17 和 Flutter 3.41.9，在推送到 `main`、PR 或手动触发时运行发布工具测试、`flutter analyze`、`flutter test` 并构建 APK 产物。
- 发布位于 `.github/workflows/release.yml`：由 `v*` 标签触发，校验版本与更新日志、重新运行检查、使用正式签名构建 APK，并以草稿方式上传产物和校验文件后再公开 Release；`v*-beta.*` 标签会标记为预发布（prerelease）。
- 修改原生代码后，至少应验证 Android 真机或模拟器上的目录选择、扫描和播放流程。

## 架构地图

### 应用入口与导航

- `lib/main.dart`：初始化 `AudioService`（失败时回退到普通 `PlayerProvider`），通过 `MultiProvider` 注入 `PlayerProvider` 和 `ThemeProvider`。
- 路由：`/` 主导航、`/scan` 扫描页、`/about` 关于页、`/cache-management` 缓存管理页。
- 主导航包含“首页”“设置”两个底部 Tab；返回键由 `PopScope` 拦截，先关闭沉浸式播放器，再弹出退出确认。

### 数据与状态

- `lib/models/music.dart`：`Music` 模型字段为 `id`、`title`、`path`、`coverUrl`、`author`，负责 SQLite Map 与对象互转。
- `lib/services/database_service.dart`：单例 `DatabaseService`，数据库 `asmr_club.db` 当前版本为 2；`music` 表按 `path` 唯一去重，`search_history` 表保存搜索历史。
- 修改表结构时必须提升数据库版本并补充 `onUpgrade` 迁移，不要直接破坏已有安装的数据。
- `lib/providers/player_provider.dart`：`PlayerProvider` 同时继承 `BaseAudioHandler` 和 `ChangeNotifier`，负责播放列表、当前索引、播放模式、搜索、沉浸式状态，以及系统媒体通知栏的 `playbackState`/`mediaItem`。
- `lib/providers/theme_provider.dart`：主题模式保存在 `SharedPreferences` 的 `isDarkMode` 键中，默认浅色。
- `lib/pages/cache_management_page.dart`：清理图片缓存与搜索历史；`lib/pages/settings_page.dart` 提供主题等设置入口。

### 扫描链路

- `lib/pages/scan_page.dart` 订阅 `com.example.asmr_club_client/scan_progress` 的 `EventChannel` 展示实时发现的条目，并调用 `MediaScanner.scanBilibiliCache`。
- `lib/services/media_scanner.dart` 通过 `com.example.asmr_club_client/path_resolver` 的 `MethodChannel` 调用原生 `scanBilibiliCacheNative`，把返回结果转换为 `Music`，经数据库按路径去重后批量写入，并返回 `success`/`failed` 统计。
- `android/app/src/main/kotlin/com/example/asmr_club_client/MainActivity.kt` 实现原生扫描、SAF（`DocumentFile`）读取、`entry.json` 元数据解析和可播放 URI 解析：
  - 扫描从用户选择的根目录开始，跳过系统目录，并限制递归深度（当前代码为 `depth > 8` 时停止）。
  - 音频文件匹配 `.mp3` 和 `audio.m4s`；同一目录存在 `audio.m4s` 时优先使用它。
  - 标题、作者、封面来自 `entry.json` 的 `title`、`owner_name`、`cover`；缺失时使用文件名和“本地音乐”等默认值。
  - 扫描在后台线程执行，进度事件通过主线程推送到 Flutter；不要阻塞 Android 主线程。

### 播放链路

- `PlayerProvider.playAt` 先通过原生 `getPlayableUri` 获取 SAF `content://` URI，失败时才回退到本地文件路径，再交给 `just_audio` 播放。
- 播放、暂停、上一首/下一首、单曲循环、列表顺序、列表循环、搜索过滤和沉浸式切换都在 `PlayerProvider` 中维护，并通过 `notifyListeners()` 通知 UI。
- 原生通道名称、方法名和返回字段是 Dart 与 Kotlin 的接口契约，修改时需同步两端并保持向后兼容。

### 版本与发布

- 版本号以 `pubspec.yaml` 的 `version: Major.Minor.Patch+Build` 为准（当前为 `0.5.0+6`）；体验版为 `Major.Minor.Patch-beta.n+Build`。
- `CHANGELOG.md` 作为 Flutter asset 打包，由关于页通过 `rootBundle` 读取；提交信息遵循 Conventional Commits，日志格式由根目录 `cliff.toml` 配置。
- 发布使用仓库内的 `.agents/skills/asmr-club-release` skill：自动确定版本号、生成面向用户的 `CHANGELOG.md`、更新 `pubspec.yaml` 与中英文 README、等待 CI 后打标签并核验 GitHub Release。`0.x` 阶段不会自动升到 `1.0.0`，构建号每次递增。
- 版本号只通过 `tool/release_tools.py` 修改：`bump` 用于自动正式升版，`set-version` 用于明确正式目标，`prerelease x.y.z` 用于创建或递增体验版（`x.y.z-beta.n+build`），`promote x.y.z` 用于把体验版转为正式版；`verify` 与 `notes` 同时支持正式标签 `vX.Y.Z` 和预发布标签 `vX.Y.Z-beta.n`。不要手工编辑 `pubspec.yaml`、`README.md`、`README.en.md` 的版本文本。
- 体验版固定使用 `release/x.y.z` 分支，标签 `vx.y.z-beta.n`，Release 为预发布；转正时把该分支合并回 `main` 并用 `promote` 发布正式版 `vx.y.z`。
- Android 正式签名由 GitHub Secrets 提供：`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`；不得把密钥或密码写入仓库。

## 标准迭代流程（PR 优先）

- 改动任何文件、配置或实施方案前，先给出完整可行性计划；用户明确要求直接执行时也要先列出计划。
- 从最新 `main` 创建短分支（`feat/`、`fix/`、`docs/`、`chore/` 等前缀），小步提交，提交信息遵循 Conventional Commits，本地能运行的检查先运行。
- 推送分支并创建 PR，按 `.github/pull_request_template.md` 填写描述，等待 `Analyze and test` 与 `Build Android APK` 两个必需检查全部通过。
- CI 通过后无需再次询问用户，直接 squash 合并到 `main`、删除远程与本地分支并同步本地 `main`。
- 合并完成后，若改动包含用户可见变化，自动调用 `.agents/skills/asmr-club-release` skill 的“直接正式发布”流程（按规则自动选择 minor/patch，`0.x` 不自动升 `1.0.0`）；纯文档、测试、CI、重构、发布工具等内部改动不发布。
- 只有用户明确要求“体验版/预发布/beta”时才发布体验版；体验版转正同样由用户明确要求后执行。
- `main` 已启用分支保护（必须通过 PR、两项必需检查、管理员同样受限、禁止强推与删除），不要尝试直接推送 `main`。
- 本机没有 `gh` CLI：通过 `git credential fill` 在内存中取凭据并调用 GitHub REST API 创建/合并 PR，不要打印 token；`git push`/`git pull` 访问 GitHub 若因连接重置失败，临时指定系统代理端口（端口以当时实测为准，见项目踩坑笔记）。

## 开发约定

- 保持现有分层：页面在 `lib/pages/`，可复用组件在 `lib/widgets/`，业务服务在 `lib/services/`，状态在 `lib/providers/`，模型在 `lib/models/`。
- 状态管理优先沿用 `Provider` + `ChangeNotifier`；异步状态变化后调用 `notifyListeners()`，Widget 异步回调使用 `mounted` 保护，避免在 `dispose` 后 `setState`。
- 不要绕过用户目录边界；改动扫描逻辑时保留根目录校验、系统目录排除和路径去重，避免引入全盘扫描或重复条目。
- 改动数据库、原生通道或播放状态时，同步检查相关页面、服务与平台端调用，避免只改单侧。
- 遵循现有中文文案、注释和 `flutter_lints` 风格；非必要不新增依赖。

## 测试与已知现状

- 模型每次生成或修改代码后，提交前必须先在本机 Android 模拟器上完成一轮端到端自测，覆盖本次功能主流程及相关关键回归；`flutter analyze`、`flutter test` 和构建成功不能替代模拟器自测。若模拟器或运行环境不可用，必须明确说明阻塞原因和未验证项，不得声称已完成端到端自测。
- 当前 Dart 测试主要覆盖诊断日志，`tool/` 下另有发布工具测试；不要把“现有测试通过”当作完整功能验证。改动核心逻辑时，优先补充针对性的单元/Widget 测试，并在有 Flutter SDK 的环境中运行 `flutter analyze` 和 `flutter test`。
- `tool/test_release_tools.py` 覆盖正式版升版、体验版创建/递增、转正、标签校验与发布说明提取；改动 `tool/release_tools.py` 或 `.github/workflows/release.yml` 时必须保持其通过。
- 用户向 README（`README.md` / `README.en.md`）、开发者文档（`docs/DEVELOPMENT.md` / `docs/DEVELOPMENT.en.md`）和旧版项目说明可能滞后于源码（例如扫描深度、路径去重实现、版本号等）；发生冲突时以当前代码和 `pubspec.yaml` 为准，并顺手修正相关文档。
- 当前工作区没有 `flutter`/`dart` 命令时，可先完成静态检查和代码审查，但不要声称已运行构建或测试。
