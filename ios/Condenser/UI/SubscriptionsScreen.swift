import SwiftUI
import CondenserKit

/// 订阅项导航目标：TG 频道 → 单频道 timeline；HN / X / RSS feed → 该 feed 的 timeline。
/// X 的 For You 不进聚合流，这里的两级列表就是它唯一的入口。
enum SubDestination: Hashable {
    case telegramChannel(SourceSub)
    case hnFeed(SourceSub)
    case xFeed(SourceSub)
    case rssFeed(SourceSub)

    /// ↔ `ReadingState.pushed`：启动时恢复上次推进去的那个 feed（plan 2026-09-07）
    init(_ pushed: PushedDestination) {
        switch pushed.kind {
        case .telegramChannel: self = .telegramChannel(pushed.sub)
        case .hnFeed: self = .hnFeed(pushed.sub)
        case .xFeed: self = .xFeed(pushed.sub)
        case .rssFeed: self = .rssFeed(pushed.sub)
        }
    }

    var pushed: PushedDestination {
        switch self {
        case .telegramChannel(let sub): PushedDestination(kind: .telegramChannel, sub: sub)
        case .hnFeed(let sub): PushedDestination(kind: .hnFeed, sub: sub)
        case .xFeed(let sub): PushedDestination(kind: .xFeed, sub: sub)
        case .rssFeed(let sub): PushedDestination(kind: .rssFeed, sub: sub)
        }
    }
}

/// 订阅 tab（原「频道」）：按 信源 → 订阅 两级展示（数据源 GET /api/sources）。
/// iOS 仍为只读客户端，订阅的增删改留在 web。
struct SubscriptionsScreen: View {
    /// DEBUG 走查用：进来就滚到某个信源分组（模拟器窗口收不到合成手势，
    /// 只能靠启动路由导航，见 AGENTS.md「CLI 驱动的界面走查」）
    var scrollToSource: String?

    @Environment(ReaderSession.self) private var reader

    @Environment(\.dynamicTypeSize) private var size
    @State private var search = SubscriptionSearch()
    private var query: String { search.query }
    @State private var expanded: Set<String> = []
    @State private var failures: [String: RSSSubscriptionStatus] = [:]
    @State private var refreshID = 0
    @FocusState private var searching: Bool

