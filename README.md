<a id="english"></a>
<p align="center"><img src="docs/images/logo.png" width="72" alt=""></p>

<h1 align="center">ScreenPilot</h1>

<p align="center">
  <a href="#english"><img src="docs/images/badges/english.svg" alt="English" height="32"></a>&nbsp;<a href="#chinese"><img src="docs/images/badges/chinese.svg" alt="简体中文" height="32"></a>
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/tag/v1.11.0"><img src="docs/images/badges/version.svg" alt="v1.11.0" height="32"></a>&nbsp;<a href="docs/releases/v1.11.0.md"><img src="docs/images/badges/notes.svg" alt="Release notes" height="32"></a>
</p>

<p align="center"><strong>Adjust one display from the Mac menu bar. Restore your whole setup with one shortcut.</strong><br>
  <sub>Apple Silicon · macOS 14+　 |　 Windows 10/11</sub>
</p>

<p align="center">
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-macOS-arm64.dmg"><img src="docs/images/badges/mac-dmg.svg" alt="Download Mac DMG" height="32"></a>&nbsp;<a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-macOS-arm64.zip"><img src="docs/images/badges/mac-zip.svg" alt="Download Mac ZIP" height="32"></a>
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-Windows.zip"><img src="docs/images/badges/windows.svg" alt="Download Windows ZIP" height="32"></a>&nbsp;<a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/SHA256SUMS.txt"><img src="docs/images/badges/sha256.svg" alt="SHA-256 checksums" height="32"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/screen-tour.png">
    <img src="docs/images/screen-tour.gif" width="100%" alt="Adjust one screen, switch between computers, use the laptop alone, then press Control Option Command R to reconnect the displays.">
  </picture>
</p>

<p align="center">
  <a href="docs/images/menu.png"><img src="docs/images/badges/menu.svg" alt="Menu bar sliders" height="32"></a>&nbsp;<a href="docs/images/workspace.png"><img src="docs/images/badges/workspace.svg" alt="Dashboard" height="32"></a>
  <a href="docs/images/sleep.png"><img src="docs/images/badges/sleep.svg" alt="Sleep settings" height="32"></a>&nbsp;<a href="docs/images/screen-tour.png"><img src="docs/images/badges/preview.svg" alt="Still image" height="32"></a>
</p>

### Start with the display in front of you

1. **Install on the Mac.** Open the DMG, drag ScreenPilot to Applications, eject the disk image and launch the app. The ZIP contains the same app. Choose **Settings → General → Language** to follow the system or select English or Simplified Chinese.
2. **Find the right screen.** Choose **Identify** to show numbers on your displays. Click a numbered tile in the layout to jump to its controls. If two monitors have the same model name, give them different names under **… → Rename**.
3. **Adjust from the menu bar.** Choose **Each display**, **Current display** or **Combined** under **Settings → Menu Bar**. A combined slider starts at the average and sets one level across eligible displays. To recall *different* brightness levels, choose **Presets → Save Current Scene**.

The Mac controls work without a Windows PC. **Dedicated host switching requires a verified local monitor mapping.** The public downloads leave that mapping empty.

### What happens to the other screens?

| Choose | Desktop | Recovery |
| --- | --- | --- |
| **Blackout** | Keeps windows in place behind a black cover. The backlight can stay on. | Click the cover or let the 12-second preview expire. |
| **Stop Output** | Removes one desktop. macOS may move windows. Standby depends on the monitor and its other inputs. | Restores in 15 seconds by default. Choose **Keep Output Off** to reconnect manually. |
| **Laptop Only** | Stops identified external outputs and covers displays that cannot be matched safely. | Uses the output recovery setting. |
| **Sleep Mode** | Your Mac stays awake. The default dims the built-in panel to about 6% and stops external outputs. | **Restore All** reconnects the displays and restores their individual pre-sleep brightness. |

**Control–Option–Command–R** requests recovery when the shortcut is registered. The same action is available in the sidebar and menu bar. A hardware-sleep or input command may require the monitor’s physical buttons.

### Set your own sleep and recovery behavior

Open **Settings → Sleep**, or click the sliders beside **Sleep Mode**. Set built-in brightness from 5% to 100%, use software dimming alone or keep the current level. For external displays, stop output, cover them without moving windows or leave them on.

