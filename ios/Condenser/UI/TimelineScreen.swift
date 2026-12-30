import SwiftUI
import CondenserKit

/// Timeline 主屏（tab 1）：MessageListView + 未读过滤（默认只看未读）
/// + 信源切换（顶部左侧 Menu，选项 = All + 已添加的信源，来自 GET /api/sources）；
/// 新内容检查、导航区计数与阅读现场的落盘/恢复都在 MessageListView 内；这里只负责
/// 回到前台时的阅读代理预热。设置入口在底部 tab 栏。
struct TimelineScreen: View {
    @Environment(ReaderSession.self) private var reader
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        MessageListView(
            store: reader.timeline,
            checker: reader.newContentChecker,
            emptyLabel: reader.unreadOnly ? .timelineUnreadEmpty : .listEmpty)
            .id(ObjectIdentifier(reader.timeline))
            .readerNavigationTitle(Platform.isMac ? String(localized: .navTimeline) : "")
            .navigationBarTitleDisplayMode(.inline)
            .macSidebarToggleToolbar()
            .toolbar { toolbarContent }
            .task { await reader.loadSources() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    // 回到前台：Purifier 票据可能已过期（5 分钟），提前换一张
                    Purifier.shared.prefetchIfNeeded()
                }
            }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker(.timelineSource, selection: sourceSelection) {
                    Text(.timelineAllSources).tag(String?.none)
                    ForEach(reader.sources) { group in
                        Text(SourceID.label(group.source)).tag(String?.some(group.source))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(reader.selectedSource.map(SourceID.label) ?? String(localized: .timelineAllSources))
                        .readingFont(.subheadline, weight: .semibold)
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .frame(minHeight: 44)
            }
            .help(.timelineFilterSource)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                reader.setUnreadOnly(!reader.unreadOnly)
            } label: {
                HStack(spacing: 4) {
                    Text(.timelineUnreadOnly).readingFont(.subheadline)
                    if reader.unreadOnly { Image(systemName: "checkmark").imageScale(.small) }
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel(.timelineUnreadOnly)
            .accessibilityValue(reader.unreadOnly ? .timelineFilterOn : .timelineFilterOff)
            .help(reader.unreadOnly ? .timelineShowAll : .timelineUnreadOnly)
        }
    }

    private var sourceSelection: Binding<String?> {
        Binding(
            get: { reader.selectedSource },
            set: { reader.setSource($0) })
    }
}
