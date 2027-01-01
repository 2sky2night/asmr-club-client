# ASMR Club Client

一个基于 Flutter 开发的轻量级本地音乐播放器，专注于提供简洁、清爽的音频播放体验。支持从 Bilibili 缓存视频中提取音频并建立播放列表。

## 产品使用说明书

| 首页（播放列表）                                             | 沉浸式播放器                                                 | 设置界面                                                     | 音频导入                                                     |
| ------------------------------------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------ |
| <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-25_22-49-15.png" alt="首页" style="zoom:33%;" /> | <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-22_22-04-57.png" alt="播放器" style="zoom:33%;" /> | <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-25_22-49-20.png" alt="设置" style="zoom:33%;" /> | <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-22_22-04-42.png" alt="扫描" style="zoom:33%;" /> |

## ✨ 主要功能

- **本地媒体扫描**：支持指定目录递归扫描，智能识别 Bilibili 缓存视频（`entry.json` + `audio.m4s`），深度限制为 2 层以优化性能；采用原生层批量处理与流式进度推送，实现实时可视化反馈。
- **隐私安全优先**：采用原生路径解析方案，严格限制扫描范围，杜绝全盘扫描风险；通过 `_normalizePath` 实现路径去重。
- **沉浸式播放**：支持底部迷你播放器与全屏沉浸式播放模式无缝切换，长标题自动跑马灯显示，音频时长智能格式化（HH:MM:SS）。
- **持久化存储**：使用 SQLite 数据库管理播放列表，支持断点续播、列表记忆及后台静默写入。
- **多格式支持**：完美支持 `.m4s` 和 `.mp3` 等主流音频格式，优先查找 `audio.m4s`，回退到 `.mp3`。
- **智能搜索**：集成 TypeAheadField 实现智能搜索建议，支持历史记录和音乐标题/作者匹配。
- **图片缓存**：使用 `cached_network_image` 优化封面加载体验，支持错误处理和占位图。
- **缓存管理**：独立的缓存管理页面，支持清理搜索历史和查看存储空间占用。
- **人性化交互**：退出应用二次确认防误触，滚动到顶部快捷按钮。
- **自动化构建**：集成 GitHub Actions，推送代码即可自动打包 APK。

## 🛠️ 技术栈

- **框架**: Flutter (Dart)
- **状态管理**: Provider
- **本地数据库**: sqflite
- **音频播放**: just_audio + audio_session
- **文件处理**: file_picker, permission_handler, path_provider
- **网络图片**: cached_network_image, flutter_cache_manager
- **智能搜索**: flutter_typeahead
- **原生交互**: MethodChannel & EventChannel (用于 Android 端路径解析、SAF 与“所有文件访问权限”适配及实时扫描进度推送)
- **其他工具**: url_launcher, flutter_markdown, package_info_plus, text_scroll

## 🚀 快速开始

### 环境要求
- Flutter SDK >= 3.11.5
- Dart SDK >= 3.11.5
- Android Studio / VS Code

### 安装依赖
```bash
flutter pub get
```

### 运行项目
```bash
flutter run
```

### 打包 APK
**Debug 版本（用于测试）：**
```bash
flutter build apk --debug
```

**Release 版本（正式发布）：**
```bash
flutter build apk --release
```

## 📂 项目结构

```
lib/
├── main.dart              # 应用入口（含退出确认逻辑）
├── models/                # 数据模型 (Music)
├── pages/                 # 页面组件
│   ├── home_page.dart     # 首页（播放列表+迷你播放器+搜索功能）
│   ├── scan_page.dart     # 媒体扫描页（三阶段状态：配置/实时列表/结果汇总）
│   ├── directory_picker_page.dart # 应用内目录浏览器（Android 11+ 访问受限目录）
│   ├── settings_page.dart # 设置页
│   ├── about_page.dart    # 关于页（动态版本显示）
│   └── cache_management_page.dart # 缓存管理页（搜索历史清理）
├── providers/             # 状态管理 (PlayerProvider)
├── services/              # 业务逻辑服务
│   ├── database_service.dart # SQLite 数据库操作
│   └── media_scanner.dart    # 媒体文件扫描逻辑（原生层优化+SAF 适配+流式通信）
└── widgets/               # 通用组件
    └── immersive_player.dart # 沉浸式播放器（跑马灯标题+动画过渡）
```