By default, each matched display returns to its previous brightness using a method suited to its current connection and HDR mode. You can instead match the built-in display’s pre-sleep level, set one percentage for all, or restore the picture without changing hardware backlight. The snapshot lasts for this sleep session. These options do not change macOS ambient-light settings.

<details>
<summary><strong>Brightness, audio and keyboard troubleshooting</strong></summary>

- **The number moves but the picture does not.** Choose **Brightness Method → Software Dimming**. Some picture modes accept a hardware value without applying it. Third-party HDR displays default to software dimming. At 100% the software layer is clear.
- **A slider is missing.** Check **Per Display** and **Diagnostics**. Enable DDC/CI on the monitor. A dock can carry video while blocking control commands. Volume, mute and contrast depend on the display.
- **The keys do not respond.** Standard media keys require macOS Accessibility permission. Custom shortcuts work independently. Quit MonitorControl to avoid competing handlers. Audio outputs with native volume control keep the system volume keys.

</details>

<details>
<summary><strong>Share a monitor with Windows</strong></summary>

Connect the Mac to HDMI 1 and Windows to HDMI 2. Confirm both inputs using the monitor’s buttons. On Windows 10/11 with .NET Framework 4.8, extract the Windows ZIP and run `ScreenPilotBridge.exe`. Select the monitor and try the local buttons. The language selector is available during setup and under **Pairing and settings**.

For the Mac host buttons and USB switching, follow **Host setup** below. Build the Mac app with one verified mapping. Pair both computers on the LAN using the private SP1 code. Verify both directions manually before selecting the shared keyboard or mouse on each computer. A new device connection can trigger a switch. Startup and removal do not.

</details>

<details>
<summary><strong>Updates, signing and local data</strong></summary>

