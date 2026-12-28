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
    @StateObject private var store = IconSchemeStore()
    @StateObject private var appearance = AppearanceMonitor()
    @StateObject private var applier = IconApplier()
    @StateObject private var previewCache = IconPreviewCache()
    @StateObject private var suggestionEngine = IconSuggestionEngine()
    @StateObject private var userIconLibrary = UserIconLibrary.shared

    /// Permission detection and management
    @StateObject private var permissions = PermissionManager()
    @StateObject private var dock = DockManager()
    @StateObject private var sudoersManager = SudoersManager.shared
    @StateObject private var backup = BackupManager()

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
            SharedAppState.shared.store = store
            SharedAppState.shared.appearance = appearance
            SharedAppState.shared.applier = applier
            SharedAppState.shared.previewCache = previewCache
            SharedAppState.shared.dock = dock
            SharedAppState.shared.permissions = permissions
            SharedAppState.shared.sudoersManager = sudoersManager
            SharedAppState.shared.backup = backup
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
