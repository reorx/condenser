import SwiftUI
import CondenserKit

/// 按钮只发意图。菜单收起、字号变化、记录刷新都不替换正在展示的编辑页或分享任务。
struct ItemActionBar: View {
    let item: TimelineItem
    let article: ArticleContent?
    @Binding var safari: SafariItem?
    @Binding var editing: Bool
    let onToggleSaved: () -> Void

    @Environment(ReaderSession.self) private var reader
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var sheet: Sheet?
    @State private var shareRequest: ShareCard?
    @State private var copied: Receipt?

    private enum Sheet: Int, Identifiable {
        case note, forward
        var id: Int { rawValue }
    }

    private struct Receipt {
        let id = UUID()
        let action: DetailActions.Action
    }

    private var latest: TimelineItem { reader.records.currentVersion(of: item) }
    private var actions: DetailActions {
        DetailActions(item: latest,
                      telegramUsername: item.telegram.flatMap { reader.channelUsername(for: $0) },
                      bodyReady: article != nil)
    }

    var body: some View {
        let plan = actions
        VStack(spacing: 0) {
            Divider()
            controls(plan)
                .buttonStyle(FeedButtonStyle())
                .foregroundStyle(Color.feedAction)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .background(.background)
        .sheet(item: $sheet, onDismiss: { editing = false }) { route in
            switch route {
            case .note:
                ItemNoteSheet(reader: reader, item: latest).environment(reader)
            case .forward:
                ForwardDialog(itemKey: latest.key, isTelegram: latest.source == SourceID.telegram)
                    .environment(reader)
            }
        }
        .modifier(ShareImagePresentation(reader: reader, originalURL: plan.originalURL, request: $shareRequest))
        .sensoryFeedback(.impact(weight: .light), trigger: copied?.id) { _, new in new != nil }
        .task(id: copied?.id) {
            guard let id = copied?.id else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, copied?.id == id else { return }
            copied = nil
        }
        #if DEBUG
        .task(id: plan.canShareImage) {
            if plan.canShareImage, ProcessInfo.processInfo.environment["CONDENSER_DEBUG_SHARE"] == "1" {
                share()
            }
        }
        #endif
    }

    @ViewBuilder private func controls(_ plan: DetailActions) -> some View {
        // 私有消息和无链接文章从收藏开始，直接均分剩余宽度。
        let source = plan.primary.first.flatMap { $0 == .save ? nil : $0 }
        let tools = plan.primary.dropFirst(source == nil ? 0 : 1)
        if size.isAccessibilitySize, let source {
            VStack(spacing: 4) {
                sourceButton(source, plan: plan).frame(maxWidth: .infinity)
                HStack(spacing: 0) { buttons(tools, plan: plan) }
            }
        } else {
            HStack(spacing: 0) {
                if let source { sourceButton(source, plan: plan) }
                buttons(tools, plan: plan)
            }
        }
    }

    private func buttons(_ tools: ArraySlice<DetailActions.Action>, plan: DetailActions) -> some View {
        ForEach(tools, id: \.self) { action in
            switch action {
            case .save:
                let saved = latest.isSaved
                Button(action: onToggleSaved) {
                    FeedToggleIcon(symbol: "star", selected: saved,
                                   color: scheme == .dark ? .yellow : Color(red: 0.66, green: 0.34, blue: 0))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(.itemSave)
                .accessibilityValue(saved ? .itemSaved : .itemNotSaved)
                .accessibilityHint(saved ? .itemUnsaveHint : .itemSaveHint)
                .help(saved ? .itemUnsave : .itemSave)
            case .note:
                Button { present(.note) } label: {
                    icon(plan.hasNote ? "square.and.pencil.circle.fill" : "square.and.pencil")
                        .foregroundStyle(plan.hasNote ? (scheme == .dark ? Color.cyan : .indigo) : .feedAction)
                        .animation(animation, value: plan.hasNote)
                }
                .accessibilityLabel(.noteTitle)
                .accessibilityValue(plan.hasNote ? .noteAdded : .noteNotAdded)
                .accessibilityHint(plan.hasNote ? .noteEdit : .noteAdd)
                .help(plan.hasNote ? .noteEditMine : .noteAddMine)
            case .copyLink:
                let done = copied?.action == .copyLink
                Button { copy(plan.originalURL?.absoluteString, action: .copyLink) } label: {
                    icon(done ? "checkmark" : "link")
                        .foregroundStyle(done ? (scheme == .dark ? Color.mint : Color(red: 0, green: 0.44, blue: 0.2)) : .feedAction)
                        .animation(animation, value: done)
                }
                .accessibilityLabel(.commonCopyLink)
                .accessibilityValue(done ? Text(.commonCopied) : Text(verbatim: ""))
                .accessibilityHint(.actionCopyLinkHint)
                .help(done ? .commonCopied : .commonCopyLink)
            case .more:
                Menu {
                    ForEach(plan.more, id: \.self) { menuItem($0, plan: plan) }
                } label: {
                    if shareRequest != nil {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        icon(copied?.action == .copyText ? "checkmark" : "ellipsis")
                    }
                }
                .menuIndicator(.hidden)
                .menuOrder(.fixed)
                .accessibilityLabel(.actionMore)
                .accessibilityHint(.actionMoreHint)
                .help(shareRequest == nil ? .actionMore : .shareGenerating)
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder private func sourceButton(_ source: DetailActions.Action, plan: DetailActions) -> some View {
        switch source {
        case .openX:
            Button { open(plan.originalURL, purify: false) } label: {
                XOriginalMark()
                    .fill(Color.feedAction, style: FillStyle(eoFill: true))
                    .frame(width: 22, height: 22)
                    .frame(width: 44, height: 44)
                    .background(Color.feedAction.opacity(0.09), in: Circle())
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(.commonOpenInX)
            .accessibilityHint(.actionOpenTweetHint)
            .help(.commonOpenInX)
        case .openTelegram:
            sourceLink(.commonOpenInTelegram, icon: "paperplane", url: plan.originalURL)
        case .openArticle:
            sourceLink(.itemOpenOriginal, icon: "arrow.up.right", url: plan.originalURL)
        case .hnComments:
            sourceLink(.hnComments, icon: "bubble.right", url: item.hn?.commentsURL)
        default:
            EmptyView()
        }
    }

    private func sourceLink(_ title: LocalizedStringResource, icon: String, url: URL?) -> some View {
        Button { open(url) } label: {
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: icon).fixedSize(horizontal: true, vertical: false)
                Text(title).fixedSize(horizontal: true, vertical: false)
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
            .readingFont(.subheadline, weight: .semibold)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(Color.feedAction.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        }
        .layoutPriority(1)
        .help(title)
    }

    @ViewBuilder private func menuItem(_ action: DetailActions.Action, plan: DetailActions) -> some View {
        switch action {
        case .forward:
            Button(.forwardTitle, systemImage: "arrowshape.turn.up.forward") { present(.forward) }
        case .shareImage:
            Button(.shareImage, systemImage: "square.and.arrow.up") { share() }
                .disabled(!plan.canShareImage || shareRequest != nil)
                .help(plan.canShareImage ? .shareImage : .shareBodyNotReady)
        case .authorProfile:
            Button(.actionAuthorProfile, systemImage: "person") { open(item.x?.profileURL, purify: false) }
        case .copyText:
            Button(.actionCopyText, systemImage: "doc.on.doc") { copy(item.telegram?.text, action: action) }
        case .hnComments:
            Button(.hnComments, systemImage: "bubble.right") { open(item.hn?.commentsURL) }
        default:
            EmptyView()
        }
    }

    private var animation: Animation? { reduceMotion ? nil : .easeOut(duration: 0.15) }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 21, weight: contrast == .increased ? .bold : .regular))
            .contentTransition(.opacity)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func open(_ url: URL?, purify: Bool = true) {
        guard let url else { return }
        openExternalURL(url, purify: purify) { safari = SafariItem(url: $0) }
    }

    private func present(_ route: Sheet) {
        editing = true
        sheet = route
    }

    private func copy(_ text: String?, action: DetailActions.Action) {
        guard let text else { return }
        UIPasteboard.general.string = text
        copied = Receipt(action: action)
        UIAccessibility.post(
            notification: .announcement,
            argument: String(localized: action == .copyText ? .actionTextCopied : .actionLinkCopied))
    }

    private func share() {
        shareRequest = ShareCard.build(item: latest,
            channelTitle: item.telegram.map { reader.channelTitle(for: $0) },
            articleBlocks: article?.document.blocks)
    }
}

/// 原型中的 24 × 24 矢量路径，避免依赖字体里是否有对应字形。
private struct XOriginalMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines([CGPoint(x: 2, y: 2), CGPoint(x: 8.4, y: 2), CGPoint(x: 13.35, y: 8.67),
                       CGPoint(x: 19.2, y: 2), CGPoint(x: 21.44, y: 2), CGPoint(x: 14.41, y: 10.04),
                       CGPoint(x: 22.7, y: 22), CGPoint(x: 16.3, y: 22), CGPoint(x: 10.8, y: 14.49),
                       CGPoint(x: 4.23, y: 22), CGPoint(x: 2, y: 22), CGPoint(x: 9.73, y: 13.14)])
        path.closeSubpath()
        path.addLines([CGPoint(x: 5.12, y: 3.6), CGPoint(x: 17.1, y: 20.4),
                       CGPoint(x: 19.58, y: 20.4), CGPoint(x: 7.58, y: 3.6)])
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}