Before replacing either app, restore displays and quit the Mac and Windows tray apps. Keep your private mapping and rebuild with it. Installing a public Mac download over a custom build removes the embedded mapping. The Mac build is ad-hoc signed and unnotarized. The Windows binary has no Authenticode signature. Verify the source and SHA-256 before opening. See [Apple’s guidance](https://support.apple.com/en-us/102445) if launch is blocked.

Mac preferences use `studio.qiushan.ScreenPilot`. Recovery records and logs live under `~/Library/Application Support/ScreenPilot/`. Pairing keys are kept in Keychain. Windows uses `%APPDATA%\ScreenPilotBridge` for settings and logs, and `%LOCALAPPDATA%\ScreenPilotBridge` for a user install. Settings remain after uninstall.

The USB trigger uses connection metadata. Manual update checks contact GitHub. Optional network diagnostics contact Apple on Mac or Microsoft on Windows. Remove addresses and device identifiers before sharing reports. Never publish a pairing code.

</details>

<p align="center">
  <a href="docs/display-controls.en.md"><img src="docs/images/badges/controls.svg" alt="Display controls" height="32"></a>&nbsp;<a href="docs/hardware-setup.md"><img src="docs/images/badges/hosts.svg" alt="Host setup" height="32"></a>
  <a href="CONTRIBUTING.md"><img src="docs/images/badges/build.svg" alt="Build and test" height="32"></a>&nbsp;<a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-WindowsBridge-source.zip"><img src="docs/images/badges/source.svg" alt="Windows source code" height="32"></a>
  <a href="https://github.com/QiushanHuang/ScreenPilot/actions/workflows/ci.yml"><img src="docs/images/badges/ci.svg" alt="Build history" height="32"></a>&nbsp;<a href="LICENSE"><img src="docs/images/badges/license.svg" alt="License" height="32"></a>
</p>

© 2026 [QiushanHuang](https://github.com/QiushanHuang). All rights reserved for original code and artwork. Display discovery includes [m1ddc](https://github.com/waydabber/m1ddc/tree/04d949794102eb8df01ad3681afff6464a3eede2) under its [MIT license](Vendor/m1ddc/LICENSE).

<p align="center">
  <a href="#chinese"><img src="docs/images/badges/chinese.svg" alt="简体中文" height="32"></a>&nbsp;<a href="#english"><img src="docs/images/badges/top.svg" alt="Back to top" height="32"></a>
</p>

---

<a id="chinese"></a>
<a id="中文"></a>

<h1 align="center">屏幕管家</h1>

<p align="center">
  <a href="#english"><img src="docs/images/badges/english.svg" alt="English" height="32"></a>&nbsp;<a href="#chinese"><img src="docs/images/badges/chinese.svg" alt="简体中文" height="32"></a>
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/tag/v1.11.0"><img src="docs/images/badges/version.svg" alt="v1.11.0" height="32"></a>&nbsp;<a href="docs/releases/v1.11.0.md"><img src="docs/images/badges/notes-zh.svg" alt="更新说明" height="32"></a>
</p>

<p align="center"><strong>菜单栏逐屏调光，一个快捷键恢复多屏布局。</strong><br>
  <sub>Apple Silicon · macOS 14+　 |　 Windows 10/11</sub>
</p>

<p align="center">
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-macOS-arm64.dmg"><img src="docs/images/badges/mac-dmg.svg" alt="下载 Mac DMG 安装包" height="32"></a>&nbsp;<a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-macOS-arm64.zip"><img src="docs/images/badges/mac-zip.svg" alt="下载 Mac ZIP" height="32"></a>
  <a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-Windows.zip"><img src="docs/images/badges/windows.svg" alt="下载 Windows ZIP" height="32"></a>&nbsp;<a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/SHA256SUMS.txt"><img src="docs/images/badges/sha256.svg" alt="SHA-256 校验值" height="32"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/screen-tour-zh.png">
    <img src="docs/images/screen-tour-zh.gif" width="100%" alt="逐屏调光，切换主机，仅用内置屏，再按 ⌃⌥⌘R 恢复多屏布局。">
  </picture>
</p>

<p align="center">
  <a href="docs/images/menu-zh.png"><img src="docs/images/badges/menu-zh.svg" alt="菜单栏滑块" height="32"></a>&nbsp;<a href="docs/images/workspace-zh.png"><img src="docs/images/badges/workspace-zh.svg" alt="主窗口" height="32"></a>
  <a href="docs/images/sleep-zh.png"><img src="docs/images/badges/sleep-zh.svg" alt="睡眠与恢复设置" height="32"></a>&nbsp;<a href="docs/images/screen-tour-zh.png"><img src="docs/images/badges/preview-zh.svg" alt="静态横幅" height="32"></a>
</p>

### 先找到要调的那块屏

1. **安装。** 打开 DMG，把「屏幕管家」拖进「应用程序」，推出磁盘映像后启动。Mac ZIP 里是同一款应用。进入「设置与诊断 → 通用 → 语言」，可以跟随系统，也可以单独选择简体中文或 English。
2. **认屏。** 点「识别屏幕」查看各屏编号，再点布局图里对应的屏幕，直接跳到那一行。同型号的显示器可以从「… → 重命名」分别命名。
3. **从菜单栏调节。** 打开「设置与诊断 → 菜单栏」，选择逐屏、鼠标所在屏幕或合并控制。合并滑块起初显示平均值，拖动后会把可控屏幕调到同一数值。想保存每块屏幕各自的亮度，请在「预设」里点「保存当前场景」。

日常调屏只需要 Mac。**专用的跨主机切换和 USB 联动需要验证共享屏并在本地构建。** 公开安装包的显示器映射为空。

### 黑屏、停止输出和睡眠有什么区别？

| 操作 | 桌面会怎样 | 如何恢复 |
| --- | --- | --- |
| **黑屏** | 用黑色遮罩暂时隐藏画面。窗口留在原处，背光可能仍亮着。 | 点击黑屏即可恢复。未选择保持时，12 秒后自动恢复。 |
| **停止输出** | Mac 移除这块桌面，窗口可能重排。显示器是否待机取决于其他输入和无信号设置。 | 默认 15 秒后恢复，也可以选择「保持停止输出」，稍后手动重连。 |
| **仅用内置屏** | 停止可识别外屏的输出，无法确认身份的外屏只做软件黑屏。 | 按设置的输出恢复方式执行。 |
| **睡眠模式** | 默认把内置屏调到约 6%，外屏停止输出，Mac 继续运行。 | 点「恢复所有屏幕」，重连后恢复各屏进入睡眠前的亮度。 |

恢复入口一直保留在侧栏和菜单栏。快捷键注册成功后，也可以按 **⌃⌥⌘R**。如果执行过硬件休眠或切换了输入源，可能需要用显示器实体按键唤醒或切回。

### 自定义睡眠与恢复

点击「睡眠模式」旁的调节图标，或者进入「设置与诊断 → 睡眠与恢复」。内置屏可以设置 5% 到 100% 的亮度，也能改用纯软件调暗或保持原亮度。外屏可以停止输出、黑屏保留窗口，或者保持原状。

默认按屏幕和接口匹配本次睡眠前的记录，结合当前连接与 HDR 状态选择调光方式。也可以让所有匹配的屏幕跟随内置屏睡眠前的亮度，统一调到指定百分比，或只恢复画面、保留当前硬件背光。睡眠记录只在本次会话中使用，不改动 macOS 的环境光设置。

<details>
<summary><strong>亮度、音量和键盘排查</strong></summary>

- **百分比变了，画面没变。** 在「亮度方式」中为这块屏选择「软件调暗」。部分画面模式会接受背光数值，却不改变画面。第三方 HDR 外屏默认软件调暗，100% 表示移除调暗层。
- **没有音量或对比度滑块。** 在「逐屏控制」里检测，再到「诊断」看读数。确认显示器已开启 DDC/CI。转接器可能传递视频，却无法传递控制命令。各项功能是否可用取决于设备。
- **键盘按键没有反应。** 标准媒体键需要 macOS 辅助功能权限，自定义快捷键可单独使用。请先退出 MonitorControl，避免重复接管。声音设备支持原生音量时，标准音量键仍由系统处理。

</details>

<details>
<summary><strong>在 Mac 和 Windows 之间切换</strong></summary>

Mac 接 HDMI 1，Windows 接 HDMI 2。先用显示器按键确认两路输入。Windows 端需要 .NET Framework 4.8。完整解压 ZIP，双击 `ScreenPilotBridge.exe`，选中共享屏并试用本机切源按钮。首次设置和「配对与设置」里都可以切换语言。

需要从 Mac 切换主机或用 USB 联动时，请按下方「主机切换指南」登记唯一的共享屏，构建带映射的 Mac 版。在同一局域网使用 SP1 配对码连接两端。手动双向切换成功后，再分别选择共享键盘或鼠标。新设备接入时可以触发切换，启动和拔出时不会切换。

</details>

<details>
<summary><strong>升级、签名与本地数据</strong></summary>

替换前请恢复屏幕，退出 Mac 应用和 Windows 托盘程序。定制版请保留私人映射并用新源码重建。直接安装公开版会失去应用包内的映射。Mac 版使用临时签名，未经 Apple 公证。Windows 版没有 Authenticode 签名。打开前请核对来源和 SHA-256，遇到系统拦截可查阅 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。

Mac 偏好域为 `studio.qiushan.ScreenPilot`，恢复记录和日志保存在 `~/Library/Application Support/ScreenPilot/`，配对密钥存于钥匙串。Windows 配置与日志保存在 `%APPDATA%\ScreenPilotBridge`，当前用户安装目录为 `%LOCALAPPDATA%\ScreenPilotBridge`。卸载时默认保留设置。

USB 联动只读取接入信息。手动检查更新会连接 GitHub。按需发起的网络诊断会访问 Apple 或 Microsoft。分享报告前检查设备标识和网络地址，请勿公开配对码。

</details>

<p align="center">
  <a href="docs/display-controls.md"><img src="docs/images/badges/controls-zh.svg" alt="屏幕控制指南" height="32"></a>&nbsp;<a href="docs/hardware-setup.md"><img src="docs/images/badges/hosts-zh.svg" alt="主机切换指南" height="32"></a>
  <a href="CONTRIBUTING.md"><img src="docs/images/badges/build-zh.svg" alt="构建与测试" height="32"></a>&nbsp;<a href="https://github.com/QiushanHuang/ScreenPilot/releases/download/v1.11.0/ScreenPilot-1.11.0-WindowsBridge-source.zip"><img src="docs/images/badges/source-zh.svg" alt="Windows 源码" height="32"></a>
  <a href="https://github.com/QiushanHuang/ScreenPilot/actions/workflows/ci.yml"><img src="docs/images/badges/ci-zh.svg" alt="构建记录" height="32"></a>&nbsp;<a href="LICENSE"><img src="docs/images/badges/license-zh.svg" alt="使用许可" height="32"></a>
</p>

© 2026 [QiushanHuang](https://github.com/QiushanHuang)。原创代码和图形保留所有权利。设备发现使用 [m1ddc](https://github.com/waydabber/m1ddc)，遵循其 [MIT 许可](Vendor/m1ddc/LICENSE)。

<p align="center">
  <a href="#english"><img src="docs/images/badges/top-zh.svg" alt="回到顶部" height="32"></a>
</p>
