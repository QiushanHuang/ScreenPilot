<p align="center"><img src="docs/images/logo.png" alt="" width="76"></p>
<h1 align="center">ScreenPilot · 屏幕管家</h1>
<p align="center">
  <strong>Adjust each display from the Mac menu bar. Bring your screens back with one shortcut.</strong><br>
  在菜单栏调节每块屏幕的亮度，用一个快捷键恢复多屏布局。
</p>
<p align="center">
  <a href="#english">English</a> · <a href="#中文">简体中文</a> ·
  macOS 14+ · Apple Silicon ·
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/tag/v1.10.0">v1.10.0</a>
</p>
<p align="center">
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-macOS-arm64.dmg"><strong>Download Mac DMG · 下载 Mac 版</strong></a>　·　
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-macOS-arm64.zip">Mac ZIP</a>　·　
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-Windows.zip">Windows ZIP</a>　·　
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/SHA256SUMS.txt">SHA-256</a>　·　
  <a href="docs/releases/v1.10.0.md">What's new · 更新说明</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/screen-tour.png">
    <img src="docs/images/screen-tour.gif" width="100%" alt="ScreenPilot adjusts one screen, switches inputs, leaves the laptop on, then restores the desktop with Control Option Command R · 逐屏调光、切换主机、仅用内置屏，再按 ⌃⌥⌘R 恢复布局">
  </picture>
  <br>
  <sub>Illustrated tour · 功能演示　<a href="docs/images/screen-tour.png">Still image · 静态图</a>　<a href="docs/images/menu.png">Menu sliders · 菜单栏滑块</a>　<a href="docs/images/workspace.png">Mac window · 主窗口</a></sub>
</p>

<!-- end of cover -->

## English

ScreenPilot is a Mac menu bar app for desks with more than one display. Drag a slider while you work, save different levels for each monitor or stop sending the desktop to a screen you no longer need. The Mac and Windows interfaces are in Simplified Chinese. The Windows companion is optional.

**Sharing a monitor between two computers?** The public Mac build has no personal display mappings. The dedicated host buttons and USB switching require a [locally configured build](docs/hardware-setup.md). Brightness, scenes, blackout and output controls work independently of pairing.

### First use

