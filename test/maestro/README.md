# Android 模拟器自动化测试

默认使用 Flutter 官方 integration_test 在应用内驱动界面，通过已连接的 Android 模拟器执行，不操作电脑桌面或依赖屏幕坐标。测试覆盖本地扫描与去重、歌单创建和重名、搜索切换、重复收藏、播放队列切换、移除歌曲和删除正在播放的歌单。

Windows PowerShell：

    .\tool\run_maestro.ps1
    .\tool\run_maestro.ps1 -Device emulator-5554
    .\tool\run_maestro.ps1 -Avd <已有AVD名称>

脚本需要 Flutter、Android SDK 和 Java；默认路径适用于当前开发机，可用同名参数覆盖。多个设备时必须指定 -Device；没有运行的设备时可用 -Avd 无窗口启动已有 AVD。MuMu 请先自行启动。

每次运行构建唯一应用 ID 的 debug 包，测试在该包的私有临时目录生成静音测试音频，结束后卸载隔离包，不会清除正式应用数据。脚本在构建后验证 APK 的应用 ID，再启动测试；日志保存在 build/android-e2e-results/。

本用例直接调用真实扫描服务处理应用私有目录，不会自动操作 Android 系统目录选择器；SAF 授权、系统通知、蓝牙和真实 Bilibili 缓存仍需单独在设备上验证。test/maestro/playlist.yaml 保留了 Maestro 歌单管理用例，可增加 -UseMaestro 选项运行；部分 MuMu 多显示屏配置下 Maestro 的控件坐标可能不可靠。当前不接入 CI。
