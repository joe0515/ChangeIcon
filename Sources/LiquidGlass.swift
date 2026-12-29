import SwiftUI

// MARK: - macOS 26+ Liquid Glass 兼容封装
//
// 依据 Apple Liquid Glass 设计规范：`glassEffect`（液态玻璃）应仅用于
// **导航层**（侧边栏、工具栏、浮动控件），而**内容层的卡片**应使用
// `.regularMaterial`（毛玻璃材质）。因此：
//
// - `materialCard`：内容卡片背景，统一用 `.regularMaterial`。
// - `glassButtonStyle`：按钮使用液态玻璃按钮样式（macOS 26+）或降级为
//   `.bordered`（旧系统）。

extension View {
    /// 内容卡片背景：毛玻璃材质。
    /// - Parameter cornerRadius: 卡片圆角半径
    @ViewBuilder
    func materialCard(cornerRadius: CGFloat = 14) -> some View {
        self.background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
    }

    /// 兼容别名：早期实现命名为 `glassCard`，现语义为内容卡片毛玻璃背景。
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 14) -> some View {
        materialCard(cornerRadius: cornerRadius)
    }

    /// 玻璃按钮样式（含无障碍降级）。
    /// - Parameter primary: `true` 使用突出玻璃样式（主操作），否则使用次级玻璃样式
    func glassButtonStyle(primary: Bool = false) -> some View {
        modifier(GlassButtonStyleModifier(primary: primary))
    }

    /// 原生液态玻璃输入容器（搜索框等），macOS 14–15 降级为 `.regularMaterial`。
    @ViewBuilder
    func glassField(cornerRadius: CGFloat = 10) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                .regular.interactive(true),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            self.background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        }
    }

    /// 圆形液态玻璃按钮容器（与 macOS 27 系统侧边栏切换按钮一致）。
    /// - Parameter size: 圆形直径（pt）
    @ViewBuilder
    func glassCircleButton(size: CGFloat = 32) -> some View {
        if #available(macOS 26.0, *) {
            self.frame(width: size, height: size)
                .glassEffect(.regular.interactive(true), in: Circle())
        } else {
            self.frame(width: size, height: size)
                .background(.regularMaterial, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )
        }
    }

    /// 将相邻玻璃控件编组，统一光学折射（macOS 26+）。
    /// 依据 Liquid Glass 规范：并排的 2 个及以上玻璃按钮必须包裹在
    /// `GlassEffectContainer` 中，系统才会统一计算相邻控件间的折射与融合。
    /// - Parameter spacing: 控件间距（规范默认 10pt）
    @ViewBuilder
    func glassGroup(spacing: CGFloat = 10) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }
}

/// 玻璃按钮样式修饰符：按规范四态降级矩阵处理系统版本与降低透明度。
/// - macOS 26+ 且未开启降低透明度：显式 `.glassEffect(.clear.tint(...))` 原生液态玻璃按钮
/// - macOS 14–15 或开启降低透明度：系统实心 `.bordered` / `.borderedProminent`
private struct GlassButtonStyleModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let primary: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            if primary {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        } else if #available(macOS 26.0, *) {
            content.buttonStyle(LiquidGlassButtonStyle(primary: primary))
        } else {
            if primary {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
    }
}

/// 原生液态玻璃按钮（macOS 26+），依据 Liquid Glass 规范 `components.md`：
/// 主操作 `.clear` + 白染 0.92，次操作 `.clear` + 白染 0.06，
/// 高度 `size.controlHeight.md` (36pt)，圆角 `radius.sm` (10pt)，0.5pt 受光描边。
/// 颜色随系统浅/深色自动解析，不写死暗色。
@available(macOS 26.0, *)
private struct LiquidGlassButtonStyle: PrimitiveButtonStyle {
    let primary: Bool

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.trigger()
        } label: {
            configuration.label
                .font(.system(size: primary ? 14 : 13, weight: primary ? .semibold : .medium))
                .foregroundStyle(Color.primary.opacity(0.96))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .glassEffect(
                    Glass.clear.tint(primary ? .white.opacity(0.28) : .white.opacity(0.06)).interactive(true),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(primary ? 0.22 : 0.12), lineWidth: 0.5)
                )
                .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Window glass background

/// 让窗口背景透明，以便侧边栏玻璃（NavigationSplitView 自动）与毛玻璃材质
/// 能折射桌面与背后窗口，呈现 macOS 26/27 的液态玻璃观感。
/// 同时按当前界面状态约束窗口尺寸，避免权限引导页（520 宽）两侧出现空白透明区。
private struct WindowGlassBackground: NSViewRepresentable {
    /// 权限引导页为紧凑卡片时传入 520；主界面为 nil。
    let guideWidth: CGFloat?

    func makeNSView(context: Context) -> NSView {
        GlassHostView(guideWidth: guideWidth)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? GlassHostView else { return }
        view.guideWidth = guideWidth
        view.apply()
    }
}

private final class GlassHostView: NSView {
    var guideWidth: CGFloat?

    init(guideWidth: CGFloat?) {
        self.guideWidth = guideWidth
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }

    func apply() {
        guard let window else { return }
        if let guideWidth {
            window.minSize = NSSize(width: guideWidth, height: 420)
            window.maxSize = NSSize(width: guideWidth, height: 1000)
            if abs(window.frame.width - guideWidth) > 1 {
                window.setContentSize(NSSize(width: guideWidth, height: 560))
            }
        } else {
            window.minSize = NSSize(width: 960, height: 660)
            window.maxSize = NSSize(width: 10000, height: 10000)
        }
    }
}

extension View {
    /// 将窗口背景设为透明，启用玻璃折射。
    /// - Parameter guideWidth: 权限引导页紧凑宽度（520），主界面传 nil。
    func windowGlassBackground(guideWidth: CGFloat? = nil) -> some View {
        background(WindowGlassBackground(guideWidth: guideWidth))
    }
}

