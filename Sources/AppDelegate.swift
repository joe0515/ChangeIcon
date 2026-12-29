import AppKit
import SwiftUI
import OSLog
import Combine

private let logger = Logger(subsystem: "com.local.ChangeIcon", category: "AppDelegate")

@MainActor
final class SharedAppState {
    static let shared = SharedAppState()
    weak var store: IconSchemeStore?
    weak var appearance: AppearanceMonitor?
    weak var applier: IconApplier?
    weak var previewCache: IconPreviewCache?
    weak var dock: DockManager?
    weak var mainWindow: NSWindow?
    weak var settingsWindow: NSWindow?
    weak var appDelegate: AppDelegate?
    weak var permissions: PermissionManager?
    weak var sudoersManager: SudoersManager?
    weak var backup: BackupManager?
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var activityToken: NSObjectProtocol?
    private var statusItem: NSStatusItem?
    private var menu: NSMenu!
    private var appearanceSubscription: AnyCancellable?
    private var appearanceChangeTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        logger.info("ChangeIcon started")
        SharedAppState.shared.appDelegate = self

        // 先创建并发布进程级状态：主窗口关闭后菜单栏菜单、外观监听与 Dock
        // 图标监控仍需访问 store / appearance / applier 等对象。
        AppModel.shared.publishToSharedState()

        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.latencyCritical, .userInitiated],
            reason: "Monitoring system appearance changes"
        )

        setupStatusItem()
        setupMainMenu()
        installNativeMainWindow()

        // Single delayed refresh covers system-launch icon override window
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshStatusItemIcon()
            self?.setupAppearanceSubscription()
        }

        // Always-active observer for main window reopening (survives window close)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenMainWindow),
            name: .openMainWindow,
            object: nil
        )

        // Listen for icon refresh requests from updateAppIcon
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRefreshStatusItemIcon),
            name: .refreshStatusItemIcon,
            object: nil
        )
    }

    /// Re-applies the menu bar icon to the status item.
    /// Called on launch and on any event that might reset the button image.
    private func refreshStatusItemIcon() {
        guard let button = statusItem?.button else { return }
        let (icon, source) = loadMenuBarIcon()
        icon.isTemplate = true
        icon.size = NSSize(width: 18, height: 18)
        button.image = icon
        button.imagePosition = .imageOnly
        logger.debug("Status item icon refreshed from \(source, privacy: .public)")
    }

    @objc private func handleRefreshStatusItemIcon() {
        // Called from updateAppIcon after setting NSApp.applicationIconImage,
        // which may have propagated to NSStatusItem
        refreshStatusItemIcon()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // After a permissions-triggered restart, SwiftUI's .task block may
        // call updateAppIcon() after we receive applicationDidBecomeActive.
        // A 1-second delay ensures our refresh runs AFTER updateAppIcon.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshStatusItemIcon()
        }
    }

    // MARK: - Appearance-driven icon switching (survives window close)

    /// Set up Combine subscription to appearance changes.
    /// This runs in AppDelegate so it works even when the main window is closed.
    private func setupAppearanceSubscription() {
        guard let appearance = SharedAppState.shared.appearance else {
            logger.warning("AppearanceMonitor not ready — retrying in 1s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.setupAppearanceSubscription()
            }
            return
        }
        appearanceSubscription = appearance.$current
            .dropFirst() // Skip initial value
            .sink { [weak self] mode in
                self?.onAppearanceChanged(to: mode)
            }
        logger.info("Appearance subscription active")
    }

    private func onAppearanceChanged(to mode: AppearanceMode) {
        let s = SharedAppState.shared
        guard let store = s.store,
              let applier = s.applier,
              let dock = s.dock else {
            logger.warning("Shared state not ready for appearance change")
            return
        }
        logger.info("Appearance changed to \(mode.title) — applying icons")

        // Cancel any in-flight appearance change (prevents concurrent Dock restarts)
        appearanceChangeTask?.cancel()
        appearanceChangeTask = Task {
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await applier.applyIfNeeded(schemes: store.schemes, appearance: mode, force: true)
            s.previewCache?.removeAll()
            guard !Task.isCancelled else { return }

            let attrs: [FileAttributeKey: Any] = [.modificationDate: Date()]
            for scheme in store.schemes {
                try? FileManager.default.setAttributes(attrs, ofItemAtPath: scheme.appURL.path)
            }
            dock.clearGlobalIconCache()
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }

            let dk = Process()
            dk.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            dk.arguments = ["Dock"]
            try? dk.run()
            dk.waitUntilExit()

            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }

            for scheme in store.schemes {
                NSWorkspace.shared.noteFileSystemChanged(scheme.appURL.path)
                try? FileManager.default.setAttributes(attrs, ofItemAtPath: scheme.appURL.path)
            }

            let appPaths = store.schemes.map(\.appURL.path)
            let info = dock.analyze(appPaths: appPaths)
            let pinnedApps = info.filter(\.isPinned)
            for p in pinnedApps {
                await dock.forceDockIconRefresh(appPath: p.appPath, bundleID: p.bundleID, restartDock: false)
            }
            if !pinnedApps.isEmpty {
                // Single Dock restart after all pinned app plists are updated
                let dk = Process()
                dk.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
                dk.arguments = ["Dock"]
                try? dk.run()
                dk.waitUntilExit()
            }
            s.previewCache?.removeAll()
            logger.info("Appearance-driven icon refresh complete")
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.isVisible = true

        let (icon, source) = loadMenuBarIcon()
        icon.isTemplate = true
        icon.size = NSSize(width: 18, height: 18)
        statusItem?.button?.image = icon
        statusItem?.button?.imagePosition = .imageOnly
        logger.info("Status item created from \(source, privacy: .public) (\(Int(icon.size.width))x\(Int(icon.size.height)))")

        menu = NSMenu()
        menu.delegate = self
        statusItem?.menu = menu
    }

    /// Load the menu bar icon. Tries multiple approaches to ensure reliability:
    ///
    /// 1. Bundle PNG (single-representation, most predictable)
    /// 2. Bundle ICNS (multi-representation fallback)
    /// 3. Direct file access (bypasses Bundle API)
    /// 4. Programmatic ChatBotMenuBarIcon drawing (SwiftUI-rendered)
    /// 5. SF Symbol fallback (always available)
    /// 6. Empty placeholder (last resort)
    ///
    /// Returns the image and a source label for logging.
    private func loadMenuBarIcon() -> (NSImage, String) {
        // 1. Try PNG from bundle Resources
        if let pngPath = Bundle.main.path(forResource: "menubar-icon", ofType: "png") {
            logger.debug("Bundle PNG path: \(pngPath, privacy: .public)")
            if let png = NSImage(contentsOfFile: pngPath), png.size.width > 0 {
                return (png, "menubar-icon.png")
            }
        } else {
            logger.warning("Bundle.main.path(forResource: menubar-icon.png) returned nil")
        }

        // 2. Try ICNS from bundle Resources
        if let icnsPath = Bundle.main.path(forResource: "menubar-icon", ofType: "icns") {
            logger.debug("Bundle ICNS path: \(icnsPath, privacy: .public)")
            if let icns = NSImage(contentsOfFile: icnsPath), icns.size.width > 0 {
                return (icns, "menubar-icon.icns")
            }
        } else {
            logger.warning("Bundle.main.path(forResource: menubar-icon.icns) returned nil")
        }

        // 3. Direct file access — bypass Bundle API entirely
        if let resourceURL = Bundle.main.resourceURL {
            let directPNG = resourceURL.appendingPathComponent("menubar-icon.png")
            let directICNS = resourceURL.appendingPathComponent("menubar-icon.icns")

            if FileManager.default.fileExists(atPath: directPNG.path),
               let png = NSImage(contentsOf: directPNG),
               png.size.width > 0 {
                logger.warning("Loaded via direct path: \(directPNG.path, privacy: .public)")
                return (png, "direct: menubar-icon.png")
            }

            if FileManager.default.fileExists(atPath: directICNS.path),
               let icns = NSImage(contentsOf: directICNS),
               icns.size.width > 0 {
                logger.warning("Loaded via direct path: \(directICNS.path, privacy: .public)")
                return (icns, "direct: menubar-icon.icns")
            }

            // Log what's actually in the resources directory for diagnostics
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: resourceURL.path) {
                let icons = contents.filter { $0.contains("menubar") || $0.contains("AppIcon") }
                logger.warning("Resources directory menubar/AppIcon files: \(icons.joined(separator: ", "), privacy: .public)")
            }
        }

        // 4. Programmatic icon drawing — SwiftUI-rendered ChatBot icon
        let drawnIcon = ChatBotMenuBarIcon.nsImage
        if drawnIcon.size.width > 0 {
            logger.info("Using programmatic ChatBotMenuBarIcon drawing")
            return (drawnIcon, "ChatBotMenuBarIcon drawing")
        }

        // 5. Ultimate fallback: SF Symbol — always available, never fails
        if let symbol = NSImage(
            systemSymbolName: "arrow.triangle.swap",
            accessibilityDescription: "ChangeIcon"
        ) {
            logger.warning("Using SF Symbol fallback — menubar-icon resources not found")
            symbol.isTemplate = true
            return (symbol, "SF Symbol")
        }

        // 6. True last resort
        logger.error("All icon sources failed — empty placeholder")
        return (NSImage(size: NSSize(width: 18, height: 18)), "empty placeholder")
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = SharedAppState.shared
        guard let store = s.store, let appearance = s.appearance,
              let applier = s.applier, let previewCache = s.previewCache else {
            menu.addItem(NSMenuItem(title: "加载中...", action: nil, keyEquivalent: ""))
            return
        }

        let modeTitle = appearance.current.title
        let enabledSchemes = store.schemes.filter(\.enabled)

        // Open main window
        menu.addItem(NSMenuItem(title: "打开 ChangeIcon", action: #selector(openMainWindow), keyEquivalent: "o"))
        menu.addItem(.separator())

        // Apply current icon
        let applyItem = NSMenuItem(title: "立即应用\(modeTitle)图标", action: #selector(applyCurrentIcons), keyEquivalent: "")
        applyItem.isEnabled = !enabledSchemes.isEmpty && !applier.isApplying
        menu.addItem(applyItem)
        menu.addItem(.separator())

        // Quick scheme list
        if !enabledSchemes.isEmpty {
            let headerItem = NSMenuItem(title: "快捷方案", action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            menu.addItem(headerItem)
            for scheme in enabledSchemes.prefix(8) {
                let item = NSMenuItem(title: scheme.appName, action: #selector(applyScheme(_:)), keyEquivalent: "")
                item.representedObject = scheme.id.uuidString
                item.isEnabled = scheme.iconURL(for: appearance.current) != nil && !applier.isApplying
                let appIcon = previewCache.appIcon(for: scheme.appURL, size: NSSize(width: 16, height: 16))
                appIcon.isTemplate = false
                item.image = appIcon
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // Refresh cache
        let refreshItem = NSMenuItem(title: "刷新图标缓存", action: #selector(refreshCache), keyEquivalent: "")
        refreshItem.isEnabled = !applier.isApplying
        menu.addItem(refreshItem)
        menu.addItem(.separator())

        // Status info
        let statusInfo = NSMenuItem(title: "当前模式：\(modeTitle)", action: nil, keyEquivalent: "")
        statusInfo.isEnabled = false
        menu.addItem(statusInfo)
        let countInfo = NSMenuItem(title: "\(enabledSchemes.count) / \(store.schemes.count) 个方案已启用", action: nil, keyEquivalent: "")
        countInfo.isEnabled = false
        menu.addItem(countInfo)
        menu.addItem(.separator())

        // Quit
        menu.addItem(NSMenuItem(title: "退出 ChangeIcon", action: #selector(quitApp), keyEquivalent: "q"))
    }

    @objc private func openMainWindow() {
        restoreOrOpenMainWindow()
    }

    @objc private func handleOpenMainWindow(_ notification: Notification) {
        // Safety net: catches .openMainWindow when SwiftUI onReceive may be torn down
        restoreOrOpenMainWindow()
    }

    /// Install the AppKit-native main window hosting the SwiftUI root view.
    ///
    /// macOS 27 renders legacy flat traffic lights for processes using SwiftUI's
    /// `App`/`WindowGroup` entry point. A pure AppKit `NSWindow` with
    /// `.fullSizeContentView` and a transparent titlebar restores the native
    /// Liquid Glass traffic lights.
    func installNativeMainWindow() {
        guard SharedAppState.shared.mainWindow?.isVisible != true else { return }
        let window = NSWindow(contentRect: NSRect(x: 500, y: 350, width: 520, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("main")
        // 代码创建的 NSWindow 默认 isReleasedWhenClosed = true：关闭时 AppKit 会
        // 额外 release 一次，而本窗口由 ARC 管理且 SharedAppState.mainWindow 仅为
        // 弱引用，二次释放会在自动释放池回收时崩溃（SIGSEGV）。必须交给 ARC 管理。
        window.isReleasedWhenClosed = false
        window.title = "ChangeIcon"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .clear
        window.isOpaque = true
        window.hasShadow = true
        let hostingView = NSHostingView(rootView: ChangeIconApp())
        hostingView.frame = NSRect(x: 0, y: 0, width: 520, height: 560)
        window.contentView = hostingView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        SharedAppState.shared.mainWindow = window
    }

    // MARK: - Main Menu & Settings Window

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        NSApp.mainMenu = mainMenu

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "关于 ChangeIcon", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 ChangeIcon", action: #selector(quitApp), keyEquivalent: "q")

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "文件")
        fileMenuItem.submenu = fileMenu
        fileMenu.addItem(withTitle: "打开主窗口", action: #selector(openMainWindow), keyEquivalent: "o")

        let actionMenuItem = NSMenuItem()
        mainMenu.addItem(actionMenuItem)
        let actionMenu = NSMenu(title: "操作")
        actionMenuItem.submenu = actionMenu

        let applyItem = NSMenuItem(title: "应用当前外观图标", action: #selector(applyCurrentIcons), keyEquivalent: "r")
        applyItem.keyEquivalentModifierMask = [.command, .shift]
        actionMenu.addItem(applyItem)

        let applyAllItem = NSMenuItem(title: "批量应用全部方案", action: #selector(applyAllSchemes), keyEquivalent: "b")
        applyAllItem.keyEquivalentModifierMask = [.command, .shift]
        actionMenu.addItem(applyAllItem)

        actionMenu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "刷新图标缓存", action: #selector(refreshCache), keyEquivalent: "f")
        refreshItem.keyEquivalentModifierMask = [.command, .shift]
        actionMenu.addItem(refreshItem)

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windowMenu
    }

    @objc private func showAbout() {
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func applyAllSchemes() {
        guard let s = SharedAppState.shared.store,
              let a = SharedAppState.shared.appearance,
              let apl = SharedAppState.shared.applier,
              let pc = SharedAppState.shared.previewCache else { return }
        Task {
            await s.applyAll(appearance: a.current, applier: apl)
            pc.removeAll()
        }
    }

    @objc private func openSettingsWindow() {
        if let w = SharedAppState.shared.settingsWindow, w.isVisible {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
            return
        }
        let s = SharedAppState.shared
        guard let store = s.store, let permissions = s.permissions,
              let sudoers = s.sudoersManager, let backup = s.backup else { return }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        // 同主窗口：避免关闭设置窗口时被 AppKit 额外释放导致崩溃
        window.isReleasedWhenClosed = false
        window.title = "设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // 设置窗口使用系统标准窗口背景：此前设为透明色且内容视图无背景，
        // 会直接透出桌面，表现为窗口没有边框与底色。
        window.backgroundColor = .windowBackgroundColor
        window.isOpaque = true
        window.hasShadow = true
        let view = SettingsView()
            .environmentObject(store)
            .environmentObject(permissions)
            .environmentObject(sudoers)
            .environmentObject(backup)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: window.frame.size)
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        SharedAppState.shared.settingsWindow = window
    }

    /// Restore the existing main window if available (including from minimized state),
    /// otherwise create a new one.
    ///
    /// This prevents duplicate windows when clicking the Dock icon or menu bar item
    /// while the main window is minimized or behind other apps.
    private func restoreOrOpenMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // 精确匹配主窗口（identifier == "main"）。
        // 不能用 title 匹配——设置窗口标题同为 "ChangeIcon"，会误匹配导致
        // 只把设置窗口置前、主窗口无法打开。
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
            if w.isMiniaturized {
                w.deminiaturize(nil)
            }
            w.makeKeyAndOrderFront(nil)
            return
        }

        installNativeMainWindow()
    }

    @objc private func applyCurrentIcons() {
        guard let s = SharedAppState.shared.store,
              let a = SharedAppState.shared.appearance,
              let apl = SharedAppState.shared.applier else { return }
        Task {
            await apl.applyIfNeeded(schemes: s.schemes, appearance: a.current, force: true)
            SharedAppState.shared.previewCache?.removeAll()
        }
    }

    @objc private func applyScheme(_ sender: NSMenuItem) {
        guard let idStr = sender.representedObject as? String,
              let id = UUID(uuidString: idStr),
              let s = SharedAppState.shared.store,
              let a = SharedAppState.shared.appearance,
              let apl = SharedAppState.shared.applier,
              let scheme = s.schemes.first(where: { $0.id == id }) else { return }
        Task {
            await apl.apply([scheme], appearance: a.current)
            SharedAppState.shared.previewCache?.removeAll()
        }
    }

    @objc private func refreshCache() {
        guard let s = SharedAppState.shared.store,
              let apl = SharedAppState.shared.applier,
              let pc = SharedAppState.shared.previewCache else { return }
        Task { await apl.refreshIconCache(for: s.schemes.map(\.appURL)); pc.removeAll() }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        restoreOrOpenMainWindow()
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        let iconURLs = urls.filter { ["icns", "png", "jpg", "jpeg", "tif", "tiff"].contains($0.pathExtension.lowercased()) }
        guard !iconURLs.isEmpty else { return }
        NotificationCenter.default.post(name: .dockIconDropped, object: nil, userInfo: ["urls": iconURLs])
        NSApp.reply(toOpenOrPrint: .success)
    }
}

extension Notification.Name {
    static let dockIconDropped = Notification.Name("ChangeIcon.dockIconDropped")
    static let openMainWindow = Notification.Name("ChangeIcon.openMainWindow")
    static let refreshStatusItemIcon = Notification.Name("ChangeIcon.refreshStatusItemIcon")
}
