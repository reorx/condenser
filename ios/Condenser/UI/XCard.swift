import SwiftUI
import CondenserKit

/// X 的方形标记（前景色底 + 反色字），列表/详情的信源图标位；
/// For You 没有作者头像可用，用它顶上。
struct XGlyph: View {
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22)
            .fill(Color.primary)
            .frame(width: size, height: size)
            .overlay {
                Text(verbatim: "𝕏")
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(Color(.systemBackground))
            }
    }
}

/// 推文作者头像：后端 unavatar 代理（bird 输出里没有头像 URL），
/// 404 回退按 handle 稳定取色的字母头像——For You 一屏 ~46 个不同作者，
/// 头像是最强的定位线索，全字母的话几乎无效。
struct XAvatarView: View {
    let handle: String?
    let name: String?
    var size: CGFloat = 36

    @Environment(ReaderSession.self) private var reader
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackColor
                Text(initial)
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .avatarImage($image, size: size, request: handle.flatMap {
            $0.isEmpty ? nil : reader.api.authedRequest(reader.api.xAvatarURL(handle: $0))
        })
    }

    private var initial: String {
        (name ?? handle).flatMap { $0.first.map(String.init) }?.uppercased() ?? "#"
    }

    private var fallbackColor: Color {
        let seed = (handle ?? name ?? "?").unicodeScalars.reduce(0) { $0 + Int($1.value) }
        let palette: [Color] = [.blue, .green, .orange, .pink, .purple, .teal, .indigo, .red]
        return palette[abs(seed) % palette.count]
    }
}

/// 作者靠左，原站计数与个人偏好分开。主帖与引用各自使用自己的媒体定位。
struct XCard: View {
    let item: TimelineItem
    let tweet: XTweet
    /// 收藏列表不展示未读点
    var showsUnread = true
    var onToggleSaved: () -> Void
    var onFeedback: (ItemFeedback) -> Void
    var onReason: (ItemFeedbackReason) -> Void
    /// 点击第 i 张图片（timeline 直接全屏查看，不经详情 sheet）
    var onOpenPhoto: ((Int) -> Void)? = nil

    var body: some View {
        FeedCard(item: item, showsUnread: showsUnread, author: tweet.displayName,
                 caption: captionText, onToggleSaved: onToggleSaved) {
            XAvatarView(handle: tweet.authorHandle, name: tweet.authorName)
        } content: {
            if let handle = tweet.rtOfHandle {
                Label(.xRetweetedFrom(handle), systemImage: "arrow.2.squarepath")
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            if let body = tweet.bodyText {
                TruncatableText(text: body, urlEntities: tweet.urls).equatable()
            }
            if let article = tweet.article, article.title != nil {
                XArticleCard(article: article, showsFullTextHint: true)
            }
            MediaGrid(targets: item.mediaTargets(), onOpenPhoto: onOpenPhoto)
            if let quote = tweet.quote {
                XQuoteCard(quote: quote, targets: item.mediaTargets(part: .quote))
            }
            footer
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if let metrics = tweet.metrics {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            primaryCounts(metrics)
                            count(metrics.retweetCount, .xRetweets(metrics.retweetCount), "arrow.2.squarepath")
                        }
                        HStack(spacing: 8) { primaryCounts(metrics) }
                        VStack(alignment: .leading, spacing: 4) { primaryCounts(metrics) }
                    }
                }
                if let verdict = tweet.verdict, verdict.isFinding {
                    XVerdictBadge(verdict: verdict)
                }
            }
            Spacer(minLength: 0)
            XFeedbackButtons(feedback: item.feedback, onFeedback: onFeedback, onReason: onReason)
                .fixedSize()
        }
        .readingFont(.footnote)
        .foregroundStyle(Color.feedMetadata)
    }

    @ViewBuilder private func primaryCounts(_ metrics: XMetrics) -> some View {
        count(metrics.likeCount, .xLikes(metrics.likeCount), "heart")
        count(metrics.replyCount, .xReplies(metrics.replyCount), "bubble.right")
    }

    private func count(_ number: Int, _ name: LocalizedStringResource, _ icon: String) -> some View {
        Label {
            Text(number, format: .number.notation(.compactName))
        } icon: {
            Image(systemName: icon)
        }
        .labelStyle(CompactMetaLabelStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
    }

    private var captionText: String {
        let stamp = feedTimestamp(tweet.createdAt ?? item.datetime)
        if let handle = tweet.authorHandle, tweet.authorName != nil {
            return "@\(handle) · \(stamp)"
        }
        return stamp
    }
}

