---
name: asmr-club-release
description: 自动完成 ASMR Club Client 的体验版（beta）、体验版转正式版和直接正式发布流程，包括分支准备、版本判断、中文更新日志、发布提交、CI 等待、版本标签、GitHub Release 与结果核验。仅用于 D:\Code\project\asmr-club-client 或远端仓库 2sky2night/asmr-club-client 的发布请求。
---

# ASMR Club Client 发布

当用户要求为 ASMR Club Client 发版、发布新版本、发布体验版、发预发布或把体验版转正时使用。用户已经授权完整发布后，不再询问版本号、更新文案、分支名或执行确认；直接执行到 GitHub Release 发布并核验完成。

## 模式判断

- 用户明确说“体验版”“预发布”“beta”“内测包”，或当前位于 `release/x.y.z` 分支且版本已带 `-beta.n`：执行“体验版发布”。
- 用户明确说“转正式版”“正式发布这个体验版”，或 `release/x.y.z` 上已有体验版且用户要求发布正式版：执行“体验版转正式版”。
- 其余正式发布请求：执行“直接正式发布”。
- 一次只发布一个版本或一个体验序号；不要同时改多个发布目标。

## 边界

- 只处理 `2sky2night/asmr-club-client`，不要用于其他项目。
- 不修改与本次发布无关的产品代码，不暂存或提交用户已有改动。
- 不读取、输出、创建或修改签名密钥和 GitHub Secrets。
- 不强制推送，不移动已有标签，不覆盖已经公开的 Release，不绕过 CI。
- 产品检查失败、合并冲突或签名无效时停止，不发布半成品。缺少一次性配置时报告缺失项并停止。

## 版本与分支规则

模型只判断用户可见变化属于哪种级别，具体数字由仓库中的 `tool/release_tools.py` 计算和写入。

- 日常调试和普通迭代直接提交、推送即可；普通推送不会创建版本标签或发布 Release，推送到 `main`、`release/**` 或提交对应 PR 时触发 CI。
- 当前主版本为 `0` 时绝不自动发布 `1.0.0`。破坏性变化、新功能或明显行为增强升次版本号；只有问题修复或用户可感知的小幅改进时升修订号。只有用户明确要求 `1.0.0` 时才允许突破 `0.x`。
- 主版本达到 `1` 后，破坏性变化升主版本号，向后兼容的新功能升次版本号，仅修复问题升修订号。
- 正式版使用 `x.y.z`；体验版使用 `x.y.z-beta.n`。体验版分支固定为 `release/x.y.z`，同一分支只能服务一个目标版本。
- 每发布一次体验版递增 `beta.n`，每次发布（包括体验版和转正）都递增构建号。
- 只有内部开发调整、文档、测试、CI、依赖或重构时，不创建发布；直接说明没有用户可见变化并结束。
- 版本号只通过工具修改，不手工编辑 `pubspec.yaml` 或中英文 README 的版本文本。
- 只有用户明确给出正式目标版本时才使用 `set-version`；自动正式发布只允许 `bump minor` 或 `bump patch`。
- 示例：当前正式版为 `0.5.0+6` 时，新功能体验版为 `0.6.0-beta.1+7`、`0.6.0-beta.2+8`，转正后为 `0.6.0+9`；仅修复问题的体验版目标为 `0.5.1`。

## 发布前通用检查

1. 确认仓库根目录和远端正确。要求工作区干净；发现未提交改动时停止，不要 stash、提交或覆盖它们。
2. 执行 `git fetch origin --tags --prune`，读取当前分支、版本和标签。不要使用强推命令。
3. 更新说明必须来自代码差异和提交记录，只写用户能理解的新功能、体验改进和问题修复；不得出现文件名、类名、依赖名、测试、CI、重构或发布流程等内部内容。
4. 日期使用系统当天日期；所有面向用户的文案使用简体中文。
5. 发布提交只暂存 `pubspec.yaml`、`README.md`、`README.en.md` 和 `CHANGELOG.md`，执行 `git diff --cached --check`。
6. 推送或打标签前确认对应远端分支或标签状态；目标标签已存在时停止，不要重打或移动标签。
7. 缺少必要权限、CI 失败或无法确认改动内容时停止并明确说明阻断原因。

## 体验版发布

1. 完成“发布前通用检查”。如果当前分支是 `release/x.y.z`，目标固定为 `x.y.z`。如果用户明确指定了目标版本，使用该目标。
2. 否则根据当前提交相对上一个正式标签的用户可见变化决定目标：有新功能或明显行为增强则升次版本号，仅修复问题则升修订号；`0.x` 不自动升 `1.0.0`。没有用户可见变化时停止。
3. 目标为 `x.y.z` 时：
   - 若本地已有 `release/x.y.z`，切换到该分支；
   - 否则若远端已有 `release/x.y.z`，创建跟踪分支并执行 `git pull --ff-only origin release/x.y.z`；
   - 否则从当前干净提交创建 `git switch -c release/x.y.z`。
   - 分支切换后如果当前版本已是同一目标的服务中体验版，继续递增；如果出现其他目标的预发布版本或无法快进，停止。
