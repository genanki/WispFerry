# 我现在卡在哪里

我想在 Mac 上从同一个游戏库启动不同的 Windows 游戏。最麻烦的两个场景，一是游戏已经关了，电脑还在忙，二是能进在线地图，骑几分钟就会掉线。

下面的现象来自 M4 Mac mini、16 GB 内存上的个人开发版。[社区版](README.md) 使用独立安装的公开运行时。欢迎提供对照结果，请写明版本和运行环境，区分首次安装、Steam 登录、进游戏和联机这几个阶段。

## 1. 游戏退出了，后台还在占 CPU

一次测试里，游戏和 Steam 主程序已经退出，第三方启动器仍占着游戏目录。接下来约两分钟里，Wine 设备进程和客户端网页进程合计占用接近三个 CPU 核心。我们确认没有其他游戏、下载或云同步后，正常结束了该次运行环境。如何自动、安全地处理这一类退出，还需要更多样例。

**可以从一个小测试开始。** 打开 [SessionChecks.swift](Tests/SessionChecks.swift)，模拟游戏 A 退出后，游戏 B 在同一秒开始运行。再试试云存档上传尚未结束、创意工坊下载刚开始，或两个游戏共用一个发行商客户端。给 [SessionState.swift](Labs/SessionState.swift) 补上判断和测试。

验收时要能区分已结束的会话与正在使用的会话。只要还有游戏、下载、同步或身份不明的进程，就应该保留现场。离线测试只判断是否有资格进一步检查，不向任何进程发送退出命令。

## 2. 《极限国度》骑四分多钟后回到主菜单

| 在线地图测试 | 约多久出现问题 | 屏幕结果 |
| --- | ---: | --- |
| 第一次 | 4 分 26 秒 | 连接中断，未记下编号 |
| 第二次 | 4 分 28 秒 | BATTLEYE 9 |
| 第三次，关闭叠加界面和帧率显示 | 4 分 25 秒 | BATTLEYE 9 |
| 第四次，保留原网络设置 | 4 分 35 秒 | BATTLEYE 9 |

时长按前台持续高负载开始到画面负载回落估计。最后一次掉线前后各 30 秒，共 30 次采样，游戏、Steam、育碧客户端和 BattlEye 服务仍是原来的进程。Mac 默认网络接口也有双向收发。游戏约一分钟后才退出。另一次直接退桌面后出现过服务异常提示，暂时分开记录。

这些观察无法确认某条连接是否中断、验证是否成功，或服务端为何断开。四次时间接近，仍不能认定存在固定倒计时。**该游戏暂不列为稳定联机可玩。**

最需要的是对照结果。有原生 Windows 环境的玩家，可以在相同网络、相同游戏版本和相似路线下骑 15 至 30 分钟，记录进地图后持续了多久、有没有提示、角色是回到菜单还是退回桌面。请保持官方游戏文件和反作弊服务原样。只需分享经过时间、错误编号和大致配置，别上传日志、账号或网络抓包。

## 3. 相同画质下，玩久了帧时间会不会变差

《辐射 4》的短时测试不能说明半小时后的流畅度。也想了解不同机器在启动第二款游戏时，后台占用和帧时间有没有明显变化。

固定分辨率、渲染比例、画质、帧率上限和测试路线，对照刚读档、10 分钟和 30 分钟。能采样的朋友请分别记录平均 FPS 和第 95 百分位帧时间（毫秒）。没有工具也可以说清卡顿从哪个动作开始、重进游戏后能否恢复。测试时不必为了数字好看调低画质。

[加入协作帖](https://github.com/genanki/WispFerry/issues/2) · [提交新的实测结果或开发建议](https://github.com/genanki/WispFerry/issues/new?template=developer.yml) · [查看贡献指南](CONTRIBUTING.md) · [回到首页](README.md)

## Help wanted

- **Session cleanup.** After the game and Steam closed, a publisher launcher still held the game folder. Two helpers used almost three CPU cores combined. Start with the synthetic session tests. A second launch, download or cloud upload must veto stale cleanup decisions.
- **Riders Republic.** Four online rides ended after roughly 4½ minutes. Three showed BATTLEYE 9. In the last run, all four main processes survived the disconnect. The cause remains unknown. A native Windows comparison on the same network would help. Keep the official client and anti-cheat intact.
- **Frame pacing.** Compare the same route after loading, at 10 minutes and at 30 minutes with unchanged graphics settings. Please share summaries only.