    var body: some View {
        let groups = SubscriptionSearch.filter(reader.sources, query: query)
        VStack(spacing: 0) {
            searchBar
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        Text(SourceID.label(group.source))
                            .font(.headline)
                            .padding(.vertical, 12)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(group.source)
                        ForEach(group.subscriptions) { sub in
                            subscription(group.source, sub)
                                .padding(.horizontal, 16)
                                .id("\(group.source)/\(sub.id)")
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $search.top, anchor: .top)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await refresh() }
            .overlay {
                if groups.isEmpty {
                    ContentUnavailableView(query.isEmpty ? .subscriptionsEmpty : .subscriptionsNoMatch,
                                           systemImage: query.isEmpty ? "square.stack" : "magnifyingglass")
                }
            }
        }
        .readerNavigationTitle(.navSubscriptions)
        .macSidebarToggleToolbar()
        .navigationDestination(for: SubDestination.self) { dest in
            switch dest {
            case .telegramChannel(let sub):
                ChannelTimelineScreen(subscription: sub)
            case .hnFeed(let sub):
                HnFeedTimelineScreen(subscription: sub)
            case .xFeed(let sub):
                XFeedTimelineScreen(subscription: sub)
            case .rssFeed(let sub):
                RssFeedTimelineScreen(subscription: sub)
            }
        }
        .task {
            await refresh()
        }
        .onChange(of: groups.map(\.source), initial: true) { old, new in
            if let scrollToSource, old.isEmpty || old == new, new.contains(scrollToSource) {
                search.top = scrollToSource
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField(text: Binding(get: { query }, set: changeQuery)) { Text(.subscriptionsSearch) }
                    .focused($searching)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            if searching || !query.isEmpty {
                Button(.commonCancel) {
                    changeQuery("")
                    searching = false
                }
                .frame(minWidth: 44, minHeight: 44)
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func changeQuery(_ text: String) {
        search.setQuery(text, in: reader.sources)
    }

    private func refresh() async {
        refreshID += 1
        let id = refreshID
        await reader.loadSources()
        guard !Task.isCancelled, id == refreshID else { return }
        let urls = Set(reader.rssSubs.filter(\.enabled).map(\.id))
        guard !urls.isEmpty else { failures = [:]; return }
        let statuses = try? await reader.api.rssSubscriptionStatuses()
        guard id == refreshID, !Task.isCancelled, reader.api.isActive else { return }
        var problems: [String: RSSSubscriptionStatus] = [:]
        for status in statuses ?? [] where status.abnormal && urls.contains(status.url) {
            problems[status.url] = status
        }
        failures = problems
        expanded.formIntersection(problems.keys)
    }

    private func subscription(_ source: String, _ sub: SourceSub) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: destination(source, sub)) {
                row(source, sub)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if source == SourceID.rss, let status = failures[sub.id] {
                failureSummary(status)
                    .padding(.leading, size.isAccessibilitySize ? 0 : 52)
            }
            Divider()
        }
    }

    private func failureSummary(_ status: RSSSubscriptionStatus) -> some View {
        let open = expanded.contains(status.url)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if open { expanded.remove(status.url) } else { expanded.insert(status.url) }
            } label: {
                HStack(spacing: 8) {
                    Label(.subscriptionsFailing, systemImage: "exclamationmark.triangle")
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
            .accessibilityValue(open ? .subscriptionsFailingExpanded : .subscriptionsFailingCollapsed)
            .accessibilityHint(open ? .subscriptionsFailingCollapseHint : .subscriptionsFailingExpandHint)
            .help(open ? .subscriptionsFailingCollapseHelp : .subscriptionsFailingExpandHelp)
            if open {
                Text(status.reason)
                Text(status.nextAttemptAt.map {
                    .subscriptionsNextCheck($0.formatted(date: .abbreviated, time: .shortened))
                } ?? .subscriptionsNextCheckSoon)
                    .padding(.bottom, 12)
            }
        }
        .font(.subheadline)
    }

    private func destination(_ source: String, _ sub: SourceSub) -> SubDestination {
        switch source {
        case SourceID.hn: .hnFeed(sub)
        case SourceID.x: .xFeed(sub)
        case SourceID.rss: .rssFeed(sub)
        default: .telegramChannel(sub)
        }
    }

    private func row(_ source: String, _ sub: SourceSub) -> some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            switch source {
            case SourceID.hn:
                HnGlyph(size: 40)
            case SourceID.x:
                // For You、Following 没有作者可言，用信源标记；关注人用他自己的头像
                if XFeed.isSynthetic(sub.channelID.description) {
                    XGlyph(size: 40)
                } else {
                    XAvatarView(handle: sub.username, name: sub.name, size: 40)
                }
            case SourceID.rss:
                RssGlyph(size: 40)
            default:
                ChannelAvatarView(
                    channelID: sub.channelID.intValue,
                    title: sub.name ?? "#", size: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(rowTitle(source, sub))
                    .readingFont(.body, weight: .semibold)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                if let username = sub.username {
                    Text(verbatim: "@\(username)")
                        .readingFont(.footnote)
                        .foregroundStyle(Color.primary.opacity(0.73))
                }
            }
            if !size.isAccessibilitySize { Spacer() }
            if sub.unread > 0 {
                (size.isAccessibilitySize ? Text(.subscriptionsUnreadCount(sub.unread)) : Text(sub.unread, format: .number))
                    .readingFont(.footnote, weight: .semibold)
                    .foregroundStyle(.tint)
                    .accessibilityLabel(.subscriptionsUnreadCount(sub.unread))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    /// 名称缺失时，X 回落到账号，RSS 仅显示主机名，避免泄露订阅地址里的凭据。
    private func rowTitle(_ source: String, _ sub: SourceSub) -> String {
        switch source {
        case SourceID.hn:
            return HnFeed.shortLabel(name: sub.name)
        case SourceID.x:
            return XFeed.label(sub.channelID.description, name: sub.name)
        case SourceID.rss:
            return sub.name ?? URL(string: sub.id)?.host ?? "RSS"
        default:
            return sub.name ?? String(localized: .commonChannelFallback(sub.channelID.description))
        }
    }

}

/// 单频道 timeline（TG）：复用 MessageListView，store 按频道现建（无快照、无轮询）。
struct ChannelTimelineScreen: View {
    let subscription: SourceSub

    @Environment(ReaderSession.self) private var reader
    @State private var store: TimelineStore?

    var body: some View {
        Group {
            if let store {
                MessageListView(store: store, emptyLabel: .subscriptionsChannelEmpty)
            } else {
                Color.clear
            }
        }
        .readerNavigationTitle(subscription.name
            ?? String(localized: .commonChannelFallback(subscription.channelID.description)))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if store == nil, let channelID = subscription.channelID.intValue {
                store = reader.makeChannelStore(channelID: channelID)
            }
        }
    }
}

/// HN feed timeline：v1 单 feed（front）= source=hn 的全量视图；
/// 无 TG 专属能力（fetch-older 上拉、频道头像等自动缺席）。
struct HnFeedTimelineScreen: View {
    let subscription: SourceSub

    @Environment(ReaderSession.self) private var reader
    @State private var store: TimelineStore?

    var body: some View {
        Group {
            if let store {
                MessageListView(store: store, emptyLabel: .subscriptionsHnEmpty)
            } else {
                Color.clear
            }
        }
        .readerNavigationTitle(HnFeed.label(name: subscription.name))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if store == nil {
                store = reader.makeHnStore()
            }
        }
    }
}

/// 单个 X feed 的 timeline（For You 或某个关注人）：X 是第一个「一个信源多个 feed」
/// 的源，所以 store 要带 feed 作用域。For You **不进聚合流**（一天 ~1000 条会淹没
/// TG/HN），这个界面就是它唯一的入口。
struct XFeedTimelineScreen: View {
    let subscription: SourceSub

    @Environment(ReaderSession.self) private var reader
    @State private var store: TimelineStore?

    private var feed: String { subscription.channelID.description }

    var body: some View {
        Group {
            if let store {
                MessageListView(store: store, emptyLabel: .subscriptionsXEmpty)
            } else {
                Color.clear
            }
        }
        .readerNavigationTitle(XFeed.label(feed, name: subscription.name))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if store == nil {
                store = reader.makeXStore(feed: feed)
            }
        }
    }
}

/// 单个 feed 的 timeline（RSS）：feed key 就是整个 feed URL——这个源的订阅键
/// 是读者输入的东西本身。RSS 条目全部进聚合流，所以这里是「只看这个博客」，
/// 而不是（像 For You 那样）唯一的入口。
struct RssFeedTimelineScreen: View {
    let subscription: SourceSub

    @Environment(ReaderSession.self) private var reader
    @State private var store: TimelineStore?

    private var feed: String { subscription.channelID.description }

    var body: some View {
        Group {
            if let store {
                MessageListView(store: store, emptyLabel: .subscriptionsRssEmpty)
            } else {
                Color.clear
            }
        }
        .readerNavigationTitle(RssFeed.label(feed, name: subscription.name))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if store == nil {
                store = reader.makeRssStore(feed: feed)
            }
        }
    }
}
