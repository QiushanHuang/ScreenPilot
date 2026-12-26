# Development · 开发

Original project materials are all rights reserved. Discuss licensing and contributions with [QiushanHuang](https://github.com/QiushanHuang) before submitting code.

## Local build · 本地构建

Use an Apple Silicon Mac, the Xcode command line tools with Swift 6 or later, and Python 3. The app targets macOS 14+. Windows builds also need the .NET 8 SDK and .NET Framework 4.8 reference assemblies. A Mac-only build includes the Windows sources. Build the companion first if you want its executable embedded.

```sh
git clone https://github.com/QiushanHuang/ScreenPilot.git
cd ScreenPilot
swift test -c release
./scripts/build-app.sh
open dist/屏幕管家.app
```

The default build uses an empty monitor map. See the [hardware guide](docs/hardware-setup.md) for a private build. Do not distribute a mapped app.

## Checks / 检查

```sh
swift test -c release
python3 scripts/test-recovery-guard.py "$(swift build -c release --show-bin-path)/ConnectionGuard"
./scripts/build-helper.sh
dotnet build WindowsBridge/ScreenPilotBridge.csproj -c Release
DOTNET_HOST_PATH="$(command -v dotnet)" python3 scripts/test-windows-core.py
python3 scripts/package-windows-ready.py
python3 scripts/package-windows-bridge.py
python3 -m unittest discover -s Tests -p 'test_*.py'
./scripts/build-app.sh
```

For offscreen review on a Mac, run `SCREENPILOT_SNAPSHOT_DIR="$PWD/.build/screens" swift test -c release --filter DashboardRenderingTests`. The simulated store uses fake display identities and no live observer, keychain access, remote bridge or visible overlays. The interaction fixture exercises the application window and its scroll content in separate offscreen hosts. The guard test uses a temporary helper and a dummy lease.

The opt-in `python3 scripts/test-bridge-protocol.py` needs a private IPv4 address on en0. Add `--full-release` to run the entire Release suite with the bridge and offscreen rendering enabled. It opens a temporary local fixture on port 43872, accepting only requests from that same address. The Windows core tests use an ephemeral loopback port. Neither test contacts a paired computer. See the [interaction and performance notes](docs/interaction-and-performance.md) for measurement procedures and limits.

Swift checks cover mapping, brightness policy, recovery, output presets, USB arrivals, layout readiness and protocol rules. Native C tests cover DDC packets and control safety. Windows core tests exercise production protocol/arrival logic without Win32 hardware. Integration tests that require a local fixture are skipped unless that fixture is running.

Run `python3 scripts/measure-interface.py --runs 5` on a quiet Mac to benchmark the menu and settings. The optional `--against /path/to/checkout` accepts a compatible checkout with the same fixture API. It alternates the run order and saves local process measurements under `.build/ui-cost`. Build and warm-up times are excluded. Use a separate permissioned test to examine physical displays.

Do not run `--ui-smoke`, `--connection-smoke` or `--connection-group-smoke` in routine CI. They manipulate physical displays. Explicit test targets are required through `SCREENPILOT_SMOKE_TARGET` or three comma-separated UUIDs in `SCREENPILOT_SMOKE_TARGETS`. Hardware results need a human observer and a working physical recovery path.

公共提交不要包含本机配置、配对码、设备清单、诊断报告、构建缓存或用户数据。`Config/VerifiedInputs.json` 被 Git 忽略；发布使用空示例映射。硬件测试必须单独明确范围，不得将 API 返回成功写成真实屏幕成功。

Report OS version, application version, monitor model and cabling when filing an issue. Redact addresses and device identifiers. Never attach pairing secrets.

## Distribution checks · 发布检查

Keep `VERSION`, Windows assembly metadata, user guides, both README download lists and the release note in sync. Rebuild both platforms and run the checks above. The [banner script](docs/branding.md) is needed only when the illustration changes.

`./scripts/package-release.sh` builds locally. It requires a fresh directory, a matching Windows executable and an empty example mapping. It does not publish. For another build, choose a fresh `SCREENPILOT_RELEASE_DIR`. Inspect both copies of the app, verify their signatures, mount the DMG read-only and compare the nested Windows ZIP to the release source bundle. Publish only the four versioned archives and `SHA256SUMS.txt`. Private mappings, test reports, backups and staging folders stay local.
