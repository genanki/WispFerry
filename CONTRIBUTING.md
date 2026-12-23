# 从一次离线测试开始

建议先挑一个[待解决的问题](CHALLENGES.md)，用一组能复现它的假数据写测试。机器上可以没有 Steam、Wine 和游戏。

## 本地构建

使用 Apple 芯片 Mac、macOS 26.4 或更新系统，以及包含相应 macOS SDK 的 Xcode 或 Command Line Tools。我在 M4、macOS 26.5.1、Apple Swift 6.3.3 上验证。界面测试需要处于已登录的图形桌面。

```sh
git clone https://github.com/genanki/WispFerry.git
cd WispFerry
make test
make preview
make build
make package
```

| 命令 | 应当看到什么 |
| --- | --- |
| `make test` | 先检查游戏库、下载和云存档、内存、图形失败分类、会话状态，再用模拟请求验证界面。社区版 0.1.0 共 41 项检查。 |
| `make preview` | 用虚构的本地库数据渲染 `.build/preview-library.jpg` 和 `.build/preview-transfer.jpg`。 |
| `make build` | 生成 `.build/WispFerry`，用于验证启动器能够编译和链接。 |
| `make package` | 用系统 Python 3 和 macOS 工具生成 `.build/WispFerry Community.app`、DMG 和 SHA-256 校验文件。 |

仅跑状态测试可用 `make .build/check-session && .build/check-session`。离线测试不会调用真实的 Steam 启动、卸载或退出命令。

## 在本机验证安装

运行 `open ".build/WispFerry Community.app"`。首次启动会联网获取并核对 [Mach9](https://github.com/athei/mach9/releases/tag/v0.4.0)。等待「Windows 运行环境已就绪」，点「试运行 Windows 扫雷」。关闭扫雷，确认能回到启动器，再按需安装 Steam。不要单独运行缺少资源文件的裸可执行文件。

从源码构建的应用和下载版共用社区版目录。做全新安装测试可以用单独的 macOS 测试用户。请保留原有游戏、存档和登录目录。不要在 PR 里提交生成的 DMG。

## 从哪里改

| 想改什么 | 代码 | 先跑哪个测试 |
| --- | --- | --- |
| 自动安装、文件校验、重试 | [CommunityRuntime.swift](Sources/CommunityRuntime.swift) · [SetupView.swift](Sources/SetupView.swift) | [LibraryChecks.swift](Tests/LibraryChecks.swift) |
| 安装清单、下载阶段、云存档 | [Library.swift](Sources/Library.swift) | [LibraryChecks.swift](Tests/LibraryChecks.swift) |
| 启动请求去重、窗口状态和预览 | [Model.swift](Sources/Model.swift) · [App.swift](Sources/App.swift) | [Preview.swift](Tests/Preview.swift) |
| 游戏退出、第三方启动器残留 | [SessionState.swift](Labs/SessionState.swift) | [SessionChecks.swift](Tests/SessionChecks.swift) |
| 判断哪些异常需要重新检查渲染方式 | [Stability.swift](Sources/Stability.swift) · [Automatic.swift](Sources/Automatic.swift) | [LibraryChecks.swift](Tests/LibraryChecks.swift) |

`Labs/` 保存从新版提取的实验逻辑，独立参加测试。当前公开的启动器没有自动执行这里的清理策略。测试中的进程号、时间和路径都是模拟数据。

## 提交改进

1. 先在 [Issues](https://github.com/genanki/WispFerry/issues) 查看是否已有复现。大改动可以先开[开发讨论](https://github.com/genanki/WispFerry/issues/new?template=developer.yml)。
2. 每个 PR 集中处理一个问题，写清复现步骤和前后差别。游戏性能对比请保持分辨率、画质、场景和渲染路径一致。
3. 在临时目录构造最小样例。请勿上传完整日志、账号、存档、安装目录、网络抓包或第三方二进制。不要提交绕过授权或反作弊检查的改动。
4. 贡献者保留自己代码的权利。请确认有权按[项目许可](LICENSE)提交。项目需要在该许可之外商用贡献时，会另行取得相关权利人的授权。

## English

Run the commands above on an Apple silicon Mac with a matching SDK. The UI checks require a graphical login. The tests use fixtures, with no Steam account or game installation required. Run `make package` to build the application and disk image. Launch the .app for the first-run download and Minesweeper test. Local builds share data with other Community builds.

Start with [current problems](CHALLENGES.md), add a minimal regression test, and describe what changed in the PR. Use synthetic logs. Retain the same quality settings in performance comparisons. You retain rights to your contribution and submit it under the [repository license](LICENSE). Commercial rights beyond that license require a separate agreement with the relevant rights holders.
