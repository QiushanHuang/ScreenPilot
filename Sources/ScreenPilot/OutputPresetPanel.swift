import DisplayCore
import SwiftUI

struct RecoveryPicker: View {
    @Binding var mode: OutputRecoveryMode
    var compact = false
    var body: some View {
        let picker = Picker("恢复方式", selection: $mode) {
            Text("15 秒后恢复").tag(OutputRecoveryMode.preview)
            Text("手动恢复").tag(OutputRecoveryMode.manual)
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
                    Text("停止输出").font(.title3.weight(.semibold))
                    InfoTip(title: "停止输出预设", message: "停止选定屏幕的 Mac 输出，桌面可能重新排列。至少保留一块正在输出的屏幕。")
                    Spacer()
                    Button {
                        editing = OutputPreset(name: "", targets: [], recovery: store.outputRecovery)
                    } label: {
                        Label("新建预设", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent).disabled(store.scanning || store.displays.count < 2)
                }
                if store.displays.contains(where: \.builtIn) {
                    PresetRow(icon: "laptopcomputer", title: "仅用内置屏", detail: internalSummary) {
                        Button("停止外屏输出") { Task { await store.onlyBuiltIn() } }.disabled(!store.canUseOnlyBuiltIn)
                    }
                }
                if store.outputPresets.isEmpty && !store.displays.contains(where: \.builtIn) {
                    placeholder("选择要停止输出的屏幕，保存常用组合。")
                }
                if store.displays.count < 2 && !store.scanning {
                    Text("连接第二块屏幕后可新建停止输出预设。")
                        .font(.callout).foregroundStyle(AppPalette.secondary)
                }
                ForEach(store.outputPresets) { preset in
                    outputRow(preset)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 5) {
                    Text("亮度与黑屏").font(.title3.weight(.semibold))
                    InfoTip(title: "亮度与黑屏场景", message: "保存当前亮度与黑屏状态。应用时保留桌面，不切换输入源或电源。")
                    Spacer()
                    Button {
                        creatingScene = true
                    } label: {
                        Label("保存当前场景", systemImage: "plus")
                    }
                    .disabled(store.outputBusy || !canSaveScene)
                }
                if store.scenes.isEmpty {
                    placeholder(
                        !canSaveScene && !store.scanning ? "暂时没有能确认身份的屏幕。" : "在显示器页调好亮度或黑屏后，可在这里保存。")
                }
                ForEach(store.scenes) { scene in
                    let matches = store.applicableEntries(in: scene)
                    PresetRow(
                        icon: "sun.max", title: scene.name,
                        detail: sceneSummary(scene, matched: matches), warning: matches.count < scene.entries.count
                    ) {
                        Button("应用场景") { store.apply(scene) }
                            .accessibilityLabel("应用场景 \(scene.name)")
                            .disabled(store.outputBusy || matches.isEmpty)
                        Button {
                            deletion = .scene(scene)
                        } label: {
                            Image(systemName: "trash").frame(width: 24)
                        }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .accessibilityLabel("删除场景 \(scene.name)").help("删除场景")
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
            "确认删除？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
            presenting: deletion
        ) { item in
            Button("删除", role: .destructive) {
                switch item {
                case .output(let preset): store.deleteOutputPreset(preset.id)
                case .scene(let scene): store.deleteScene(scene.id)
                }
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("「\(item.name)」将永久删除，无法撤销。当前屏幕状态不会改变。")
        }
    }

    private var internalSummary: String {
        guard store.canUseOnlyBuiltIn else {
            if !store.liveDisplays.contains(where: \.builtIn) { return "内置屏未在输出" }
            return store.outputBusy ? "等待屏幕就绪" : "当前已仅使用内置屏"
        }
        let fallback = store.liveDisplays.contains { !$0.builtIn && !store.supportsDisconnect($0) }
        let recovery = store.outputRecovery.automaticallyRestores ? "15 秒后恢复输出" : "手动恢复"
        return (fallback ? "未识别的外屏使用软件黑屏" : "桌面可能重新排列") + "  ·  " + recovery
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
                separator: "、")
            let remaining = max(0, store.liveDisplays.count - targets.count)
            detail =
                targets.isEmpty
                ? "所选屏幕已停止输出"
                : "停止 \(names)  ·  保留 \(remaining) 块"
                    + (preset.recovery.automaticallyRestores ? "  ·  15 秒后恢复" : "  ·  手动恢复")
            warning = false
        }
        return PresetRow(icon: "rectangle.stack", title: preset.name, detail: detail, warning: warning) {
            Button("执行预设") { Task { await store.applyOutputPreset(preset) } }
                .accessibilityLabel("执行预设 \(preset.name)").disabled(store.outputBusy || targets.isEmpty)
            Menu {
                Button("编辑预设…") { editing = preset }
                Button("删除预设…", role: .destructive) { deletion = .output(preset) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17)).frame(width: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("\(preset.name)的预设选项").help("预设选项")
        }
    }

    private func sceneSummary(_ scene: DisplayScene, matched: [(SceneEntry, DisplayModel)]) -> String {
        guard !matched.isEmpty else { return "没有匹配的屏幕或亮度方式" }
        let items = matched.map { entry, d in
            d.title
                + (entry.blackedOut
                    ? " 黑屏" : d.tuning.brightness.enabled ? " \(Int(entry.brightness.rounded()))%" : " 保留亮度")
        }
        let skipped = scene.entries.count - matched.count
        return (skipped > 0 ? "跳过 \(skipped) 块  ·  " : "") + items.joined(separator: "  ·  ")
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
        guard !selected.isEmpty else { return ("至少保留一块正在输出的屏幕。", false) }
        do {
            let targets = try store.pendingTargets(
                OutputPreset(name: name, targets: Array(selected), recovery: recovery))
            let remaining = store.liveDisplays.count - targets.count
            let summary = targets.isEmpty ? "选中的屏幕已停止输出" : "将停止 \(targets.count) 块，保留 \(remaining) 块"
            return ("\(summary)。保存后需手动执行。", false)
        } catch { return (error.localizedDescription, true) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(editingID == nil ? "新建停止输出预设" : "编辑停止输出预设").font(.title2.bold())
            TextField("预设名称", text: $name).textFieldStyle(.roundedBorder).accessibilityLabel("预设名称")
            Text("选择要停止输出的屏幕").font(.headline)
            Text("执行时 Mac 可能重新排列窗口。").font(.callout).foregroundStyle(AppPalette.secondary)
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
                                Text("\(d.number) · \(d.title)").lineLimit(1)
                                Spacer()
                                Text(!available ? "无法确认屏幕身份" : d.isDisconnected ? "已停止输出" : d.builtIn ? "内置屏" : "外接屏")
                                    .font(.callout).foregroundStyle(AppPalette.secondary).fixedSize()
                            }
                        }
                        .toggleStyle(.checkbox).disabled(!available && !selected.contains(target))
                    }
                }.padding(4)
            }.frame(height: CGFloat(min(6, max(1, store.displays.count))) * 34)
            if !selected.isSubset(of: known) {
                Button("清除缺失或接口已变更的屏幕") { selected.formIntersection(known) }
            }
            HStack {
                Text("恢复方式")
                InfoTip(title: "恢复方式", message: "手动恢复会保持关闭，直至手动重连或退出。执行预设会改变桌面布局，恢复方式也会应用于其他已停止的输出。")
                Spacer()
                RecoveryPicker(mode: $recovery)
            }
            let summary = selectionSummary
            ActionMessage(text: summary.text, warning: summary.invalid)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存预设") {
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
            Text("保存当前场景").font(.title2.bold())
            TextField("场景名称，例如夜间阅读", text: $name).textFieldStyle(.roundedBorder).accessibilityLabel("场景名称")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.sceneDisplays, id: \.key) { d in
                        SceneDisplaySummary(display: d)
                    }
                }
            }
            .frame(height: CGFloat(min(7, max(1, store.sceneDisplays.count))) * 30)
            if store.sceneDisplays.count < store.liveDisplays.count {
                ActionMessage(text: "无法确认身份的屏幕不会保存。", warning: true)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存场景") { if store.saveScene(name: name) { dismiss() } }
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
            Text("\(display.number) · \(display.title)").lineLimit(1)
            Spacer()
            Text(
                (display.shade.blackedOut ? "黑屏  ·  " : "") + (display.mode == .hardware ? "背光" : "软件")
                    + " \(Int(display.brightness.rounded()))%"
            )
            .foregroundStyle(AppPalette.secondary).fixedSize()
        }
    }
}
