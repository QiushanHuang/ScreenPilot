# Windows 离线使用与 USB 联动 · Offline use and USB switching 1.11.0

| 操作 | 所需条件 |
| --- | --- |
| 在 Windows 窗口或托盘手动切换 HDMI 输入 | 本机视频线和显示器 DDC/CI |
| 由 Mac 请求 Windows 切回 HDMI 1 | 两端完成局域网配对，Windows 伴侣保持运行 |
| 通过共享键鼠自动切换 | 两端保持局域网连接，完成显示器映射、配对和 USB 接口选择，开启自动切换 |

旧版离线 USB 自动切换已停用。局域网中断后可在 Windows 手动切换，也可使用显示器实体按键。连接恢复后请观察下一次真实接入，启动和拔出都不会触发切换。

| Action | Requirements |
| --- | --- |
| Manually switch HDMI inputs from the Windows window or tray | A local video cable and DDC/CI on the display |
| Request HDMI 1 from the Mac through Windows | Both computers paired on the LAN, Windows companion running |
| Automatically switch when shared devices connect | Both computers online on the same LAN, display mapping verified, pairing complete, USB interfaces selected and automatic switching enabled |

Offline automatic USB switching has been retired. During a network outage, switch manually from Windows or use the display’s physical controls. Once connected again, check the next device arrival. Startup and disconnection do not trigger switching.

[开始使用 / Getting started](开始使用.txt) · [Mac 显示器映射 / Mac display mapping](https://github.com/QiushanHuang/ScreenPilot/blob/v1.11.0/docs/hardware-setup.md)
