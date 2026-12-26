import AppKit
import SwiftUI
import Carbon
import DisplayCore

enum Page: Int, CaseIterable, Identifiable {
    case displays, presets, hosts, settings
    var id: Self { self }

    var title: String {
        switch self {
        case .displays: L("Displays", "显示器")
        case .presets: L("Presets", "预设")
        case .hosts: L("Switch Hosts", "主机切换")
        case .settings: L("Settings", "设置与诊断")
        }
    }

    var symbol: String {
        switch self {
        case .displays: "display.2"
        case .presets: "square.stack.3d.up"
        case .hosts: "arrow.left.arrow.right"
        case .settings: "gearshape"
        }
    }
}

enum SettingsCategory: Hashable, CaseIterable { case general, menu, keyboard, displays, sleep, pairing, diagnostics }

@MainActor final class AppNavigation: ObservableObject {
    @Published var page = Page.displays
    @Published var category = SettingsCategory.general
    @Published var windowVisible = false

    func settings(_ section: SettingsCategory) {
        if category != section { category = section }
        if page != .settings { page = .settings }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let store: DisplayStore
    init(store: DisplayStore) { self.store = store; super.init() }
    let navigation = AppNavigation()
    let menuCards = MenuCardPool()
    var window: NSWindow?
    private var closedFrame: NSRect?
    var statusItem: NSStatusItem?
    var workspaceObservation: [NSObjectProtocol] = []
    let updater = UpdateChecker()
    var hotKey: EventHotKeyRef?
    var eventHandler: EventHandlerRef?
    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults:["appearance.showDockIcon":true])
        applyDockAppearance()
        if let url = Bundle.main.url(forResource: "ScreenPilotBrand-v2", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) { NSApp.applicationIconImage = icon }
        NotificationCenter.default.addObserver(self,selector:#selector(applyDockAppearance),name:UserDefaults.didChangeNotification,object:UserDefaults.standard)
        store.languageDidChange = { [weak self] in self?.refreshLanguage() }
        NotificationCenter.default.addObserver(self, selector: #selector(systemLocaleChanged), name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        buildMenu(); registerRecoveryHotKey(); startControlServices(); showWindow()
        Task {
            await store.refresh()
            if let shades = ProcessInfo.processInfo.environment["SCREENPILOT_UPGRADE_SHADES"] {
                store.inheritShades(shades)
            }
            if CommandLine.arguments.contains("--preview-software") {
                await store.verifyRequestedPreview(ProcessInfo.processInfo.environment)
            }
        }
        if CommandLine.arguments.contains("--ui-smoke") { Task { await smoke() } }
        if CommandLine.arguments.contains("--connection-smoke") { Task { await connectionSmoke() } }
        if CommandLine.arguments.contains("--connection-group-smoke") { Task { await connectionGroupSmoke() } }
    }
    @objc func systemLocaleChanged() {
        if L10n.preference == .system { store.setInterfaceLanguage(.system) }
    }

    func refreshLanguage() {
        menuCards.discard()
        window?.title = L("ScreenPilot", "屏幕管家")
        buildMenu()
    }

    @objc func showSleepSettings() {
        navigation.settings(.sleep)
        showWindow()
    }

    @objc func changeLanguage(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String, let next = InterfaceLanguage(rawValue: value) else { return }
        store.setInterfaceLanguage(next)
    }

    func languageMenu() -> NSMenuItem {
        let menu = NSMenu()
        let root = NSMenuItem(title: L("Language", "语言") + " / " + L("中文", "English"), action: nil, keyEquivalent: "")
        for lang in InterfaceLanguage.allCases {
            let item = menu.addItem(withTitle: lang.displayName, action: #selector(changeLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang.rawValue
            item.state = L10n.preference == lang ? .on : .off
        }
        root.submenu = menu
        return root
    }

    @objc func applyDockAppearance() {
        let visible = UserDefaults.standard.bool(forKey:"appearance.showDockIcon") || !menuIsVisible
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        let mode = UserDefaults.standard.string(forKey: "appearance.mode") ?? "system"
        let desired: NSAppearance.Name? = mode == "dark" ? .darkAqua : mode == "light" ? .aqua : nil
        if window?.appearance?.name != desired { window?.appearance = desired.flatMap(NSAppearance.init(named:)) }
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        let visible = window?.occlusionState.contains(.visible) == true
        if navigation.windowVisible != visible { navigation.windowVisible = visible }
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        if navigation.windowVisible { navigation.windowVisible = false }
        store.inputAutomation.setSettingsVisible(false)
        closedFrame = closing.frame
        // The menu bar and display services outlive the dashboard. Retain the
        // navigation and frame, release its view hierarchy and subscriptions.
        closing.delegate = nil
        window = nil
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool { showWindow(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { false }
    func applicationDidBecomeActive(_ notification: Notification) {
        if store.controls.needsStandardKeys { store.mediaKeys.refreshPermission() }
    }
    func applicationWillTerminate(_ notification: Notification) {
        menuCards.discard()
        store.restoreAll(resumeSleep: false)
        stopControlServices()
        if let hotKey { UnregisterEventHotKey(hotKey) }; if let eventHandler { RemoveEventHandler(eventHandler) }
    }
    /// The sidebar and header already reserve space for the traffic lights.
    /// Let AppKit keep the requested outer size, including the transparent title bar.
    static func workspaceWindow<Content: View>(size: CGSize, content: Content) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = L("ScreenPilot", "屏幕管家")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 540)
        let host = NSHostingView(rootView: content)
        host.safeAreaRegions = []
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    @objc func showWindow() {
        if menuCards.observingCount == 0 { menuCards.discard() }
        if window == nil {
            let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 900)
            let size = CGSize(width: min(1140, visible.width - 32), height: min(800, visible.height - 32))
            let w = Self.workspaceWindow(size: size, content: Dashboard(store: store, navigation: navigation))
            w.delegate = self
            if let frame = closedFrame, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }) {
                w.setFrame(w.constrainFrameRect(frame, to: screen), display: false)
            } else { w.center() }
            window = w
            applyDockAppearance()
        }
        if let w=window,let screen=NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),!screen.frame.contains(NSPoint(x:w.frame.midX,y:w.frame.midY)) {
            let area=screen.visibleFrame
            let size=NSSize(width:min(w.frame.width,area.width-32),height:min(w.frame.height,area.height-32))
            w.setFrame(NSRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height),display:true)
        }
        NSApp.unhide(nil)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    @objc func showSettings() {
        if navigation.page != .settings { navigation.page = .settings }
        showWindow()
    }
    @objc func showAbout() {
        let credits=NSMutableAttributedString(string:L("Display controls, presets and USB switching.\n\nDeveloped by QiushanHuang\n", "显示器控制、关屏预设与跨主机 USB 联动。\n\n开发与版权：QiushanHuang\n"))
        credits.append(NSAttributedString(string:"github.com/QiushanHuang\n",attributes:[.link:URL(string:"https://github.com/QiushanHuang")!]))
        credits.append(NSAttributedString(string:L("\nThird-party components\nm1ddc · MIT License\nCopyright (c) 2021 waydabber\n", "\n第三方组件\nm1ddc · MIT License\nCopyright (c) 2021 waydabber\n")))
        if let url=Bundle.main.url(forResource:"m1ddc-LICENSE",withExtension:"txt"),let license=try? String(contentsOf:url,encoding:.utf8) {
            credits.append(NSAttributedString(string:L("\nThird-party license\n", "\n完整第三方许可\n")+license))
        }
        credits.addAttribute(.font,value:NSFont.systemFont(ofSize:11),range:NSRange(location:0,length:credits.length))
        NSApp.orderFrontStandardAboutPanel(options:[.applicationName:L("ScreenPilot", "屏幕管家 · ScreenPilot"),.credits:credits])
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc func restoreAll() { store.restoreAll() }
    @objc func sleepMenu() { Task { await store.onlyBuiltIn(sleep:true) } }
    @objc func internalOnlyMenu() { Task { await store.onlyBuiltIn() } }
    @objc func outputPresetMenu(_ item:NSMenuItem) {
        guard let raw=item.representedObject as? String,let id=UUID(uuidString:raw),let preset=store.outputPresets.first(where: { $0.id==id }) else { return }
        Task { await store.applyOutputPreset(preset) }
    }
    @objc func identify() { store.identify() }
    @objc func quit() { NSApp.terminate(nil) }
    func buildMenu() {
        let main=NSMenu(), appItem=NSMenuItem(), appMenu=NSMenu()
        appMenu.addItem(withTitle:L("About ScreenPilot", "关于屏幕管家"),action:#selector(showAbout),keyEquivalent:"").target=self
        appMenu.addItem(withTitle:L("Check for Updates…", "检查更新…"),action:#selector(checkUpdates),keyEquivalent:"").target=self
        appMenu.addItem(.separator())
        let settingsItem=appMenu.addItem(withTitle:L("Settings…", "设置…"),action:#selector(showSettings),keyEquivalent:",")
        settingsItem.target=self;settingsItem.keyEquivalentModifierMask=[.command]
        appMenu.addItem(languageMenu())
        appMenu.addItem(withTitle:L("Sleep & Recovery…", "睡眠与恢复…"), action:#selector(showSleepSettings), keyEquivalent:"").target=self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:L("Show ScreenPilot", "显示屏幕管家"),action:#selector(showWindow),keyEquivalent:"0").target=self
        let recovery=appMenu.addItem(withTitle:L("Restore All", "恢复所有屏幕"),action:#selector(restoreAll),keyEquivalent:"r")
        recovery.target=self; recovery.keyEquivalentModifierMask=[.control,.option,.command]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:L("Hide ScreenPilot", "隐藏屏幕管家"),action:#selector(NSApplication.hide(_:)),keyEquivalent:"h").target=NSApp
        appMenu.addItem(.separator()); appMenu.addItem(withTitle:L("Quit ScreenPilot", "退出屏幕管家"),action:#selector(quit),keyEquivalent:"q").target=self
        main.addItem(appItem); main.setSubmenu(appMenu,for:appItem)
        let editItem=NSMenuItem(title:L("Edit", "编辑"),action:nil,keyEquivalent:""); let edit=NSMenu(title:L("Edit", "编辑"))
        edit.addItem(withTitle:L("Undo", "撤销"),action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:L("Cut", "剪切"),action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:L("Copy", "复制"),action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:L("Paste", "粘贴"),action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:L("Select All", "全选"),action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        main.addItem(editItem); main.setSubmenu(edit,for:editItem)
        let windowItem=NSMenuItem(title:L("Window", "窗口"),action:nil,keyEquivalent:""); let windowMenu=NSMenu(title:L("Window", "窗口"))
        windowMenu.addItem(withTitle:L("Show Dashboard", "显示控制台"),action:#selector(showWindow),keyEquivalent:"n").target=self
        windowMenu.addItem(withTitle:L("Minimize", "最小化"),action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windowMenu.addItem(withTitle:L("Close Window", "关闭窗口"),action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        main.addItem(windowItem); main.setSubmenu(windowMenu,for:windowItem); NSApp.windowsMenu=windowMenu; NSApp.mainMenu=main
        if statusItem == nil { statusItem=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength) }
        statusItem?.button?.image=NSImage(systemSymbolName:"display.2",accessibilityDescription:L("ScreenPilot", "屏幕管家"))
        let menu=NSMenu(); menu.autoenablesItems=false; menu.delegate=self; statusItem?.menu=menu
    }
    func registerRecoveryHotKey() {
        var event=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let context=Unmanaged.passUnretained(self).toOpaque()
        let installed=InstallEventHandler(GetApplicationEventTarget(), { _,eventRef,context in
            var pressed = EventHotKeyID()
            guard let context, let eventRef,
                  GetEventParameter(eventRef, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed) == noErr,
                  pressed.signature == 0x5350494c, pressed.id == 1 else { return OSStatus(eventNotHandledErr) }
            let app=Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in app.restoreAll() }
            return noErr
        },1,&event,context,&eventHandler)
        let keyID=EventHotKeyID(signature:0x5350494c,id:1)
        let registered=RegisterEventHotKey(UInt32(kVK_ANSI_R),UInt32(controlKey|optionKey|cmdKey),keyID,GetApplicationEventTarget(),0,&hotKey)
        store.recoveryShortcutAvailable=installed==noErr && registered==noErr
    }
    func connectionGroupSmoke() async {
        while store.scanning || store.displays.isEmpty { try? await Task.sleep(nanoseconds:100_000_000) }
        let targets=(ProcessInfo.processInfo.environment["SCREENPILOT_SMOKE_TARGETS"] ?? "").split(separator:",").map(String.init)
        guard targets.count==3 else { exit(2) }
        for uuid in targets {
            for _ in 0..<60 where store.scanning { try? await Task.sleep(nanoseconds:100_000_000) }
            guard let d=store.displays.first(where: { $0.key.uuid==uuid }) else { exit(2) }
            await store.disconnect(d); store.keepDisconnected()
        }
        for _ in 0..<60 where store.scanning { try? await Task.sleep(nanoseconds:100_000_000) }
        var activeCount:UInt32=0; CGGetActiveDisplayList(0,nil,&activeCount)
        let allThreeOff=store.connectionUUIDs.count==3 && activeCount==1 && store.displays.filter { !$0.isDisconnected }.count==1
        let directory=store.connection.directory?.path ?? ""
        if let last=store.displays.first(where: { !$0.isDisconnected }) { await store.disconnect(last) }
        let protectedLast=store.displays.contains(where: { !$0.isDisconnected && $0.builtIn })
        var oneRestored=false
        if let d=store.displays.first(where: { $0.key.uuid==targets[1] }) { oneRestored=await store.restoreDisconnected(d) }
        let twoRemain=store.connectionUUIDs.count==2 && store.displays.filter { store.connectionUUIDs.contains($0.key.uuid) }.allSatisfy { CGDisplayIsActive($0.id)==0 }
        let record:[String:Any]=["directory":directory,"allThreeOff":allThreeOff,"protectedLast":protectedLast,"oneRestored":oneRestored,"twoRemain":twoRemain]
        if let dest=ProcessInfo.processInfo.environment["SCREENPILOT_SMOKE_REPORT"],let data=try? JSONSerialization.data(withJSONObject:record,options:.prettyPrinted) { try? data.write(to:URL(fileURLWithPath:dest),options:.atomic) }
        exit(0) // independent guard must restore the remaining displays and original layout.
    }
    func connectionSmoke() async {
        while store.scanning || store.displays.isEmpty { try? await Task.sleep(nanoseconds:100_000_000) }
        guard let display=store.displays.first(where: { $0.key.uuid == ProcessInfo.processInfo.environment["SCREENPILOT_SMOKE_TARGET"] && !$0.isMain }) else { exit(2) }
        await store.disconnect(display)
        guard store.connectionUUID==display.key.uuid,let directory=store.connection.directory else { exit(3) }
        store.keepDisconnected()
        let destination=ProcessInfo.processInfo.environment["SCREENPILOT_SMOKE_REPORT"]
        func report(_ data:[String:Any]) {
            if let destination,let bytes=try? JSONSerialization.data(withJSONObject:data,options:.prettyPrinted) {
                try? bytes.write(to:URL(fileURLWithPath:destination),options:.atomic)
            }
        }
        report(["stage":"held","directory":directory.path])
        try? await Task.sleep(nanoseconds:30_000_000_000)
        report(["stage":"exitingWithoutTerminationCallback","directory":directory.path,
                "heldBeyondPreview":CGDisplayIsActive(display.id)==0,
                "cardRetained":store.displays.contains(where: { $0.key==display.key }),
                "previewCleared":!store.connectionPreview])
        // Intentionally omit applicationWillTerminate to exercise guardian recovery.
        exit(0)
    }
    func smoke() async {
        while store.scanning || store.displays.isEmpty { try? await Task.sleep(nanoseconds:100_000_000) }
        let count=store.displays.count
        let keys=Set(store.displays.map(\.key))
        let originalWindow=window
        showWindow(); showWindow()
        let single=window===originalWindow
        // Exercise real covering windows briefly on one non-main screen, then restore.
        if let d=store.displays.first(where: { !$0.isMain }) {
            store.selectMode(.software,for:d); store.setBrightness(75,for:d)
            try? await Task.sleep(nanoseconds:200_000_000)
            store.blackout(d)
            try? await Task.sleep(nanoseconds:350_000_000)
            let created=store.overlays.count>0
            store.restoreAll()
            let restored=store.overlays.count==0 && store.displays.allSatisfy { !$0.shade.blackedOut && $0.shade.dimPercent==100 }
            let report="screens=\(count) unique=\(keys.count) singleWindow=\(single) overlayCreated=\(created) restored=\(restored) hotkey=\(store.recoveryShortcutAvailable)\n"
            print(report)
            if let dest=ProcessInfo.processInfo.environment["SCREENPILOT_SMOKE_REPORT"] { try? report.write(toFile:dest,atomically:true,encoding:.utf8) }
        }
        NSApp.terminate(nil)
    }
}
MainActor.assumeIsolated {
    L10n.use(InterfaceLanguage.load(.standard))
    let app=NSApplication.shared
    let delegate=AppDelegate(store: DisplayStore())
    app.delegate=delegate
    app.run()
}
