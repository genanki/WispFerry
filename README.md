![WispFerry · 在 Mac 上玩 Windows 版 Steam 游戏](media/wispferry.png)

<p align="center">
  <a href="https://github.com/genanki/WispFerry/issues/1"><strong>点一款游戏让我测</strong></a>　 · 　<a href="playtests.md">看实测记录</a>　 · 　<a href="https://github.com/genanki/WispFerry/issues/new?template=report.yml">反馈体验</a>　 · 　<a href="English.md">English</a>
</p>

换了 Mac，Steam 库里那些只支持 Windows 的游戏还能玩吗？

我在做 **WispFerry**，一款为 Apple 芯片 Mac 设计的游戏启动器。它把 Windows 版 Steam 里装好的游戏放进一个 Mac 游戏库，自动处理兼容设置。选中游戏，点「开始游戏」，画质和分辨率依然由你在游戏里调。

## [下载 WispFerry 社区版 0.1.0 Beta · DMG](https://raw.githubusercontent.com/genanki/WispFerry/main/Downloads/WispFerry-Community-0.1.0-arm64.dmg)

**Apple 芯片 Mac · macOS 26.4 及以上**　 [SHA-256](Downloads/WispFerry-Community-0.1.0-arm64.dmg.sha256)　·　[启动器源码](Sources/)　·　[报告问题](https://github.com/genanki/WispFerry/issues/new?template=report.yml)

1. 打开 DMG，将 **WispFerry Community** 拖进「应用程序」。这个测试版只有本地签名，未经 Apple 公证，macOS 可能拦截。请先核对下载来源及校验值，参阅 [Apple 的安全提示](https://support.apple.com/zh-cn/102445)。也可以[从源码构建](CONTRIBUTING.md)。
2. 首次打开时，应用会从 GitHub 自动下载 [Mach9 0.4.0](https://github.com/athei/mach9/releases/tag/v0.4.0)，核对 SHA-256 后解压。下载约 126 MiB，建议预留 3 GB，Steam 和游戏另计。下次打开会检查并复用本地文件。
3. 想先试一下？点「试运行 Windows 扫雷」，不用账号。想玩自己的游戏，点「安装并打开 Windows Steam」，等客户端更新完成，再在 Steam 窗口登录和安装游戏。

社区版将运行环境、Windows Steam 和游戏单独放在 `~/Library/Application Support/WispFerry Community/`，不会自动导入其他版本的游戏或存档。卸载应用时请保留该目录，先备份存档。安装盘不包含第三方运行时、Steam、游戏或个人版组件。

**这次实际测了什么？** 在 M4 Mac 上验证了全新目录自动安装、Windows Steam 安装和扫雷窗口。另用同一套启动代码在隔离目录中跑了 [Windows 版 SuperTuxKart 1.5](https://github.com/supertuxkart/stk-code/releases/tag/1.5) 的 3D 赛道。还没验证社区版登录 Steam 后的付费游戏或联机反作弊兼容性。下面的个人开发版成绩仅供参考。

欢迎 Fork 后改代码、提 Pull Request，也可以只反馈你玩到哪一步。

[动手编译](CONTRIBUTING.md)　·　[目前卡在哪里](CHALLENGES.md)　·　[一起优化 · 协作帖](https://github.com/genanki/WispFerry/issues/2)　·　[商用授权](COMMERCIAL.md)

![WispFerry Beta 游戏库界面预览，选中辐射 4 后可以开始游戏或加入收藏](media/library.jpg)

<sub>WispFerry Beta 0.32.3 的实际界面，使用示例游戏库离线渲染。</sub>

## 个人开发版实测 ·《辐射 4》和《以撒的结合》

下面是我用 **M4 Mac mini · 16 GB** 测过的两款游戏。点开游戏名可以看实机画面或测试图表。

| 游戏 | 个人开发版实测 |
| --- | --- |
| [辐射 4 · Fallout 4](playtests.md#fallout-4) | 读档后在场景里走动、转身。1080p 下测了约 30 秒，平均 **60.0 FPS**。 |
| [以撒的结合：重生 · The Binding of Isaac: Rebirth](playtests.md#the-binding-of-isaac-rebirth) | 保留原有模组设置，从 Windows 版 Steam 启动，开场动画正常播放，顺利进入角色选择界面。 |

## 现在最想请大家帮忙的三件事

- **游戏关了，后台还在跑。** 有一次退出后，两个进程仍占着接近三个 CPU 核心。想请大家帮忙补齐第二款游戏刚启动、云存档还在上传时的测试，避免误关。
- **《极限国度》能进地图，四分多钟后掉线。** 四次都遇到了，三次显示 `BATTLEYE 9`。原因还没查清，欢迎提供原生 Windows 的联机对照结果。
- **长时间玩能不能维持流畅？** 想收集相同画质下刚读档和玩了半小时的帧时间，看看哪些场景最容易变慢。

[看四轮实测、已有证据和具体分工](CHALLENGES.md)

## 给想动手改代码的朋友

在 Apple 芯片 Mac 上，用 macOS 26.4 或更新版本和对应的开发工具，克隆后就可以跑离线测试。无需登录 Steam。

```sh
git clone https://github.com/genanki/WispFerry.git
cd WispFerry
make test
make preview
make package
```

`make package` 会在 `.build/` 中生成独立应用、安装盘和校验文件。[构建步骤和代码索引](CONTRIBUTING.md)

自研代码采用 [PolyForm Noncommercial 1.0.0](LICENSE)。欢迎按许可学习、修改和分享。商用请先[联系我，另行取得授权](COMMERCIAL.md)。

## 下一款测什么？

在[游戏点单区](https://github.com/genanki/WispFerry/issues/1)留个游戏名，或给已有的提名点个 👍。如果有特别在意的场景，也可以一起写下来。

> 比如「M2 Air / 16 GB / 辐射 4 / 连续换两次地图会不会卡？」

已经在试社区版？可以[提交体验反馈](https://github.com/genanki/WispFerry/issues/new?template=report.yml)。公开留言请勿附账号、登录码、私人文件或完整日志。

---

WispFerry 是独立开发项目。游戏需要自行购买、安装，部分游戏仍会打开原厂启动器。图中游戏名称、商标和封面归各自权利人所有。
