import DisplayCore
import SwiftUI

struct RecoveryPicker: View {
    @Binding var mode: OutputRecoveryMode
    var compact = false
    var body: some View {
        let picker = Picker(L("Restore output", "恢复方式"), selection: $mode) {
            Text(L("After 15 seconds", "15 秒后恢复")).tag(OutputRecoveryMode.preview)
            Text(L("Manually", "手动恢复")).tag(OutputRecoveryMode.manual)
        }.labelsHidden().fixedSize()
        if compact { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
    }
}

struct OutputPresetPanel: View {
    @ObservedObject var store: DisplayStore
    @State private var editing: OutputPreset?
    @State private var creatingScene = false
    @State private var deletion: Deletion?

    private enum Deletion {
        case output(OutputPreset)
        case scene(DisplayScene)
        var name: String {
            switch self {
            case .output(let preset): preset.name
            case .scene(let scene): scene.name
            }
        }
    }

    var body: some View {
        let canSaveScene = !store.sceneDisplays.isEmpty
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 5) {
                    Text(L("Stop Output", "停止输出")).font(.title3.weight(.semibold))
                    InfoTip(
                        title: L("Stop Output Presets", "停止输出预设"),
                        message: L(
                            "Stop Mac output to selected displays. The desktop may rearrange. Keep at least one display active.",
                            "停止选定屏幕的 Mac 输出，桌面可能重新排列。至少保留一块正在输出的屏幕。"))
                    Spacer()
                    Button {
                        editing = OutputPreset(name: "", targets: [], recovery: store.outputRecovery)
                    } label: {
                        Label(L("New Preset", "新建预设"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent).disabled(store.scanning || store.displays.count < 2)
                }
                if store.displays.contains(where: \.builtIn) {
                    PresetRow(icon: "laptopcomputer", title: L("Laptop Only", "仅用内置屏"), detail: internalSummary) {
                        Button(L("Stop External Output", "停止外屏输出")) { Task { await store.onlyBuiltIn() } }.disabled(
                            !store.canUseOnlyBuiltIn)
                    }
                }
                if store.outputPresets.isEmpty && !store.displays.contains(where: \.builtIn) {
                    placeholder(
                        L("Choose which displays to stop and save frequently used combinations.", "选择要停止输出的屏幕，保存常用组合。"))
                }
                if store.displays.count < 2 && !store.scanning {
                    Text(L("Connect a second display to create a Stop Output preset.", "连接第二块屏幕后可新建停止输出预设。"))
                        .font(.callout).foregroundStyle(AppPalette.secondary)
                }
                ForEach(store.outputPresets) { preset in
                    outputRow(preset)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 5) {
                    Text(L("Brightness & Blackout", "亮度与黑屏")).font(.title3.weight(.semibold))
                    InfoTip(
                        title: L("Brightness & Blackout Scenes", "亮度与黑屏场景"),
                        message: L(
                            "Save the current brightness and blackout state. Applying a scene preserves your desktop layout, input sources and display power.",
                            "保存当前亮度与黑屏状态。应用时保留桌面，不切换输入源或电源。"))
                    Spacer()
                    Button {
                        creatingScene = true
                    } label: {
                        Label(L("Save Current Scene", "保存当前场景"), systemImage: "plus")
                    }
                    .disabled(store.outputBusy || !canSaveScene)
                }
                if store.scenes.isEmpty {
                    placeholder(
                        !canSaveScene && !store.scanning
                            ? L("No displays can be identified yet.", "暂时没有能确认身份的屏幕。")
                            : L(
                                "Set brightness or Blackout in Displays, then save a scene here.",
                                "在显示器页调好亮度或黑屏后，可在这里保存。"))
                }
                ForEach(store.scenes) { scene in
                    let matches = store.applicableEntries(in: scene)
                    PresetRow(
                        icon: "sun.max", title: scene.name,
                        detail: sceneSummary(scene, matched: matches), warning: matches.count < scene.entries.count
                    ) {
                        Button(L("Apply Scene", "应用场景")) { store.apply(scene) }
                            .accessibilityLabel(L("Apply scene \(scene.name)", "应用场景 \(scene.name)"))
                            .disabled(store.outputBusy || matches.isEmpty)
                        Button {
                            deletion = .scene(scene)
                        } label: {
                            Image(systemName: "trash").frame(width: 24)
                        }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .accessibilityLabel(L("Delete scene \(scene.name)", "删除场景 \(scene.name)")).help(
                            L("Delete scene", "删除场景"))
                    }
                }
            }
        }
        .controlSize(.large)
        .sheet(item: $editing) { preset in
            PresetEditor(store: store, preset: preset)
        }
        .sheet(isPresented: $creatingScene) { SceneEditor(store: store) }
        .alert(
            L("Confirm deletion?", "确认删除？"),
            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
            presenting: deletion
        ) { item in
            Button(L("Delete", "删除"), role: .destructive) {
                switch item {
                case .output(let preset): store.deleteOutputPreset(preset.id)
                case .scene(let scene): store.deleteScene(scene.id)
                }
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: { item in
            Text(
                L(
                    "“\(item.name)” will be permanently deleted. You can’t undo this. Your current display settings will stay the same.",
                    "「\(item.name)」将永久删除，无法撤销。当前屏幕状态不会改变。"))
        }
    }

    private var internalSummary: String {
        guard store.canUseOnlyBuiltIn else {
            if !store.liveDisplays.contains(where: \.builtIn) { return L("Built-in display inactive", "内置屏未在输出") }
            return store.outputBusy
                ? L("Waiting for displays", "等待屏幕就绪") : L("Only the built-in display is active", "当前已仅使用内置屏")
        }
        let fallback = store.liveDisplays.contains { !$0.builtIn && !store.supportsDisconnect($0) }
        let recovery =
            store.outputRecovery.automaticallyRestores
            ? L("Restore after 15 seconds", "15 秒后恢复输出") : L("Restore manually", "手动恢复")
        return
            (fallback
            ? L("Unidentified external displays use software blackout", "未识别的外屏使用软件黑屏")
            : L("The desktop may rearrange", "桌面可能重新排列")) + "  ·  " + recovery
    }

    private func outputRow(_ preset: OutputPreset) -> some View {
        let pending = Result { try store.pendingTargets(preset) }
        let targets = (try? pending.get()) ?? []
        let detail: String
        let warning: Bool
        switch pending {
        case .failure(let error):
            detail = error.localizedDescription
            warning = true
        case .success:
            let names = targets.compactMap { key in store.displays.first { $0.key == key }?.title }.joined(
                separator: L(", ", "、"))
            let remaining = max(0, store.liveDisplays.count - targets.count)
            detail =
                targets.isEmpty
                ? L("Output already stopped for the selected displays", "所选屏幕已停止输出")
                : L("Stop output to \(names)  ·  Keep \(remaining) active", "停止 \(names)  ·  保留 \(remaining) 块")
                    + (preset.recovery.automaticallyRestores
                        ? L("  ·  Restore after 15 seconds", "  ·  15 秒后恢复") : L("  ·  Restore manually", "  ·  手动恢复"))
            warning = false
        }
        return PresetRow(icon: "rectangle.stack", title: preset.name, detail: detail, warning: warning) {
            Button(L("Run Preset", "执行预设")) { Task { await store.applyOutputPreset(preset) } }
                .accessibilityLabel(L("Run preset \(preset.name)", "执行预设 \(preset.name)")).disabled(
                    store.outputBusy || targets.isEmpty)
            Menu {
                Button(L("Edit Preset…", "编辑预设…")) { editing = preset }
                Button(L("Delete Preset…", "删除预设…"), role: .destructive) { deletion = .output(preset) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17)).frame(width: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(L("Options for preset \(preset.name)", "\(preset.name)的预设选项")).help(
                L("Preset options", "预设选项"))
        }
    }

    private func sceneSummary(_ scene: DisplayScene, matched: [(SceneEntry, DisplayModel)]) -> String {
        guard !matched.isEmpty else { return L("No matching displays or brightness modes", "没有匹配的屏幕或亮度方式") }
        let items = matched.map { entry, d in
            d.title
                + (entry.blackedOut
                    ? L(" Blackout", " 黑屏")
                    : d.tuning.brightness.enabled
                        ? " \(Int(entry.brightness.rounded()))%" : L(" Keep brightness", " 保留亮度"))
        }
        let skipped = scene.entries.count - matched.count
        let summary = items.joined(separator: "  ·  ")
        guard skipped > 0 else { return summary }
        return L(skipped == 1 ? "Skip 1 display" : "Skip \(skipped) displays", "跳过 \(skipped) 块") + "  ·  " + summary
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(AppPalette.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).panel()
    }
}

private struct PresetRow<Actions: View>: View {
    let icon: String
    let title: String
    let detail: String
    var warning = false
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 21)).frame(width: 42, height: 42)
                .foregroundStyle(AppPalette.accent).background(AppPalette.tint, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).lineLimit(1).help(title)
                Text(detail).font(.callout).foregroundStyle(warning ? AppPalette.warning : AppPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) { actions }.fixedSize()
        }.padding(17).panel()
    }
}

