# Share a display between Mac and Windows · 共享显示器配置

Follow this guide only for the dedicated Mac host buttons or USB switching. The public Mac build includes no monitor identities. Pairing alone does not choose a physical output. Keep a way to select both inputs with the display’s own buttons.

只有 Mac 上专用的主机切换按钮和 USB 联动需要以下步骤。只调亮度、黑屏或停止输出，可以直接使用公开包。配对只确认另一台电脑的身份。显示器映射决定哪块屏幕可以接收切源命令。

## 1. Check the connections · 先验证接线

- Connect Mac to **HDMI 1** and Windows to **HDMI 2** on the same external display. Enable **DDC/CI**. Confirm that both inputs work and you can switch back manually.
- On Windows 10 or 11 with .NET Framework 4.8, extract the whole [Windows package](https://github.com/QiushanHuang/ScreenPilot/releases/latest) and open `ScreenPilotBridge.exe`. Select that display. Check the local buttons before pairing. After sending a command, confirm the actual picture.

同一块共享屏上，Mac 接 HDMI 1，Windows 接 HDMI 2。开启 DDC/CI，先用显示器实体按键确认两路输入和切回方法。解压 Windows 完整包，启动 `ScreenPilotBridge.exe`，选择共享屏幕。先试 Windows 本机的切源按钮。命令已发送只代表发出了请求，需要观察画面。若无法可靠切回，请保持自动切换关闭。

## 2. Map one monitor on the Mac · 在 Mac 上登记一块共享屏

Use the [Mac build environment](../CONTRIBUTING.md). In the project root, list connected devices without changing display state. 在项目根目录执行以下只读识别操作。

```sh
./scripts/build-helper.sh
.build/native/DisplayBridge list
```

Create `Config/VerifiedInputs.json` from the empty `Config/VerifiedInputs.example.json`. Keep an existing private file if you already have one. Fill in the exact `uuid` and `location` from the selected monitor. Only use a route you have tested yourself.

首次配置时，在 `Config` 下新建 `VerifiedInputs.json`。已有文件请先备份。填入自己的目标显示器对应的完整 UUID 和接口路径。下方占位文字不能直接使用。数值 18 表示 HDMI 2。

```json
[
  {
    "uuid": "REPLACE_WITH_YOUR_DISPLAY_UUID",
    "location": "REPLACE_WITH_YOUR_EXACT_IOREGISTRY_LOCATION",
    "value": 18,
    "label": "Windows"
  }
]
```

Restore your displays, quit ScreenPilot and build with that file. 先恢复屏幕并退出旧版，再生成自用应用。

```sh
SCREENPILOT_VERIFIED_INPUTS=Config/VerifiedInputs.json ./scripts/build-app.sh
open dist/屏幕管家.app
```

Keep this file and the resulting app private. A release download has an empty map. Repeat the local build on upgrade and check the mapping again after changing cables or ports.

映射文件和生成的应用包含你的设备标识，请勿公开。更新自用版时，请用新源码和自己的映射重建。换线、换接口后重新验证。映射不能保证该屏的背光、电源或反向切换都可用。

## 3. Pair and test · 配对和双向测试

1. In the Windows tray, open **配对与设置 → 配置网络配对**. Choose the network adapter on the Mac’s LAN and enter the Mac’s private IPv4 address. Save, quit from the tray, reopen and copy the SP1 pairing code.
2. On the Mac, open **设置与诊断 → USB 与配对**. Paste the code, save and test. Never post the code or leave it visible in a screenshot.
3. On **主机切换**, try both directions. Choose **保持连接** to leave the Mac desktop in place or **断开 Mac 输出** if you want windows to move back to the remaining Mac screens. Reconnection can take time.

Windows 端从托盘打开「配对与设置 → 配置网络配对」，选择与 Mac 同网的网卡并输入 Mac 的局域网 IPv4。保存后从托盘退出，重新启动，再复制 SP1 配对码。Mac 进入「设置与诊断 → USB 与配对」保存并测试连接。配对码含密钥，请勿分享。

在「主机切换」先测试双向切换。保持连接时，Mac 上的窗口可能仍在已经切走的屏幕上。断开输出时，Mac 的窗口可能重排，切回时需要先重连。手动与 USB 切换使用相同的选项。

## 4. Enable USB switching · 需要时再打开 USB 联动

The companion targets a single display. Multiple matches disable return-to-Mac and USB switching. With both apps running, choose the shared keyboard or mouse interface on both computers. A new attachment triggers switching after a short stability check, with a five-second cooldown. Startup, removal and waking a permanently attached wireless receiver may produce no new attachment.

Windows 伴侣一次只选择一块共享屏。Mac 同时匹配多块时会停用切回 Mac 和 USB 联动。两端都先关闭自动切换，操作 USB 切换器，找到随操作消失和出现的接口，再分别选中接口、设置接入条件并开启联动。接入 Mac 对应 HDMI 1，接入 Windows 对应 HDMI 2。启动和拔出不会切换，接入后需通过稳定性检查，切换后有 5 秒冷却。

After an address change, reconnect on the same LAN using the existing key. If rediscovery fails, check the adapter, Windows process and firewall settings, then use the address update in **USB 与配对**. See the [Windows guide](../WindowsBridge/使用说明.md) for local controls and diagnostics.

若局域网地址变化后无法重连，检查网卡、Windows 托盘进程和防火墙，再到「USB 与配对」验证新地址。断网时请用本机按钮或显示器实体按键。切屏请求超时后，请先确认画面，避免重复发送。