## 🔒 隐私与安全

本项目高度重视用户隐私：
1. **最小权限原则**：仅访问用户明确选择的文件夹及其子目录。Android 11 及以上访问 `Android/data` 下的 B 站缓存时，需要用户在系统设置中开启“所有文件访问权限”；应用仍只扫描用户在应用内选择的目录。
2. **路径校验**：通过原生层校验真实路径，防止模拟器环境下的路径欺骗导致的越权访问。
3. **本地化处理**：所有元数据解析和播放均在本地完成，不会自动上传任何用户数据。
4. **主动诊断日志**：设置页的“诊断日志”只保存运行日志到应用私有目录；只有用户主动导出或确认上传时，诊断包才会离开本机。日志写入前会脱敏路径、音频标题、作者、搜索词和 URL。

## 🩺 诊断日志

- **本地记录**：Dart 与 Kotlin 分别写入应用私有目录的 JSON Lines 日志，默认滚动保留最近 7 天且总量不超过约 10 MB。
- **导出排查**：设置 → 诊断日志 → 导出诊断日志，生成 ZIP 后通过系统分享面板发送给开发者，不需要网络。
- **主动上传**：用户填写可选问题描述并确认后，诊断包才会上传。离线或上传失败时保存在本机待上传队列，应用下次启动或回到前台时重试。
- **上传配置**：日志上传仅在 debug 构建中启用；release/profile 构建始终禁用，即使传入上传地址也不会发送。debug 构建需要提供上传地址：

```bash
flutter run --dart-define=DIAGNOSTIC_UPLOAD_URL=http://10.0.2.2:8787
```

真机调试时将地址替换为电脑局域网 IP；服务端可选配置 `UPLOAD_TOKEN`，客户端通过 `DIAGNOSTIC_UPLOAD_TOKEN` 传入。调试构建允许 HTTP。生产包暂时禁用日志上传功能。

配套 NestJS 服务位于同级目录 `../asmr-club-service`，提供诊断包上传、列表、下载、删除和管理页面。详细接口与启动方式见该目录的 `README.md`。

## 📋 版本管理规范

### 版本号格式
采用语义化版本控制（Semantic Versioning），格式为 **主版本号.次版本号.修订号+构建号**（`Major.Minor.Patch+Build`）。

- **主版本号 (Major)**：不兼容的 API 修改、重大功能重构或界面整体改版时递增。
- **次版本号 (Minor)**：新增向下兼容的功能或日常迭代优化时递增（如搜索功能、缓存管理）。
- **修订号 (Patch)**：仅修复向下兼容的 Bug 或微小调整时递增。
- **构建号 (Build)**：每次打包递增，用于 Android `versionCode` 和 iOS `CFBundleVersion`，用户不可见。

**示例：**
- `0.0.1+1` → `0.0.2+2` → `0.1.0+3` → `0.2.0+4` → `1.0.0+5`

**当前版本：** `0.2.0+4`（v0.2.0）

### 发布流程
1. **提交并推送代码**：
   ```bash
   git add .
   git commit -m "feat: your feature description"
   git push
   ```

2. **创建并推送 Git 标签**：
   ```bash
   git tag v0.4.0
   git push origin v0.4.0
   ```

3. **生成更新日志**：
   ```bash
   git-cliff -o CHANGELOG.md
   ```

4. **同步日志文件**：
   ```bash
   git add CHANGELOG.md
   git commit -m "chore: update changelog for v0.4.0"
   git push
   ```

## 🤝 贡献

欢迎提交 Issue 或 Pull Request！

## 📄 许可证

本项目遵循 MIT 许可证。

---
*Made with ❤️ by 2sky2night*
