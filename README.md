# ASMR Club Client

一个基于 Flutter 开发的轻量级本地音乐播放器，专注于提供简洁、清爽的音频播放体验。支持从 Bilibili 缓存视频中提取音频并建立播放列表。

## 产品使用说明书

| 首页（播放列表）                                             | 沉浸式播放器                                                 | 设置界面                                                     | 音频导入                                                     |
| ------------------------------------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------ |
| <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-25_22-49-15.png" alt="首页" style="zoom:33%;" /> | <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-22_22-04-57.png" alt="播放器" style="zoom:33%;" /> | <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-25_22-49-20.png" alt="设置" style="zoom:33%;" /> | <img src="https://raw.githubusercontent.com/2sky2night/asmr-club-client/main/docs/screenshots/Snipaste_2026-04-22_22-04-42.png" alt="扫描" style="zoom:33%;" /> |

## ✨ 主要功能

- **本地媒体扫描**：支持在用户选择的目录内递归扫描，自动识别 Bilibili 缓存中的音频与元数据，并实时显示发现进度；扫描范围不会超出所选目录。
- **隐私安全优先**：只处理用户授权目录中的内容，严格限制扫描范围，避免全盘扫描和重复条目。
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
- **原生交互**: MethodChannel & EventChannel (用于 Android 端路径解析、SAF 目录授权及实时扫描进度推送)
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
1. **最小权限原则**：仅访问用户明确选择的文件夹及其子目录。Android 11 及以上通过系统文件夹选择器授权，直接读取用户选择的缓存目录，不复制缓存文件，也不申请“所有文件访问权限”；较旧 Android 版本通过系统存储权限读取用户选择的目录。
2. **目录范围保护**：只处理已授权目录中的内容，并校验目录范围，避免访问未授权位置。
3. **本地化处理**：所有元数据解析和播放均在本地完成，不会自动上传任何用户数据。
4. **主动诊断日志**：设置页的“诊断日志”只保存运行日志到应用私有目录；只有用户主动导出或确认上传时，诊断包才会离开本机。日志写入前会脱敏路径、音频标题、作者、搜索词和 URL。

## 🩺 诊断日志

- **本地记录**：诊断日志只保存在应用私有目录中，应用会自动清理较早或占用空间过大的日志。
- **导出排查**：在“设置 → 诊断日志”中可以导出诊断包，并通过系统分享面板发送给开发者，不需要联网。
- **主动提交**：在支持在线提交的版本中，只有用户填写问题描述并确认后，应用才会尝试提交诊断包；离线或提交失败时，会在之后自动重试。
- **发布版本**：当前正式版本仅支持导出诊断日志，不会在线提交。无论使用哪种方式，日志都不会自动离开设备。

## 📋 版本管理规范

### 版本号格式
采用语义化版本控制（Semantic Versioning），格式为 **主版本号.次版本号.修订号+构建号**（`Major.Minor.Patch+Build`）。

- **主版本号 (Major)**：不兼容的 API 修改、重大功能重构或界面整体改版时递增。
- **次版本号 (Minor)**：新增向下兼容的功能或日常迭代优化时递增（如搜索功能、缓存管理）。
- **修订号 (Patch)**：仅修复向下兼容的 Bug 或微小调整时递增。
- **构建号 (Build)**：每次打包递增，用于 Android `versionCode` 和 iOS `CFBundleVersion`，用户不可见。

**示例：**
- `0.0.1+1` → `0.0.2+2` → `0.1.0+3` → `0.2.0+4` → `1.0.0+5`

**当前版本：** `0.4.0+5`（v0.4.0）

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