1. Download the [Mac DMG](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-macOS-arm64.dmg), drag **屏幕管家** to Applications, eject the disk image and open the app. The [Mac ZIP](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-macOS-arm64.zip) contains the same app. The Mac build is ad-hoc signed and unnotarized. Windows binaries have no Authenticode signature. Verify [checksums](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/SHA256SUMS.txt) before opening. See [Apple’s guidance](https://support.apple.com/en-us/102445) if macOS blocks launch.
2. Choose **识别屏幕** to put a number on each display. Click the matching tile in the layout, then drag the brightness slider. Use **… → 重命名** to distinguish identical models.
3. Click the two-display icon in the menu bar. In **设置与诊断 → 菜单栏**, choose separate sliders, the screen under the pointer or a merged control. Try snapping and tick marks on the built-in practice slider without touching a display.
4. For media keys, open **设置与诊断 → 键盘**. Standard brightness and volume keys need Accessibility permission. Custom shortcuts work independently. Quit MonitorControl before enabling keyboard control or Apple brightness sync.

### Choose what changes

| To do this | Use | What to expect |
| --- | --- | --- |
| Dim one display | Brightness · 亮度 | Apple backlight, DDC/CI or software dimming. External HDR displays without native Apple control default to software. |
| Reuse different levels | Presets · 预设 → 亮度与黑屏 | Save each screen’s brightness and blackout state. A merged slider instead sends one level to every eligible display. |
| Hide a screen while keeping its desktop | Blackout · 黑屏 | A clickable black cover. Keep it within 12 seconds or it clears. The backlight may stay on. |
| Remove a desktop | Stop output · 停止输出 | macOS may move windows. The default preview restores output after 15 seconds. The display’s no-signal settings determine standby. |
| Work on the laptop | Laptop only · 仅用内置屏 | Stops identified external outputs and covers unmatched screens. Sleep mode · 睡眠模式 also brings the built-in panel to about 6% and keeps external screens off. The Mac stays awake. |

**Get the picture back.** Click a black cover, choose **恢复所有屏幕** or press **⌃⌥⌘R** if the shortcut is registered. Restore clears software dimming and requests reconnection. Hardware brightness, physical standby and the selected input may still need a key or the monitor’s buttons. Closing the window leaves the menu bar running. Quitting requests recovery.

<details>
<summary>Brightness changes on the slider but the picture stays the same</summary>

Some monitors acknowledge a new backlight value while ignoring it in the current picture mode. Select **亮度方式 → 软件调暗** for that screen. At 100% the software layer is clear. Software dimming leaves hardware backlight settings alone.

For hardware control, enable DDC/CI in the monitor menu and try **逐屏控制 → 检测**. A hub or adapter may pass video while blocking control commands. Volume, mute and contrast depend on the individual device. Standard volume keys stay with macOS when the active audio output has native volume control.

</details>

<details>
<summary>Mac ↔ Windows, USB switching and updates</summary>

Connect the Mac to HDMI 1 and Windows to HDMI 2. Check both inputs and the physical route back before trying software switching. On Windows 10/11 with .NET Framework 4.8, extract the [Windows ZIP](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-Windows.zip) and run `ScreenPilotBridge.exe`. Local input buttons work without pairing.

For return-to-Mac requests or USB switching, follow the [hardware guide](docs/hardware-setup.md). Use one verified shared display. Pair over the LAN with the private SP1 code, test both directions manually, then select the shared keyboard or mouse on both computers. Attaching a selected device triggers switching. Startup and removal do not.

Before an update, restore displays and quit both apps, including the Windows tray process. Keep a copy of any private mapping and rebuild with it. Replacing a customized app with the public Mac download removes that mapping. The [release notes](docs/releases/v1.10.0.md) cover this upgrade.

</details>

[Storage and privacy](#data) · [Build and test](CONTRIBUTING.md) · [Windows source package](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-WindowsBridge-source.zip) · [中文](#中文)

## 中文

屏幕管家把多屏桌面的常用操作放进 Mac 菜单栏。白天可以同时调亮几块外屏，夜间一键切回各屏亮度不同的阅读场景。临时只用笔记本时，可以停掉外屏输出，回来后再恢复。

日常调光、黑屏、场景和输出控制都能独立使用。**只有跨主机联动需要额外配置。** 公开 Mac 包使用空映射。专用的主机切换按钮和 USB 自动切换需要先[验证共享屏并构建带映射的 Mac 版](docs/hardware-setup.md)。

### 装好后先做三件事

1. **确认屏幕。** 下载 [Mac 安装包](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-macOS-arm64.dmg)，把「屏幕管家」拖入「应用程序」，推出磁盘映像后启动。点击「识别屏幕」，按屏幕编号找到对应滑块。同型号的屏幕可以从「…」重命名。
2. **选好调节方式。** 点击菜单栏双屏图标，拖动亮度滑块。打开「设置与诊断 → 菜单栏」可切换逐屏、鼠标所在屏幕或合并控制。用「试拖滑块」预览吸附、刻度和百分比，实际亮度保持不变。
3. **按需启用键盘。** 在「设置与诊断 → 键盘」选择目标屏幕。标准媒体键需要 macOS 辅助功能权限，自定义快捷键可独立使用。若 MonitorControl 同时运行，屏幕管家会暂停按键接管和亮度同步。先退出旧工具，再按需调整它的登录启动项。

Mac 版使用临时签名，未经 Apple 公证。Windows 程序没有 Authenticode 签名。请核对发布来源与 [SHA-256](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/SHA256SUMS.txt)。若系统拦截，参阅 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。

### 选对操作，随时恢复

| 想做什么 | 点哪里 | 实际效果 |
| --- | --- | --- |
| 单独调暗一块屏 | 菜单栏 → 亮度滑块 | 拖动中更新。自动选择原生背光、DDC 硬件背光或软件调暗。 |
| 保存不同亮度 | 预设 → 保存当前场景 | 记住各屏亮度和黑屏状态。合并滑块则会把可控屏幕调到同一数值。 |
| 暂时隐藏画面 | 单屏黑屏 | 保留桌面，先预览 12 秒。点击黑屏可恢复。背光可能仍亮着。 |
| 把窗口收回其他屏幕 | 停止输出 | Mac 停止向该屏输出，窗口可能重排。默认 15 秒后恢复，可选择保持关闭。显示器是否待机取决于其他输入和无信号设置。 |
| 只用笔记本 | 仅用内置屏 | 停止可确认身份的外屏输出，其他外屏用软件黑屏。「睡眠模式」还会把内置屏调至约 6%，外屏保持关闭，Mac 继续运行。 |

**找回画面**时，可点菜单栏或侧栏的「恢复所有屏幕」，也可在快捷键注册成功时按 **⌃⌥⌘R**。这会清除软件遮罩并请求恢复输出。硬件背光需要另行调亮，硬件休眠或输入切换可能需要显示器实体按键。关闭窗口后菜单栏继续工作，退出应用时会尝试恢复。

<details>
<summary>亮度数字变了，画面没变化，或者找不到音量滑块</summary>

部分显示器会接受并读回新的背光数值，但当前画面模式没有实际应用。可在菜单栏「亮度方式」中为这块屏选择「软件调暗」。第三方 HDR 外屏在自动模式下优先软件调暗。这里的 100% 表示移除软件调暗层。

外屏硬件控制需要开启 DDC/CI。若已开启，进入「逐屏控制 → 检测」，查看「诊断」中的读数。转接头或扩展坞可能传递视频却无法传递控制命令。音量和对比度需要各自的有效读数，当前声音输出支持原生音量时，标准音量键交由系统处理。

详细设置见[调光、键盘、音量和校准指南](docs/display-controls.md)。

</details>

<details>
<summary>与 Windows 共享屏幕，或从旧版升级</summary>

1. Mac 接 HDMI 1，Windows 接 HDMI 2。先用显示器按键确认两路画面和切回方法。
2. 在 Windows 10/11 上完整解压 [Windows 即用包](https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.10.0/ScreenPilot-1.10.0-Windows.zip)，双击 `ScreenPilotBridge.exe`。需要 .NET Framework 4.8。本机按钮无需配对，关闭窗口会收起到托盘。
3. 跨主机联动按[硬件配置指南](docs/hardware-setup.md)保留唯一共享屏映射。在同一局域网完成 SP1 配对，双向手动切换成功后，再在两端选择共享的 USB 键盘或鼠标。只有接入触发切换，启动和拔出都不切换。手动与自动切换共用「保持连接」或「断开 Mac 输出」设置。
4. 升级前先恢复屏幕，退出 Mac 应用和 Windows 托盘进程。定制版请保留自己的映射文件，用新源码重建。直接安装公开版会失去包内的私人映射。详见 [1.10.0 更新说明](docs/releases/v1.10.0.md)和 [Windows 使用说明](WindowsBridge/使用说明.md)。

</details>

<a id="data"></a>

## Data and privacy · 数据与隐私

| Local data · 本地数据 | Location · 位置 |
| --- | --- |
| Mac preferences · 名称、场景、预设与偏好 | `studio.qiushan.ScreenPilot` |
| Mac recovery and logs · 恢复记录和日志 | `~/Library/Application Support/ScreenPilot/` 下的 `Recovery` 和 `Logs` |
| Mac pairing key · 配对密钥 | Keychain · 钥匙串 `studio.qiushan.ScreenPilot.WindowsBridge` |
| Windows configuration and logs · 配置和日志 | `%APPDATA%\ScreenPilotBridge` |
| Windows user install · 用户安装目录 | `%LOCALAPPDATA%\ScreenPilotBridge` |

Pairing uses the local network. Keep the SP1 code private. The USB trigger watches connection metadata. Update checks contact GitHub on request. Optional network diagnostics contact Apple on Mac or Microsoft on Windows. Inspect reports for addresses and device identifiers before sharing. Restore displays, disable login startup if enabled and quit before removing the apps. Local settings remain.

局域网配对码包含密钥，请勿公开。USB 联动只检查接入信息。手动检查更新会连接 GitHub，网络诊断按需访问 Apple 或 Microsoft。分享报告前请检查设备标识和地址。卸载前先恢复屏幕，按需关闭登录启动，退出程序并移除应用。偏好和恢复记录默认保留。

## Project · 项目

[Build and test · 构建与验证](CONTRIBUTING.md) · [Performance · 交互与性能](docs/interaction-and-performance.md) · [Artwork · 横幅与图标](docs/branding.md) · [Contributors · 贡献者](CONTRIBUTORS.md)

© 2026 [QiushanHuang · Qiushan](https://github.com/QiushanHuang). Original code and artwork [all rights reserved · 保留所有权利](LICENSE). Device discovery includes [m1ddc](https://github.com/waydabber/m1ddc/tree/04d949794102eb8df01ad3681afff6464a3eede2) under its [MIT license](Vendor/m1ddc/LICENSE).
