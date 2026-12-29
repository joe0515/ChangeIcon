import SwiftUI

/// 应用级状态容器：生命周期与进程一致，由 `AppModel.shared` 持久持有。
///
/// v0.8.0 改为 AppKit 原生创建主窗口后，根视图 `ChangeIconApp` 的 `@StateObject`
/// 会随主窗口关闭而销毁，`SharedAppState` 中的弱引用随之变 nil，导致：
/// - 菜单栏菜单一直显示「加载中...」（menuWillOpen 取不到 store / appearance 等）
/// - 外观变化监听（AppDelegate.setupAppearanceSubscription）失效
///
/// 因此将这些对象提升到进程级容器中持有，主窗口仅以 `@ObservedObject` 观察，
/// 关闭再打开窗口不会丢失任何状态。
@MainActor
final class AppModel {
    static let shared = AppModel()

    let store = IconSchemeStore()
    let appearance = AppearanceMonitor()
    let applier = IconApplier()
    let previewCache = IconPreviewCache()
    let suggestionEngine = IconSuggestionEngine()
    let userIconLibrary = UserIconLibrary.shared
    let permissions = PermissionManager()
    let dock = DockManager()
    let sudoersManager = SudoersManager.shared
    let backup = BackupManager()

    private init() {}

    /// 将共享实例发布到 `SharedAppState`（弱引用），
    /// 供 AppDelegate 的菜单栏、Dock 图标与外观监听在无窗口状态下访问。
    func publishToSharedState() {
        let s = SharedAppState.shared
        s.store = store
        s.appearance = appearance
        s.applier = applier
        s.previewCache = previewCache
        s.dock = dock
        s.permissions = permissions
        s.sudoersManager = sudoersManager
        s.backup = backup
    }
}
