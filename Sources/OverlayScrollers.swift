import AppKit
import ObjectiveC
import SwiftUI

/// 强制侧边栏与详情滚动视图使用 overlay 细滚动条，并让侧边栏列表始终保持
/// 「非键盘焦点」的选中外观（与首次打开时一致）。
///
/// 根因：macOS 27 上 SwiftUI `List(selection:)` 的底层 `ListCoreScrollView`
/// 会使用 legacy 滚动条（17pt 宽、带轨道），且 `SwiftUIOutlineListView`
/// 被点击后会成为 firstResponder，导致选中行变为蓝色焦点高亮。
///
/// 关于「点击切换应用时粗滚动条闪一下」：SwiftUI 在 selection 更新期间会把
/// 滚动视图的 `scrollerStyle` 写回 `.legacy`。旧实现靠 0.25s 定时器兜底修正，
/// 期间会渲染出多帧粗滚动条。这里改为两级即时机制：
///   1. 为每个已知 NSScrollView 安装 KVO，`scrollerStyle` / `autohidesScrollers`
///      被改写的瞬间同步修正回 overlay + 自动隐藏；
///   2. 主线程 RunLoop 在每次休眠前后（Core Animation 提交前）复查视图树，
///      覆盖 SwiftUI 新建或替换的滚动视图。
@MainActor
enum OverlayScrollerStyle {
    private static let enforcementToken: Void = {
        let activities = CFRunLoopActivity.beforeWaiting.rawValue
            | CFRunLoopActivity.afterWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            activities,
            true,
            0
        ) { _, _ in
            MainActor.assumeIsolated { applyToAllWindows() }
        }
        if let observer {
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }
        return ()
    }()

    /// 开始持续校验滚动条与侧边栏焦点状态。
    static func startEnforcing() {
        _ = enforcementToken
        applyToAllWindows()
    }

    /// 应用到当前应用的所有窗口。
    static func applyToAllWindows() {
        for window in NSApp.windows {
            apply(window.contentView)
        }
    }

    /// 深度优先遍历视图树。
    static func apply(_ root: NSView?) {
        guard let root else { return }
        if let scrollView = root as? NSScrollView {
            ScrollStyleNormalizer.attach(to: scrollView).enforce()
        }
        // SwiftUI 的 List(selection:) 底层是私有类 SwiftUIOutlineListView；
        // 禁止其成为 firstResponder 可保持「非激活」的灰色选中行外观，
        // 且不影响鼠标点选与右键菜单。
        if let tableView = root as? NSTableView,
           NSStringFromClass(type(of: tableView)).contains("SwiftUIOutlineListView") {
            if !tableView.refusesFirstResponder {
                tableView.refusesFirstResponder = true
            }
            if tableView.window?.firstResponder === tableView {
                tableView.window?.makeFirstResponder(nil)
            }
        }
        for subview in root.subviews {
            apply(subview)
        }
    }
}

/// 监听单个 NSScrollView 的样式属性，被改写时同步恢复 overlay + 自动隐藏。
/// 通过 associated object 与滚动视图同生命周期绑定，滚动视图释放时观察者一并释放，
/// KVO 的自动清理同时解除注册。
@MainActor
private final class ScrollStyleNormalizer: NSObject {
    nonisolated(unsafe) private static var associationKey: UInt8 = 0

    private weak var scrollView: NSScrollView?
    private var isNormalizing = false

    static func attach(to scrollView: NSScrollView) -> ScrollStyleNormalizer {
        if let existing = objc_getAssociatedObject(scrollView, &associationKey) as? ScrollStyleNormalizer {
            return existing
        }
        let normalizer = ScrollStyleNormalizer(scrollView: scrollView)
        objc_setAssociatedObject(scrollView, &associationKey, normalizer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return normalizer
    }

    private init(scrollView: NSScrollView) {
        self.scrollView = scrollView
        super.init()
        scrollView.addObserver(self, forKeyPath: "scrollerStyle", options: [], context: nil)
        scrollView.addObserver(self, forKeyPath: "autohidesScrollers", options: [], context: nil)
    }

    nonisolated override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        MainActor.assumeIsolated {
            self.enforce()
        }
    }

    /// 仅在属性不符时写入，避免 KVO 递归与无谓布局。
    func enforce() {
        guard !isNormalizing, let scrollView else { return }
        isNormalizing = true
        defer { isNormalizing = false }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
    }
}

private struct OverlayScrollerProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        OverlayScrollerStyle.startEnforcing()
        DispatchQueue.main.async {
            OverlayScrollerStyle.applyToAllWindows()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            OverlayScrollerStyle.applyToAllWindows()
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    /// 让滚动条常驻 overlay 细条样式，并保持侧边栏选中行外观一致。
    func overlayScrollers() -> some View {
        overlay(OverlayScrollerProbe().allowsHitTesting(false))
    }
}
