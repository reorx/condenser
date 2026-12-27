import SwiftUI
import CondenserKit

/// 阅读时最大化可读面积：向上滑（继续读）隐藏导航栏 + tab 栏，
/// 向下滑或回到顶部时恢复。附着在 ScrollView 上（onScrollGeometryChange 依赖它）。
/// 显隐决策在 CondenserKit.BarsVisibilityModel —— bars 切换会改变 safe-area insets、
/// 反过来产生虚假滚动位移，直接按位移切换会自激振荡把主线程钉死（2026-07-18 卡死 bug），
/// 模型用「仅用户滚动时判定 + 切换后冷却窗口」双重防护。
struct AutoHideBars: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onBarsChange: () -> Void
    @State private var model = BarsVisibilityModel()

    func body(content: Content) -> some View {
        // Mac 上不做：滚动隐藏工具栏是给手机屏幕省面积的手段，桌面窗口不缺这几十点，
        // 而侧栏 + 标题栏跟着滚动闪现在 Mac 上只会显得界面在抽搐
        if Platform.isMac {
            content
        } else {
            hiding(content)
        }
    }

    private func hiding(_ content: Content) -> some View {
        content
            .onScrollPhaseChange { _, newPhase in
                let scrolling = newPhase == .interacting
                    || newPhase == .decelerating
                if model.isUserScrolling != scrolling {
                    model.isUserScrolling = scrolling
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { oldOffset, newOffset in
                var next = model
                guard next.handleScroll(from: oldOffset, to: newOffset, now: .now) else { return }
                onBarsChange()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { model = next }
            }
            .toolbarVisibility(model.barsHidden ? .hidden : .visible, for: .navigationBar)
            .toolbarVisibility(model.barsHidden ? .hidden : .visible, for: .tabBar)
    }
}

extension View {
    func autoHideBars(onBarsChange: @escaping () -> Void = {}) -> some View {
        modifier(AutoHideBars(onBarsChange: onBarsChange))
    }
}
