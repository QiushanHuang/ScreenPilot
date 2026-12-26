import DisplayCore
import SwiftUI

/// Only the layout breakpoints flow down into rows, not the pixel width
/// or height of every intermediate frame of a live resize.
struct WorkspaceLayout: Equatable {
    var narrow = false
    var compact = false
    var columns = false
    var inset: CGFloat { narrow ? 16 : 24 }
    var sidebar: CGFloat { narrow ? 166 : 182 }

    init() {}
    init(_ size: CGSize) {
        narrow = size.width < 872
        compact = size.height < 746
        columns = size.width >= 1060
    }
}

struct Dashboard: View {
    @ObservedObject var store: DisplayStore
    @ObservedObject var navigation: AppNavigation
    @AppStorage("appearance.mode") private var appearanceMode = "system"
    @State private var awayFromTop = false

    var body: some View {
        GeometryReader { proxy in
            let layout = WorkspaceLayout(proxy.size)
            HStack(spacing: 0) {
                Sidebar(navigation: navigation, store: store, width: layout.sidebar)
                VStack(alignment: .leading, spacing: 0) {
                    PageHeader(store: store, page: navigation.page, compact: layout.compact)
                        .padding(.horizontal, layout.inset)
                        .padding(.top, layout.compact ? 26 : 32)
                        .padding(.bottom, layout.compact ? 12 : 18)
                    if store.connectionRecoveryFailed || store.restoring || !store.connectionUUIDs.isEmpty {
                        RecoveryStrip(store: store).padding(.horizontal, layout.inset).padding(.bottom, 12)
                    }
                    if navigation.page == .settings {
                        SettingsTabs(category: $navigation.category)
                            .padding(.horizontal, layout.inset).padding(.bottom, layout.compact ? 12 : 16)
                    }
                    pages(layout)
                }
                .background(AppPalette.canvas)
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .onChange(of: navigation.page) {
            if !store.outputBusy && !store.banner.isEmpty { store.banner = "" }
        }
        .preferredColorScheme(appearanceMode == "system" ? nil : appearanceMode == "dark" ? .dark : .light)
        .tint(AppPalette.accent)
    }

    private func pages(_ layout: WorkspaceLayout) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    switch navigation.page {
                    case .displays:
                        DisplayOverview(store: store, layout: layout) { key in proxy.scrollTo(key, anchor: .center) }
                    case .presets:
                        OutputPresetPanel(store: store)
                    case .hosts:
                        HostPanel(store: store, navigation: navigation)
                    case .settings:
                        SettingsPanel(store: store, navigation: navigation, columns: layout.columns)
                    }
                }
                .frame(maxWidth: 1220, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.horizontal, layout.inset).padding(.bottom, layout.compact ? 16 : 24)
                .onGeometryChange(for: Bool.self) {
                    $0.frame(in: .scrollView).minY < -1
                } action: {
                    awayFromTop = $0
                }
                .id("workspace.top")
            }
            .onChange(of: navigation.page) {
                if awayFromTop { proxy.scrollTo("workspace.top", anchor: .top) }
            }
            .onChange(of: navigation.category) {
                if awayFromTop { proxy.scrollTo("workspace.top", anchor: .top) }
            }
        }
    }
}

