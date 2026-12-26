import DisplayCore
import Foundation

extension DisplayStore {
    func canSwitchToWindows(_ display: DisplayModel, disconnect: Bool) -> Bool {
        guard !display.isDisconnected, !display.busy, !scanning, !connectionBusy, !hostSwitchBusy,
            sharedDisplays.contains(where: { $0 === display })
        else { return false }
        return !disconnect || (!connectionRecoveryFailed && supportsDisconnect(display) && liveKeys.count > 1)
    }
    func canSwitchToMac(_ display: DisplayModel) -> Bool {
        windowsBridge.paired && !windowsBridge.paused && !hostSwitchBusy && !connectionBusy && !display.busy
            && sharedDisplays.count == 1 && sharedDisplays.first === display
    }

    func switchToWindows(_ display: DisplayModel, mode: HostLayoutMode, automatic: Bool = false) async {
        guard canSwitchToWindows(display, disconnect: mode == .disconnect) else { return }
        let session = controlSession
        let arrival = automationSession
        if automatic && arrival == nil { return }
        let createdLease = mode == .disconnect && connection.directory == nil
        hostSwitchBusy = true
        defer { hostSwitchBusy = false }
        if mode == .disconnect {
            do { try await connection.prepare() } catch {
                display.issueText = InterfaceMessage(error: error)
                if createdLease && !connectionRecoveryFailed { restoreLease() }
                return
            }
        }
        guard session == controlSession, !Task.isCancelled,
            !automatic || (arrival != nil && arrival == automationSession),
            !scanning, !display.isDisconnected, !connectionBusy,
            sharedDisplays.contains(where: { $0 === display }),
            await send("input", value: 18, to: display)
        else {
            if createdLease { restoreLease() }
            return
        }
        if mode == .disconnect {
            for _ in 0..<40 where scanning && session == controlSession {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard session == controlSession else { return }
            if let target = displays.first(where: { $0.key == display.key }) {
                await disconnect(target, fromHost: true)
            }
            if !connectionUUIDs.contains(display.key.uuid) {
                bannerText = InterfaceMessage("Switch command sent. Couldn’t stop Mac output.", "已发送切源命令，但未能停止 Mac 输出")
                if createdLease { restoreLease() }
            }
        }
    }
    func waitForStableLayout(_ display: DisplayModel, operation: String, valid: () -> Bool = { true }) async throws {
        var readiness = LayoutReadiness()
        let deadline = ProcessInfo.processInfo.systemUptime + 25
        ControlTrace.log("layout_wait_begin", operation: operation, fields: ["target": display.key.uuid])
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            guard valid() else { throw CancellationError() }
            if connectionRecoveryFailed { throw HardwareFailure("Couldn’t restore the layout. No input command was sent.", "显示布局恢复失败，未发送切回命令") }
            let snapshots = try await connection.snapshot()
            let recovering =
                connectionBusy || scanning || connectionPreview
                || (connection.directory != nil && connectionUUIDs.isEmpty)
            if readiness.observe(
                snapshots, target: display.key.uuid, busy: recovering, uptime: ProcessInfo.processInfo.systemUptime)
            {
                ControlTrace.log(
                    "layout_ready", operation: operation,
                    fields: ["target": display.key.uuid, "onlineCount": snapshots.count])
                return
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw HardwareFailure("The display connection is not stable. Restore the layout before switching back.", "显示连接尚未稳定，未发送切回命令。请先恢复显示布局")
    }
    func switchToMac(_ display: DisplayModel, source: String = "manual") async {
        guard canSwitchToMac(display) else { return }
        let pairing = windowsBridge.pairingSession
        let input = inputAutomation.session
        let session = controlSession
        let automatic = source != "manual"
        let current: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.controlSession == session && self.windowsBridge.pairingSession == pairing
                && !self.windowsBridge.paused
                && (!automatic || (self.inputAutomation.enabled && self.inputAutomation.session == input))
        }
        let operation = UUID().uuidString
        hostSwitchBusy = true
        defer { hostSwitchBusy = false }
        ControlTrace.log(
            "return_requested", operation: operation,
            fields: [
                "source": source, "target": display.key.uuid, "disconnected": display.isDisconnected,
                "mode": defaults?.string(forKey: "host.layoutMode") ?? "keep",
            ])
        if display.isDisconnected || connectionUUIDs.contains(display.key.uuid) {
            ControlTrace.log("reconnect_begin", operation: operation)
            guard await restoreDisconnected(display) else {
                ControlTrace.log("reconnect_failed", operation: operation)
                if automatic { inputAutomation.statusText = InterfaceMessage("Reconnection failed. No input command was sent.", "重新连接失败，未发送切回命令") }
                return
            }
        }
        display.commandBusy = true
        display.error = nil
        defer { display.commandBusy = false }
        do {
            display.actionText = InterfaceMessage("Waiting for the layout to settle…", "等待显示布局稳定…")
            try await waitForStableLayout(display, operation: operation, valid: current)
            let maySend: @MainActor () -> Bool = { [weak self] in
                guard let self, current(), !self.scanning, !self.connectionBusy,
                    !self.connectionRecoveryFailed, self.sharedDisplays.count == 1,
                    let target = self.sharedDisplays.first, !target.isDisconnected
                else { return false }
                return OutputTarget(target.key) == OutputTarget(display.key)
                    && (!automatic || self.inputAutomation.triggerPresent)
            }
            guard maySend() else { throw CancellationError() }
            ControlTrace.log("bridge_send_begin", operation: operation)
            try await windowsBridge.returnToMac(while: maySend)
            ControlTrace.log("bridge_command_sent", operation: operation)
            let message = InterfaceMessage("Windows requested the Mac input. Check the picture.", "Windows 已发送切回 Mac 的命令，请观察屏幕")
            display.actionText = message
            if maySend() { sharedDisplays.first?.actionText = message }
            if automatic && current() { inputAutomation.statusText = message }
        } catch {
            let message = error is CancellationError ? InterfaceMessage("Switching stopped. Check the connection and picture.", "切换已中止，请确认当前连接和画面") : InterfaceMessage(error: error)
            display.actionNote = nil
            display.issueText = message
            if automatic && current() { inputAutomation.statusText = message }
            ControlTrace.log("return_failed", operation: operation, fields: ["error": message.text])
        }
    }

    func switchToMacOffline(_ display: DisplayModel, source: String) async {
        guard !hostSwitchBusy, !connectionBusy, !verifiedInputs(for: display).isEmpty else {
            inputAutomation.statusText = InterfaceMessage("Ignored this connection while the local switch was busy.", "本地切换忙，已忽略本次接入")
            return
        }
        hostSwitchBusy = true
        defer { hostSwitchBusy = false }
        let operation = UUID().uuidString
        ControlTrace.log(
            "offline_return_requested", operation: operation,
            fields: ["source": source, "network": false, "target": display.key.uuid])
        if display.isDisconnected || connectionUUIDs.contains(display.key.uuid) {
            guard await restoreDisconnected(display) else { return }
        }
        display.commandBusy = true
        defer { display.commandBusy = false }
        do {
            try await waitForStableLayout(display, operation: operation)
            guard ControlPolicy.canWrite(display.key, among: liveKeys) else {
                throw HardwareFailure("The target display’s identity changed.", "目标显示器标识已改变")
            }
            // Explicit local-only route. No WindowsBridge or network fallback.
            _ = try await hardware.call("set", key: display.key, feature: "input", value: 17)
            display.actionText = InterfaceMessage("HDMI 1 requested locally. Check the picture.", "已从本机发送 HDMI 1 · 实际切回待观察")
            inputAutomation.statusText = InterfaceMessage("Offline request sent. If the picture didn’t switch, this connection may be incompatible.", "离线请求已发送；若画面未切回，表示该硬件路径仍不兼容")
            ControlTrace.log("offline_command_sent", operation: operation, fields: ["network": false])
        } catch {
            display.issueText = InterfaceMessage(error: error)
            inputAutomation.statusText = InterfaceMessage(error: error)
            ControlTrace.log(
                "offline_return_failed", operation: operation, fields: ["error": error.localizedDescription])
        }
    }
}
