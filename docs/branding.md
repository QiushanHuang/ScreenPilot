# ScreenPilot identity · 品牌图形

Two overlapping displays represent one shared workspace. The navigation cursor represents choosing where that workspace appears. Mint (`#78e8c4`), muted teal (`#36756e`) and charcoal (`#121a21`) follow the application's existing palette.

双屏代表共享工作空间，指向标记代表主动选择输出位置；保留应用原有薄荷绿、青绿与深炭色。

- Editable vector: [logo.svg](images/logo.svg)
- README raster: [logo.png](images/logo.png)
- English tour: [GIF](images/screen-tour.gif) · [still](images/screen-tour.png)
- 中文演示：[GIF](images/screen-tour-zh.gif) · [静态图](images/screen-tour-zh.png)
- Local navigation badges: [SVG files](images/badges) · [generator](../scripts/render-readme-badges.py)
- macOS icon generator: [make-icon.swift](../scripts/make-icon.swift)
- Theme-aware, transparent in-app mark: [BrandMark.swift](../Sources/ScreenPilot/BrandMark.swift)
- Windows multi-resolution icon: [ScreenPilot.ico](../WindowsBridge/ScreenPilot.ico)

## README tour · 循环横幅

The [AppKit renderer](../scripts/render-screen-tour.swift) draws all three devices, the landscapes, lettering and interactions at double resolution. Only the chosen display changes when the brightness thumb moves. The four chapters share the same camera and desk. The final key press returns the monitors to the opening frame.

On macOS with a Swift toolchain and ImageMagick 7, run `./scripts/render-screen-tour.sh`. It renders into `.build/screen-tour`, uses one palette and encodes changed areas in batches. The 1440 × 320 animation runs at 25 fps for 352 frames (14.08 seconds) and loops indefinitely. The English and Chinese editions share one timeline and have independent text. Each full-color PNG is also the reduced-motion alternative. Run `python3 scripts/render-readme-badges.py` after changing `VERSION` or a badge. The badges, screenshots and animations stay in the repository. Packaged guides use text links and contain no embedded remote images.

动画展示逐屏调光、切换主机、仅用内置屏和快捷键恢复。插画只演示操作结果。实际界面示例来自 [SwiftUI 模拟屏幕测试](../Tests/ScreenPilotTests/DashboardRenderingTests.swift)，使用虚构名称和设备标识。横幅不需要录屏或加载外部素材。

The icon is bundled in both desktop binaries. Copyright © 2026 QiushanHuang (Qiushan). See the [project license](../LICENSE).