4. 执行 `python tool/release_tools.py prerelease x.y.z`。输出即新版本号 `x.y.z-beta.n+build`，同时会同步 `pubspec.yaml`、`README.md` 与 `README.en.md`。只有用户明确要求 `1.0.0` 时才加 `--allow-major-zero`。
5. 找到上一个体验序号标签 `vx.y.z-beta.(n-1)`；首次体验版则找到上一个正式标签。读取该标签到当前 HEAD 的提交和差异，在 `CHANGELOG.md` 顶部新增 `## [x.y.z-beta.n] - YYYY-MM-DD`。内容只写本次体验版相对上一体验版或上一正式版的用户可见变化，不重复未变化内容。
6. 执行 `python tool/release_tools.py verify vx.y.z-beta.n`，并检查差异。
7. 暂存四个发布文件（含 `README.en.md`），提交 `chore(release): prepare for vx.y.z-beta.n`。首次推送使用 `git push -u origin release/x.y.z`，已有上游则使用 `git push origin HEAD`；不要强推。
8. 记录发布提交 SHA，使用本 skill 目录下的 `scripts/wait_for_github.py ci 2sky2night/asmr-club-client <sha>` 等待 `CI`。只有成功才继续。
9. 确认标签 `vx.y.z-beta.n` 在本地和远端都不存在，创建并推送该标签。使用本 skill 目录下的 `scripts/wait_for_github.py release 2sky2night/asmr-club-client vx.y.z-beta.n`；脚本会校验 Release 确实为预发布且包含 APK 与 SHA-256 文件。
10. 最终只汇报体验版版本号、分支、Release 链接、主要更新内容和验证结果。

## 体验版转正式版

1. 完成“发布前通用检查”。确定目标 `x.y.z`：优先使用用户指定值、当前 `release/x.y.z` 分支名，或唯一一个尚未转正且目标高于当前正式版的发布分支。
2. 确认 `release/x.y.z` 存在，且当前版本为 `x.y.z-beta.n`；若还没有体验版，改用“直接正式发布”。
3. 切换到 `main`，执行 `git fetch origin --tags` 和 `git pull --ff-only origin main`。
4. 将 `release/x.y.z` 合并到 `main`。允许快进或普通合并；出现冲突立即停止，不自行选择冲突内容。
5. 执行 `python tool/release_tools.py promote x.y.z`。脚本会移除 `-beta.n` 并递增构建号，同时同步 `README.md` 与 `README.en.md`。
6. 在 `CHANGELOG.md` 顶部新增 `## [x.y.z] - YYYY-MM-DD`。正文必须汇总自上一个正式版以来这个目标版本的全部用户可见变化，不能只复制最后一个体验版的增量；保留下方已有的体验版记录。不要写内部实现细节。
7. 执行 `python tool/release_tools.py verify vx.y.z`，检查差异，暂存四个发布文件（含 `README.en.md`），提交 `chore(release): prepare for vx.y.z`，推送到 `main`。
8. 记录发布提交 SHA，使用本 skill 目录下的 `scripts/wait_for_github.py ci` 等待 CI 成功。
9. 确认 `vx.y.z` 标签尚不存在，创建并推送标签，再用本 skill 目录下的 `scripts/wait_for_github.py release` 等待正式 Release。成功标准是 Release 为公开正式版且包含 `asmr-club-client-vx.y.z.apk` 与对应 `.sha256` 文件。
10. 发布成功后不自动删除 `release/x.y.z` 分支；最终汇报正式版版本号、Release 链接、完整更新摘要和验证结果。

## 直接正式发布

1. 完成“发布前通用检查”。确认没有等待转正且目标高于当前正式版的 `release/x.y.z` 活动分支；如果需要转正，应改用上一节流程。
2. 切换到 `main`，执行 `git fetch origin --tags` 和 `git pull --ff-only origin main`。
3. 用 `git describe --tags --abbrev=0 --match "v*" --exclude "v*-beta.*"` 找到上一个正式标签，读取该标签以来的提交和差异。必须结合代码差异判断用户可见变化，不能只依据提交前缀。
4. 按版本规则确定 `minor` 或 `patch`。执行 `python tool/release_tools.py bump <minor|patch>`；只有用户明确指定正式目标版本时才执行 `set-version <version>`。若当前仍是体验版，停止并改用转正流程。
5. 在 `CHANGELOG.md` 顶部新增 `## [x.y.z] - YYYY-MM-DD`，正文只写自上一个正式版以来的用户可见变化，不写内部细节。
6. 执行 `python tool/release_tools.py verify vx.y.z`，检查差异，暂存四个发布文件（含 `README.en.md`），提交 `chore(release): prepare for vx.y.z`，推送到 `main`。
7. 记录发布提交 SHA，使用本 skill 目录下的 `scripts/wait_for_github.py ci` 等待 CI 成功。
8. 确认 `vx.y.z` 标签尚不存在，创建并推送标签，再用本 skill 目录下的 `scripts/wait_for_github.py release` 等待正式 Release 并核验产物。
9. 最终只汇报版本号、Release 链接、主要更新内容和验证结果，不再次询问用户是否需要发布。

## 失败处理

- 发布提交推送后、标签创建前，如果只是更新日志或版本校验错误，可以追加修正提交并重新等待 CI；不要改写已经推送的历史。
- 标签推送前可以修正自己生成的发布文件。标签推送后不要自动删除或重打标签。
- 如果失败发生在标签推送后的 workflow 内，先检查失败步骤；只允许在安全范围内修复并重跑同一标签的 workflow。Release 尚未公开时，发布流程允许清理它自己创建的草稿；任何已经公开的 Release 都不得自动删除或覆盖。
- 遇到测试失败、合并冲突、未知产品改动、签名缺失、权限不足或无法确认发布说明准确性时停止，明确说明阻断原因。
