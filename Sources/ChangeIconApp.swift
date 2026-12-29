import SwiftUI
import AppKit
import OSLog

private let logger = Logger(subsystem: "com.local.ChangeIcon", category: "App")

/// Root SwiftUI view hosted inside the AppKit-native main window.
///
/// The window itself is created by `AppDelegate` (see `installNativeMainWindow`)
/// because SwiftUI's `App`/`WindowGroup` entry point makes macOS 27 render
/// legacy flat traffic lights instead of native Liquid Glass traffic lights.
struct ChangeIconApp: View {
    // 应用级状态来自进程级容器 AppModel，而非本视图的 @StateObject：
    // 主窗口关闭后视图销毁，状态必须继续存活，否则菜单栏菜单会退化为「加载中...」。
    @ObservedObject private var store = AppModel.shared.store
    @ObservedObject private var appearance = AppModel.shared.appearance
    @ObservedObject private var applier = AppModel.shared.applier
    @ObservedObject private var previewCache = AppModel.shared.previewCache
    @ObservedObject private var suggestionEngine = AppModel.shared.suggestionEngine
    @ObservedObject private var userIconLibrary = AppModel.shared.userIconLibrary

    /// Permission detection and management
    @ObservedObject private var permissions = AppModel.shared.permissions
    @ObservedObject private var dock = AppModel.shared.dock
    @ObservedObject private var sudoersManager = AppModel.shared.sudoersManager
    @ObservedObject private var backup = AppModel.shared.backup

    private var shouldShowGuide: Bool {
        !permissions.userDismissed && !permissions.allGranted
    }

    var body: some View {
        mainWindowContent
    }

    // MARK: - Main Window Content

    private var mainWindowContent: some View {
        ZStack {
            if shouldShowGuide {
                PermissionGuideView(permissions: permissions, sudoersManager: sudoersManager)
            } else {
                mainContent
            }
        }
        .animation(.easeInOut(duration: 0.3), value: shouldShowGuide)
        .windowGlassBackground(guideWidth: shouldShowGuide ? 520 : nil)
        .onAppear {
            permissions.checkAll()
            AppModel.shared.publishToSharedState()
            Task { await sudoersManager.checkConfiguration() }
        }
        .alert(dock.restartAlertTitle, isPresented: $dock.needsRestartAlert) {
            Button("立即重启") {
                Task { await dock.restartAllQueuedApps() }
            }
            Button("稍后手动重启", role: .cancel) {
                dock.restartApps.removeAll()
            }
        } message: {
            Text(dock.restartAlertMessage)
        }
        .onChange(of: permissions.allGranted) { _, granted in
            if granted { logger.info("All permissions granted — loading main UI") }
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        ContentView()
            .environmentObject(store)
            .environmentObject(appearance)
            .environmentObject(applier)
            .environmentObject(previewCache)
            .environmentObject(suggestionEngine)
            .environmentObject(userIconLibrary)
            .frame(minWidth: 960, minHeight: 660)
            .task {
                logger.info("Initial appearance: \(appearance.current.title, privacy: .public)")
                await applier.applyIfNeeded(schemes: store.schemes, appearance: appearance.current)
                previewCache.removeAll()
            }
            // Appearance changes are handled by AppDelegate.onAppearanceChanged()
            // to avoid double Dock restart (AppDelegate + this onChange)
            .onReceive(NotificationCenter.default.publisher(for: .dockIconDropped)) { notification in
                guard let urls = notification.userInfo?["urls"] as? [URL],
                      let iconURL = urls.first else { return }
                Task {
                    let enabledSchemes = store.schemes.filter { $0.enabled }
                    if enabledSchemes.count == 1, let scheme = enabledSchemes.first {
                        store.setIcon(iconURL, for: scheme, mode: appearance.current)
                        await applier.apply([scheme], appearance: appearance.current)
                        previewCache.removeAll()
                    } else if !enabledSchemes.isEmpty {
                        for scheme in enabledSchemes {
                            store.setIcon(iconURL, for: scheme, mode: appearance.current)
                        }
                        await applier.apply(enabledSchemes, appearance: appearance.current)
                        previewCache.removeAll()
                    }
                }
            }
    }
}
