import SwiftUI
import CondenserKit

/// 平台差异的唯一集中点：同一份代码编成 iPhone app 和 Mac Catalyst app
/// （plan `kb/plans/2026-09-04-mac-catalyst.md`）。判断放在编译期而不是
/// `UIDevice.userInterfaceIdiom`——后者在 Catalyst 的 iPad idiom 下会答「pad」。
enum Platform {
    static let isMac: Bool = {
        #if targetEnvironment(macCatalyst)
        true
        #else
        false
        #endif
    }()

    /// 登录页预填 / 设置页展示的设备名。Catalyst 下 `UIDevice.current.name` 答的是
    /// 字面的「iPad」，改取主机名（去掉 mDNS 的 `.local` 后缀）。
    static var deviceName: String {
        if isMac {
            let host = ProcessInfo.processInfo.hostName
            return host.hasSuffix(".local") ? String(host.dropLast(".local".count)) : host
        }
        return UIDevice.current.name
    }

    /// CLI 走查可缩短等待时间；Release 固定十分钟。
    static var focusRefreshGap: TimeInterval {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["CONDENSER_DEBUG_FOCUS_GAP"],
           let gap = TimeInterval(raw), gap >= 0 {
            return gap
        }
        #endif
        return 10 * 60
    }
}

/// 阅读列：Mac 窗口能拉到 1500pt 宽，卡片跟着铺满就是一行两百字的正文。
/// 与 web 前端的内容列同一取舍——限宽居中。iPhone 上什么也不做。
struct ReadingColumn: ViewModifier {
    static let maxWidth: CGFloat = 720

    func body(content: Content) -> some View {
        if Platform.isMac {
            content
                .frame(maxWidth: Self.maxWidth)
                .frame(maxWidth: .infinity)
        } else {
            content
        }
    }
}

extension View {
    /// Catalyst 的编辑器工具栏把当前标题放在 leading，避免系统的居中标题留白。
    func readerNavigationTitle(_ title: String) -> some View {
        readerNavigationTitle(Text(title))
    }

    func readerNavigationTitle(_ title: LocalizedStringResource) -> some View {
        readerNavigationTitle(Text(title))
    }

    @ViewBuilder
    private func readerNavigationTitle(_ title: Text) -> some View {
        if Platform.isMac {
            navigationTitle(title)
                .toolbarRole(.editor)
        } else {
            navigationTitle(title)
        }
    }

    func readingColumn() -> some View {
        modifier(ReadingColumn())
    }
}

/// 详情的容器：iPhone 弹 `.sheet(item:)`；Mac 在列表右侧展开一栏（2026-09-04）。
/// 不用 sheet 是因为 Catalyst 的 `.page` sheet 比窗口宽时 macOS 会把整个窗口挪开给它
/// 腾位置——窗口贴着屏幕左边，一开详情就被顶着往右跑。栏在窗口内展开，窗口原地不动。
/// 宽度规则在 Kit 的 `DetailColumnLayout`（有测试）。
///
/// 两处细节：详情视图挂 `.id(item.id)`——sheet 每次呈现都是新视图树，而栏里换条目只是
/// 换了参数，不加 id 的话上一条的 `@State`（标注模型、已加载的全文）会留在下一条里；
/// 关闭动作通过 `\.detailColumnDismiss` 环境值下发，栏不是 presentation，
/// `@Environment(\.dismiss)` 在里面什么也不做。
struct DetailPresentation<Item: Identifiable, Detail: View>: ViewModifier {
    @Binding var item: Item?
    @ViewBuilder let detail: (Item) -> Detail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var containerWidth: CGFloat = 0

    func body(content: Content) -> some View {
        if Platform.isMac {
            HStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let item {
                    // 盖满列表时不画分隔线：栏已经占了整个宽度，再加 1pt 就溢出容器
                    if !coversList { Divider() }
                    detail(item)
                        .id(item.id)
                        .environment(\.detailColumnDismiss, DetailColumnDismiss { self.item = nil })
                        .frame(width: columnWidth)
                        .background(Color(.systemBackground))
                        .transition(reduceMotion ? .identity : .move(edge: .trailing))
                }
            }
            // ⚠️ 宽度要量**父容器给的**尺寸，所以先 `.frame(maxWidth: .infinity)` 再测：
            // 直接量 HStack 自身会把子视图的总宽量进去——栏宽取自上一轮测量值，加上分隔线
            // 就比容器宽 1pt，测量值每轮 +1，布局死循环（2026-09-04 实测：三个实例各吃满
            // 一个核，AppleScript quit / ⌘Q 都无响应，只能 kill -9）。
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: item == nil)
        } else {
            content.sheet(item: $item, content: detail)
        }
    }

    private var columnWidth: CGFloat {
        DetailColumnLayout.columnWidth(containerWidth: containerWidth)
    }

    private var coversList: Bool { columnWidth >= containerWidth }
}

/// 详情栏的关闭动作（闭包不 Equatable，包一层才能进环境）
struct DetailColumnDismiss {
    let action: () -> Void
    func callAsFunction() { action() }
}

extension EnvironmentValues {
    /// 非 nil = 当前详情正在 Mac 的右侧栏里显示，关闭要走它而不是 `dismiss`
    @Entry var detailColumnDismiss: DetailColumnDismiss?
}

extension View {
    func detailPresentation<Item: Identifiable, Detail: View>(
        item: Binding<Item?>, @ViewBuilder detail: @escaping (Item) -> Detail
    ) -> some View {
        modifier(DetailPresentation(item: item, detail: detail))
    }

    /// Mac 上详情栏开着时，列表里对应那张卡片的选中底色；iPhone 上什么也不做
    ///（抽屉盖着列表，选中态没人看）
    @ViewBuilder
    func detailSelectionHighlight(_ isSelected: Bool) -> some View {
        if Platform.isMac {
            background(isSelected ? Color.accentColor.opacity(0.10) : Color.clear)
        } else {
            self
        }
    }
}

/// 保留系统交互转场和用户拖到的档位。子层或选区存在时暂停父级手势。
private struct DetailSheetPresentation: ViewModifier {
    let blocked: Bool
    @Environment(\.detailColumnDismiss) private var columnDismiss
    @State private var detent: PresentationDetent = .large

    func body(content: Content) -> some View {
        if columnDismiss != nil {
            content
        } else if Platform.isMac {
            content.presentationSizing(.page)
        } else {
            content
                .modifier(EdgeSwipeDismiss(blocked: blocked))
                .interactiveDismissDisabled(blocked)
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationDragIndicator(.visible)
        }
    }
}

extension View {
    func detailSheetPresentation(blocked: Bool) -> some View {
        modifier(DetailSheetPresentation(blocked: blocked))
    }
}