struct PresetEditor: View {
    @ObservedObject var store: DisplayStore
    let editingID: UUID?
    @State private var name: String
    @State private var selected: Set<OutputTarget>
    @State private var recovery: OutputRecoveryMode
    @Environment(\.dismiss) private var dismiss

    init(store: DisplayStore, preset: OutputPreset) {
        self.store = store
        self.editingID = store.outputPresets.contains { $0.id == preset.id } ? preset.id : nil
        _name = State(initialValue: preset.name)
        _selected = State(initialValue: Set(preset.targets))
        _recovery = State(initialValue: preset.recovery)
    }

    private var known: Set<OutputTarget> { Set(store.displays.map { OutputTarget($0.key) }) }
    private var selectionSummary: (text: String, invalid: Bool) {
        guard !selected.isEmpty else { return (L("Keep at least one display active.", "至少保留一块正在输出的屏幕。"), false) }
        do {
            let targets = try store.pendingTargets(
                OutputPreset(name: name, targets: Array(selected), recovery: recovery))
            let remaining = store.liveDisplays.count - targets.count
            let summary =
                targets.isEmpty
                ? L("Output already stopped for the selected displays", "选中的屏幕已停止输出")
                : L(
                    targets.count == 1
                        ? "Stop output to 1 display and keep \(remaining) active"
                        : "Stop output to \(targets.count) displays and keep \(remaining) active",
                    "将停止 \(targets.count) 块，保留 \(remaining) 块")
            return (L("\(summary). Run the preset manually after saving.", "\(summary)。保存后需手动执行。"), false)
        } catch { return (error.localizedDescription, true) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(editingID == nil ? L("New Stop Output Preset", "新建停止输出预设") : L("Edit Stop Output Preset", "编辑停止输出预设"))
                .font(.title2.bold())
            TextField(L("Preset name", "预设名称"), text: $name).textFieldStyle(.roundedBorder).accessibilityLabel(
                L("Preset name", "预设名称"))
            Text(L("Choose where to stop output", "选择要停止输出的屏幕")).font(.headline)
            Text(L("macOS may rearrange windows when you run the preset.", "执行时 Mac 可能重新排列窗口。")).font(.callout)
                .foregroundStyle(AppPalette.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(store.displays, id: \.key) { d in
                        let target = OutputTarget(d.key)
                        let available = store.supportsDisconnect(d)
                        Toggle(
                            isOn: Binding(
                                get: { selected.contains(target) },
                                set: { checked in
                                    if checked { selected.insert(target) } else { selected.remove(target) }
                                })
                        ) {
                            HStack {
                                Text("\(d.number) · \(d.title)").lineLimit(1).truncationMode(.middle).help(d.title)
                                Spacer()
                                Text(
                                    !available
                                        ? L("Unknown display", "无法确认屏幕身份")
                                        : d.isDisconnected
                                            ? L("Output stopped", "已停止输出")
                                            : d.builtIn ? L("Built-in", "内置屏") : L("External", "外接屏")
                                )
                                .font(.callout).foregroundStyle(AppPalette.secondary).fixedSize()
                            }
                        }
                        .toggleStyle(.checkbox).disabled(!available && !selected.contains(target))
                    }
                }.padding(4)
            }.frame(height: CGFloat(min(6, max(1, store.displays.count))) * 34)
            if !selected.isSubset(of: known) {
                Button(L("Remove missing displays and changed connections", "清除缺失或接口已变更的屏幕")) {
                    selected.formIntersection(known)
                }
            }
            HStack {
                Text(L("Restore output", "恢复方式"))
                InfoTip(
                    title: L("Restore output", "恢复方式"),
                    message: L(
                        "Manual mode keeps output off until you reconnect it or quit ScreenPilot. Running the preset changes your desktop layout. The restore setting also applies to other stopped outputs.",
                        "手动恢复会保持关闭，直至手动重连或退出。执行预设会改变桌面布局，恢复方式也会应用于其他已停止的输出。"))
                Spacer()
                RecoveryPicker(mode: $recovery)
            }
            let summary = selectionSummary
            ActionMessage(text: summary.text, warning: summary.invalid)
            HStack {
                Spacer()
                Button(L("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save Preset", "保存预设")) {
                    if store.saveOutputPreset(name: name, targets: selected, recovery: recovery, replacing: editingID) {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(
                    selected.isEmpty || summary.invalid || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || store.outputBusy)
            }
        }
        .padding(26).frame(width: 506).tint(AppPalette.accent)
    }
}

struct SceneEditor: View {
    @ObservedObject var store: DisplayStore
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Save Current Scene", "保存当前场景")).font(.title2.bold())
            TextField(L("Scene name, e.g. Night Reading", "场景名称，例如夜间阅读"), text: $name).textFieldStyle(.roundedBorder)
                .accessibilityLabel(L("Scene name", "场景名称"))
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.sceneDisplays, id: \.key) { d in
                        SceneDisplaySummary(display: d)
                    }
                }
            }
            .frame(height: CGFloat(min(7, max(1, store.sceneDisplays.count))) * 30)
            if store.sceneDisplays.count < store.liveDisplays.count {
                ActionMessage(text: L("Unidentified displays will be excluded.", "无法确认身份的屏幕不会保存。"), warning: true)
            }
            HStack {
                Spacer()
                Button(L("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save Scene", "保存场景")) { if store.saveScene(name: name) { dismiss() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.outputBusy
                            || store.sceneDisplays.isEmpty)
            }
        }.padding(26).frame(width: 450).tint(AppPalette.accent)
    }
}

private struct SceneDisplaySummary: View {
    @ObservedObject var display: DisplayModel
    var body: some View {
        HStack {
            Text("\(display.number) · \(display.title)").lineLimit(1).truncationMode(.middle).help(display.title)
            Spacer()
            Text(
                (display.shade.blackedOut ? L("Blackout  ·  ", "黑屏  ·  ") : "")
                    + (display.mode == .hardware ? L("Hardware Backlight", "背光") : L("Software Dimming", "软件"))
                    + " \(Int(display.brightness.rounded()))%"
            )
            .foregroundStyle(AppPalette.secondary).fixedSize()
        }
    }
}
