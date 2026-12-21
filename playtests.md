[← WispFerry 首页](README.md)　·　[点单下一款](https://github.com/genanki/WispFerry/issues/1)　·　[English](English.md)

# Mac 游戏实测

测试机为 **Mac mini · M4 · 16 GB · macOS 26.5.1**。我把进入菜单、读档后能操作、长时间游玩分开记录。每一条都对应当时的开发版和测试场景。

## Fallout 4

**《辐射 4》能读档、走动和转视角。** 这次截取了游戏在前台运行的 29.78 秒，共 1,787 帧，平均 60.0 FPS。换地图、长时间游玩和其他机型还要分别验证。

| 画面测试 | 继续游玩 |
| --- | --- |
| ![约 30 秒，平均 60.0 FPS，共 1,787 帧](media/fallout4-fps.png) | ![从进程采样开始约 67 秒时系统内存压力转黄，此时游戏约占 4.88 GiB](media/fallout4-memory.png) |

**两张图的计时起点不同。** 左图只统计读档后的走动片段，右图从开始监测游戏进程算起。约第 67 秒时，Mac 的系统内存压力转黄。其他应用也会影响这项指标，单凭它无法判断游戏当时是否掉帧。

<sub>改名前的个人开发版 0.29.0 · 1920 × 1080 · DXMT。图卡可点开查看大图。</sub>

## The Binding of Isaac: Rebirth

**《以撒的结合：重生》** 这次我保留了已经启用的模组，直接从 Windows 版 Steam 启动。开场动画播放正常，随后进入了下面的角色选择界面。

![以撒的结合：重生在 Mac 上的实机选角画面，当前选中 Isaac](media/isaac.png)

<sub>个人开发版 0.18.0 · Repentance+。本次记录覆盖启动、开场动画和选角。</sub>
