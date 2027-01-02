## [0.6.0] - 2027-01-02

### ✨ 新功能

- 新增自定义歌单：可创建和删除歌单，并在全屏播放器中把当前歌曲收藏到指定歌单；浏览不同歌单不会中断当前播放，扫描到的歌曲仍保存在“文件扫描歌单”中。
- 新增定时关闭：可按小时和分钟设置倒计时，到期后自动暂停播放；侧边菜单可查看剩余时间并取消，全屏播放时也能显示和操作定时关闭。
- 新增播放状态恢复：重新打开应用后可恢复上次播放的歌单、歌曲和播放进度，切换歌单或退出应用时自动保存状态。

### 🐛 问题修复

- 修复定时关闭弹窗在部分情况下卡死的问题。

## [0.5.0] - 2027-01-01

### ✨ 新功能

- 新增诊断日志导出功能，可将脱敏后的诊断包通过系统分享发送给开发者，方便排查播放和扫描问题。
- Android 11 及以上支持通过系统文件夹选择器直接读取 Bilibili 缓存目录，无需复制缓存文件，也无需申请“所有文件访问权限”。

### ⚡ 体验优化

- 优化 Android 缓存目录的授权与扫描流程，只访问用户明确选择的目录。

## [0.4.0] - 2026-05-02

### 🚀 Features

- *(scan)* 重构扫描页面UI并实现实时进度反馈
- *(version)* 更新版本号到0.4.0

### 🚜 Refactor

- *(home)* 移除首页刷新按钮

### 📚 Documentation

- *(release)* 添加版本发布说明模板
- *(docs)* 更新需求说明书文档版本信息和V0.4.0功能说明
- 更新说明文档

### ⚡ Performance

- *(scanner)* 优化媒体扫描性能
- *(path_resolver)* 优化 SAF 文件读取性能

### 🎨 Styling

- 清除无用注释
## [0.3.0] - 2026-04-25

### 🚀 Features

- *(player)* 集成系统媒体控制和深色模式
- *(scan)* 添加加载动画提升用户体验
- *(core)* 更新应用版本到 0.3.0

### 🐛 Bug Fixes

- *(player)* 修复沉浸式模式下滚动到顶部按钮显示问题

### 🚜 Refactor

- *(docs)* 更新 Flutter 代码审查技能文档
- *(scanner)* 优化媒体扫描功能实现后台隔离处理

### 📚 Documentation

- *(skill)* 更新 ASMR 发布准备技能文档
- 更新 README 文档
- 需求 plan 文档
- *(readme)* 更新首页和设置界面截图

### ⚙️ Miscellaneous Tasks

- Bump version to v0.3.0
## [0.2.0] - 2026-04-24

### 🚀 Features

- *(home)* 实现图片缓存和播放列表搜索功能
- *(home)* 使用TypeAheadField替换搜索框实现智能搜索建议
- *(home)* 添加搜索建议功能支持历史记录和音乐匹配

### 🐛 Bug Fixes

- *(home)* 解决搜索功能和空状态显示问题
- *(home)* 修复搜索框交互逻辑

### 🚜 Refactor

- *(cache)* 将搜索历史管理功能从设置页面移至缓存管理页面
- *(home)* 优化滚动到顶部按钮显示逻辑

### 📚 Documentation

- *(skills)* 添加 ASMR 发布准备技能文档
- *(skills)* 添加 Flutter 代码评审技能文档
- *(skill)* 更新 Flutter 代码审查技能文档

### ⚙️ Miscellaneous Tasks

- Bump version to v0.0.3 and fix network permission & image placeholder
- Bump version to v0.2.0
## [0.0.3] - 2026-04-22

### 🚀 Features

- *(android)* 添加网络权限以支持应用联网功能
- *(home)* 添加音乐封面图片错误处理和占位图功能

### 📚 Documentation

- *(readme)* 添加版本管理规范文档

### ⚙️ Miscellaneous Tasks

- *(project)* 更新项目版本到0.0.2并完善变更日志
## [0.0.2] - 2026-04-22

### 🚀 Features

- *(media_scanner)* 优化媒体扫描逻辑支持音频文件元数据关联
- *(scanner)* 实现原生层媒体文件扫描功能
- *(player)* 添加视频播放器时长格式化功能支持小时显示
- *(widgets)* 更新沉浸式播放器界面布局和控件样式
- *(player)* 添加音乐标题跑马灯效果
- *(app)* 添加应用退出确认功能
- *(player)* 添加沉浸式播放器和人性化交互功能

### 🐛 Bug Fixes

- *(player)* 解决外部存储音频文件播放权限问题
- *(home)* 修复音乐标题显示问题

### 📚 Documentation

- *(flutter)* 更新 Flutter 环境搭建指南文档
- *(flutter)* 更新 Flutter 环境搭建指南
- *(version)* 更新文档版本信息
- *(readme)* 添加产品使用说明书和界面截图
- *(readme)* 更新截图链接为GitHub原始链接
- *(version)* 添加应用版本规范文档

### ⚙️ Miscellaneous Tasks

- *(project)* 初始化项目版本并移动文档到docs目录
## [0.0.1] - 2026-04-21

### 🚀 Features

- *(project)* 初始化 ASMR Club Client 项目
- *(media)* 优化音频文件查找逻辑
- *(media)* 添加媒体扫描调试日志并修复权限问题
- *(about)* 添加应用版本信息显示功能

### 📚 Documentation

- 移动文档文件到 docs 目录
- *(project)* 添加项目文档说明
- *(docs)* 更新需求说明书文档

### ⚙️ Miscellaneous Tasks

- *(project)* 初始化项目配置文件