private struct Sidebar: View {
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var store: DisplayStore
    let width: CGFloat
    @State private var hovering: Page?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                BrandMark().frame(width: 34, height: 32).accessibilityHidden(true)
                Text("屏幕管家").font(.system(size: 18, weight: .bold))
            }
            .padding(.leading, 8).padding(.top, 40).padding(.bottom, 32)

            VStack(spacing: 6) {
                ForEach(Page.allCases) { page in
                    let selected = navigation.page == page
                    Button {
                        if !selected { navigation.page = page }
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: page.symbol).font(.system(size: 15, weight: .medium)).frame(width: 21)
                            Text(page.title).font(.system(size: 14, weight: selected ? .semibold : .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(selected ? AppPalette.accent : Color.primary)
                        .padding(.horizontal, 13).frame(height: 42)
                        .background(
                            selected ? AppPalette.selected : hovering == page ? .primary.opacity(0.045) : .clear,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("page.\(page.rawValue)")
                    .keyboardShortcut(KeyEquivalent(Character(String(page.rawValue + 1))), modifiers: .command)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .onHover { over in hovering = over ? page : nil }
                    .help("\(page.title)  ⌘\(page.rawValue + 1)")
                }
            }

            Spacer(minLength: 20)
            Divider().padding(.horizontal, 6).padding(.bottom, 16)
            Button {
                store.restoreAll()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.counterclockwise.circle.fill").font(.system(size: 23))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("恢复所有屏幕").font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.92)
                        if store.recoveryShortcutAvailable {
                            Text("⌃ ⌥ ⌘ R").font(.system(size: 12, weight: .medium))
                                .accessibilityLabel("Control Option Command R")
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(11)
                .foregroundStyle(AppPalette.accent)
                .background(AppPalette.selected, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recovery.all")
            .accessibilityLabel("恢复所有屏幕")
            .help("清除软件黑屏与调暗，重新连接已停止的输出。硬件休眠可能需要实体按键唤醒。")
            if !store.recoveryShortcutAvailable {
                Label("全局快捷键不可用", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(AppPalette.warning).padding(.leading, 8).padding(.top, 8)
            }
        }
        .padding(.horizontal, width < 170 ? 9 : 13).padding(.bottom, 18)
        .frame(width: width).frame(maxHeight: .infinity)
        .background(AppPalette.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(AppPalette.border).frame(width: 1) }
    }
}

private struct PageHeader: View {
    @ObservedObject var store: DisplayStore
    let page: Page
    let compact: Bool

    private var subtitle: String {
        if store.scanning { return "正在检测显示器…" }
        if !store.banner.isEmpty, !store.connectionRecoveryFailed { return store.banner }
        switch page {
        case .displays:
            let live = store.liveDisplays
            let hardware = live.filter(\.hardwareAvailable).count
            return "\(live.count) 块正在输出" + (hardware == 0 ? "" : "  ·  \(hardware) 块可读取背光")
        case .presets:
            return "\(store.outputPresets.count) 个输出预设  ·  \(store.scenes.count) 个亮度与黑屏场景"
        case .hosts:
            let count = store.sharedDisplays.count
            return count == 0 ? "尚未配置共享显示器" : "\(count) 块共享显示器"
        case .settings:
            return ""
        }
    }

    var body: some View {
        let summary = subtitle
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                Text(page.title).font(.system(size: compact ? 24 : 27, weight: .bold)).accessibilityAddTraits(.isHeader)
                if !summary.isEmpty {
                    Text(summary).font(.callout).foregroundStyle(AppPalette.secondary)
                        .lineLimit(3).help(summary).textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
            if store.scanning { ProgressView().controlSize(.small) }
            if page == .displays {
                Button {
                    store.identify()
                } label: {
                    Label("识别屏幕", systemImage: "number.square")
                }
                .disabled(store.liveDisplays.isEmpty || store.scanning)
                .help("在每块屏幕上显示编号和名称")
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: .command)
                .accessibilityLabel("重新检测显示器").help("重新检测显示器  ⌘R")
                .disabled(store.scanning || store.connectionBusy || store.hostSwitchBusy)
            }
        }
        .controlSize(.large)
    }
}

private struct RecoveryStrip: View {
    @ObservedObject var store: DisplayStore

    var body: some View {
        HStack(spacing: 10) {
            if store.connectionRecoveryFailed {
                VStack(alignment: .leading, spacing: 4) {
                    Label("布局恢复未完成", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppPalette.warning)
                    if let reason = store.recoveryError {
                        Text(reason).lineLimit(2).font(.caption).foregroundStyle(AppPalette.secondary).help(reason)
                    }
                }
            } else {
                Label(
                    store.connectionUUIDs.isEmpty ? "正在核对原布局" : "\(store.connectionUUIDs.count) 块已停止输出",
                    systemImage: "display")
                if store.connectionBusy {
                    ProgressView().controlSize(.small)
                    if !store.connectionUUIDs.isEmpty { Text(store.restoring ? "正在恢复…" : "正在更新…") }
                } else if store.connectionPreview, let deadline = store.connection.deadline {
                    Countdown(deadline: deadline)
                } else {
                    Text("手动恢复").foregroundStyle(AppPalette.secondary)
                }
            }
            Spacer(minLength: 0)
            if store.connectionPreview && !store.connectionBusy && !store.hostSwitchBusy {
                Button("保持关闭") { store.keepDisconnected() }.help("取消本次所有已停止输出屏幕的倒计时")
            }
            Button(store.connectionRecoveryFailed ? "重试恢复" : "恢复输出") { store.requestConnectionRestore() }
                .buttonStyle(.borderedProminent)
                .disabled(store.restoring)
                .help("请求重新连接所有已停止输出的屏幕")
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(AppPalette.tint, in: RoundedRectangle(cornerRadius: 12))
    }
}