/// 长文卡：标题 + ~200 字符预览（timeline 查询只给得到这两样）。正文由 probe 抓推文时
/// 顺手读 TweetDetail 带上来，在详情里渲染（`XDetailSheet`），卡片上只提示一句有没有
struct XArticleCard: View {
    let article: XArticle
    /// 卡片上用：服务端已有正文时在预览下挂一行「展开全文」（2026-09-16），没有时挂一行
    /// 灰字「暂未获取全文」（2026-09-17）——正文随推文一起抓之后，没有就是 probe 没拿到，
    /// 不再是「还在路上」，浏览时就该看见。只是提示，卡片本身不展开（正文只在详情里出现
    /// 一次，高亮只能有一份底本），点整张卡进详情。老载荷没有 `hasContent`，两句都不挂。
    /// 详情 sheet 的回落态也画这张卡，那里不挂（sheet 自己在卡下面说）
    var showsFullTextHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = article.title {
                Text(title)
                    .readingFont(.articleTitle, weight: .semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let preview = article.previewText {
                Text(preview)
                    .readingFont(.feedBody)
                    .foregroundStyle(Color.feedMetadata)
                    .lineLimit(4)
            }
            if showsFullTextHint, let hasContent = article.hasContent {
                if hasContent {
                    Text(.itemReadMore)
                        .readingFont(.footnote, weight: .medium)
                        .foregroundStyle(Color.feedAction)
                } else {
                    Text(.articleUnavailable)
                        .readingFont(.footnote)
                        .foregroundStyle(Color.feedMetadata)
                }
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// 引用正文去原帖。媒体按钮是同级元素，点击不会触发引用链接。
struct XQuoteCard: View {
    let quote: XQuote
    var targets: [MediaTarget] = []

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { openURL(quote.tweetURL) } label: {
                quoteBody
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FeedButtonStyle())
            .multilineTextAlignment(.leading)
            .accessibilityHint(.xOpenQuote)
            .help(.xOpenQuote)
            MediaGrid(targets: targets, compact: true)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var quoteBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                XAvatarView(handle: quote.authorHandle, name: quote.authorName, size: 24)
                    .accessibilityHidden(true)
                Text(quote.displayName)
                    .readingFont(.footnote, weight: .semibold)
                    .lineLimit(1)
                if let handle = quote.authorHandle, quote.authorName != nil {
                    Text(verbatim: "@\(handle)")
                        .readingFont(.footnote)
                        .foregroundStyle(Color.feedMetadata)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if let text = quote.text, !text.isEmpty {
                Text(xDisplayedText(text, urlEntities: quote.urls))
                    .readingFont(.feedBody)
                    .lineLimit(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// 推荐结论用文字和独立图标，避免与读者自己的拇指混淆。
struct XVerdictBadge: View {
    let verdict: XVerdict

    var body: some View {
        Label(verdict == .positive ? .verdictBadgePositive : .verdictBadgeNegative, systemImage: "sparkles")
            .labelStyle(CompactMetaLabelStyle())
            .foregroundStyle(Color.feedMetadata)
    }
}

struct XFeedbackButtons: View {
    let feedback: ItemFeedback?
    var onFeedback: (ItemFeedback) -> Void
    /// 缺省实现让还没接理由的调用点（如果有）照常编译成「不追问」
    var onReason: ((ItemFeedbackReason) -> Void)?

    @State private var askingReason = false

    var body: some View {
        HStack(spacing: 8) {
            button(.up, systemImage: "hand.thumbsup", tint: .feedAction)
            button(.down, systemImage: "hand.thumbsdown", tint: .pink)
        }
        .confirmationDialog(.feedbackAskReason, isPresented: $askingReason, titleVisibility: .visible) {
            ForEach(ItemFeedbackReason.offered, id: \.self) { reason in
                Button(reason.label) { onReason?(reason) }
            }
            // iOS 26 的紧凑弹层会省掉 cancel 角色，保留一项明确可选的跳过。
            Button(.feedbackSkipReason) {}
        }
    }

    private func button(_ side: ItemFeedback, systemImage: String, tint: Color) -> some View {
        let selected = feedback == side
        let action: LocalizedStringResource
        let hint: LocalizedStringResource
        if side == .up {
            action = selected ? .feedbackMoreUnmark : .feedbackMoreMark
            hint = selected ? .feedbackMoreUnmarkHint : .feedbackMoreMarkHint
        } else {
            action = selected ? .feedbackLessUnmark : .feedbackLessMark
            hint = selected ? .feedbackLessUnmarkHint : .feedbackLessMarkHint
        }
        return Button {
            onFeedback(side)
            // 只有「这一下确实把它标成了踩」才追问：撤销和改成赞都不该弹
            askingReason = onReason != nil && ItemFeedback.next(current: feedback, tapped: side) == .down
        } label: {
            FeedToggleIcon(symbol: systemImage, selected: selected, color: tint)
        }
        .buttonStyle(FeedButtonStyle())
        .accessibilityLabel(side == .up ? .feedbackMore : .feedbackLess)
        .accessibilityValue(selected ? .feedbackSelected : .feedbackNotSelected)
        .accessibilityHint(hint)
        .help(action)
    }
}
