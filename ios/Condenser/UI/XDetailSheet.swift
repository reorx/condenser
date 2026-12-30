import SwiftUI
import CondenserKit

struct XDetailSheet: View {
    let item: TimelineItem
    let tweet: XTweet
    var onToggleSaved: () -> Void
    var onFeedback: (ItemFeedback) -> Void
    var onReason: (ItemFeedbackReason) -> Void

    @State private var annotations = ItemAnnotationsModel()
    @State private var article: ArticleContent?

    var body: some View {
        ReadingDetail(item: item, title: tweet.displayName, subtitle: subtitle,
                      annotations: annotations, onToggleSaved: onToggleSaved, article: article,
                      text: { tweet.bodyText.map { xDisplayedText($0, urlEntities: tweet.urls) } }) {
            XAvatarView(handle: tweet.authorHandle, name: tweet.authorName, size: 40)
        } story: {
            if let handle = tweet.rtOfHandle {
                Label(.xRetweetedFrom(handle), systemImage: "arrow.2.squarepath")
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            if let longPost = tweet.article {
                if let body = tweet.bodyText {
                    SelectableTextView(text: body, urlEntities: tweet.urls,
                                       onSelectionChange: { annotations.onSelectionChange?($0) })
                }
                if let title = longPost.title {
                    Text(title)
                        .readingFont(.articleTitle, weight: .semibold)
                        .accessibilityAddTraits(.isHeader)
                }
                DetailArticle(item: item, annotations: annotations, content: $article) {
                    if let preview = longPost.previewText {
                        Text(preview).readingFont(.body)
                    }
                }
            } else if let body = tweet.bodyText {
                AnnotatedTextView(text: body, urlEntities: tweet.urls, model: annotations)
            }
            MediaGrid(targets: item.mediaTargets())
            if let quote = tweet.quote {
                XQuoteCard(quote: quote, targets: item.mediaTargets(part: .quote))
            }
            if let metrics = tweet.metrics {
                Text(.xLikesAndReplies(metrics.likeCount, metrics.replyCount))
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            Divider()
            feedbackRow
            evidence
        }
    }

    private var subtitle: String {
        [tweet.authorHandle.map { "@\($0)" },
         tweet.createdAt?.formatted(date: .abbreviated, time: .shortened)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var evidence: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                infoSection
                if let metrics = tweet.metrics {
                    Text(.xRetweetCount(metrics.retweetCount))
                        .readingFont(.footnote)
                        .foregroundStyle(Color.feedMetadata)
                }
                if let verdict = tweet.verdict {
                    verdictSection(verdict)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack {
                Text(.verdictSection)
                Spacer(minLength: 4)
                if let verdict = tweet.verdict, verdict.isFinding {
                    XVerdictBadge(verdict: verdict)
                }
            }
            .frame(minHeight: 44)
            .readingFont(.subheadline, weight: .medium)
            .foregroundStyle(Color.feedAction)
        }
        .tint(Color.feedAction)
    }

    /// 理由只在这里回显：卡片上不画（每条都挂个 chip 太吵），
    /// 但过一阵回头想知道「当初那个踩到底嫌的是什么」时，答案得找得到。
    private var feedbackRow: some View {
        HStack {
            Text(.feedbackMine)
                .readingFont(.subheadline, weight: .medium)
            Spacer()
            if let reason = item.feedbackReason {
                Text(reason.label)
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            XFeedbackButtons(feedback: item.feedback, onFeedback: onFeedback, onReason: onReason)
                .readingFont(.body)
        }
    }

    /// 判定与它的证据。neutral 也在这里显示——卡片上不画是因为它不是结论，
    /// 但你专门点进来问「它怎么看这条」时，「没表态」本身就是答案。
    private func verdictSection(_ verdict: XVerdict) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(.verdictTitle)
                    .readingFont(.subheadline, weight: .medium)
                Spacer()
                Text(verdictLabel(verdict))
                    .readingFont(.subheadline)
                    .foregroundStyle(verdictTone(verdict))
            }
            if let score = tweet.verdictMeta?.score {
                Text(.verdictScore(String(format: "%.2f", score)))
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            if let reason = tweet.verdictMeta?.reason {
                reasonLabel(reason)
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            ForEach(tweet.verdictMeta?.neighbors ?? [], id: \.tweetID) { neighbor in
                XVerdictNeighborRow(neighbor: neighbor)
            }
            // ensemble（判定 v2 步骤 4）：每个开口的通道一行，各自的投票 + 各自的证据。
            // 旧判定没有 channels 块，这一段整体不出现。
            if let channels = tweet.verdictMeta?.channels, !channels.isEmpty {
                Text(.verdictVotes)
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
                ForEach(channels.sorted(by: { $0.key < $1.key }), id: \.key) { key, channel in
                    XVerdictChannelRow(key: key, channel: channel)
                }
            }
            if let model = tweet.verdictMeta?.model {
                Text(model)
                    .readingFont(.caption2)
                    .foregroundStyle(Color.feedMetadata)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            infoRow(.xFrom, XFeed.label(tweet.feed, name: nil))
            if let created = tweet.createdAt {
                infoRow(.xPublishedAt, created.formatted(date: .abbreviated, time: .shortened))
            }
            // For You 按抓取时刻排序，两个时间都摆出来才解释得清位置
            if let seen = tweet.firstSeenAt {
                infoRow(.xFetchedAt, seen.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .readingFont(.footnote)
        .foregroundStyle(Color.feedMetadata)
    }

    private func infoRow(_ label: LocalizedStringResource, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
            Text(value).foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
    }

    private func verdictLabel(_ verdict: XVerdict) -> LocalizedStringResource {
        switch verdict {
        case .positive: .verdictResultPositive
        case .negative: .verdictResultNegative
        case .neutral: .verdictResultNeutral
        case .other: .verdictResultUnknown
        }
    }

    private func verdictTone(_ verdict: XVerdict) -> Color {
        switch verdict {
        case .positive: .green
        case .negative: .pink
        default: .secondary
        }
    }

    private func reasonLabel(_ reason: String) -> Text {
        switch reason {
        case "out_of_domain": Text(.verdictReasonOutOfDomain)
        case "no_text": Text(.verdictReasonNoText)
        default: Text(reason)
        }
    }
}

/// ensemble 的一行通道投票：通道名（reader 的语言）+ 投票 + 分数，
/// 证据（A 的账号记录 / C 的属性 / D 的词）作小字第二行——B 的证据就是上面的近邻列表，
/// 不重复画。
struct XVerdictChannelRow: View {
    let key: String
    let channel: XVerdictChannel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                name
                if let verdict = channel.verdict {
                    Text(voteLabel(verdict))
                        .foregroundStyle(tone(verdict))
                }
                if channel.shadow == true {
                    Text(.verdictSignalShadow)
                        .foregroundStyle(Color.feedMetadata)
                }
                Spacer(minLength: 0)
                Text(String(format: "%.2f", channel.score))
                    .foregroundStyle(Color.feedMetadata)
                    .monospacedDigit()
            }
            if let record = channel.record {
                Text(record)
                    .readingFont(.caption2)
                    .foregroundStyle(Color.feedMetadata)
                    .lineLimit(1)
            } else if !channel.evidence.isEmpty {
                Text(channel.evidence.map { "\($0.name) \(String(format: "%+.2f", $0.weight))" }
                    .joined(separator: " · "))
                    .readingFont(.caption2)
                    .foregroundStyle(Color.feedMetadata)
                    .lineLimit(2)
            }
        }
        .readingFont(.footnote)
    }

    private var name: Text {
        switch key {
        case "a": Text(.verdictSignalAuthor)
        case "b": Text(.verdictSignalTopic)
        case "c": Text(.verdictSignalAttributes)
        case "d": Text(.verdictSignalWords)
        default: Text(key)
        }
    }

    private func voteLabel(_ verdict: XVerdict) -> LocalizedStringResource {
        switch verdict {
        case .positive: .verdictVotePositive
        case .negative: .verdictVoteNegative
        case .neutral: .verdictVoteNeutral
        case .other: .verdictVoteUnknown
        }
    }

    private func tone(_ verdict: XVerdict) -> Color {
        switch verdict {
        case .positive: .green
        case .negative: .pink
        default: .secondary
        }
    }
}

/// 一条投过票的近邻：作者 + 标签 + 距离，点击去看原推。
/// 一串裸 tweet id 解释不了任何事，handle 是 ingest 时顺手存下的。
struct XVerdictNeighborRow: View {
    let neighbor: XVerdictNeighbor

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(tone)
            Text(neighbor.handle.map { "@\($0)" } ?? neighbor.tweetID)
                .lineLimit(1)
            Text(.verdictDistance(String(format: "%.2f", neighbor.distance)))
                .foregroundStyle(Color.feedMetadata)
            Spacer(minLength: 0)
        }
        .readingFont(.footnote)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture {
            openURL(xTweetURL(id: neighbor.tweetID, handle: neighbor.handle))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
        .accessibilityHint(.xOpenTweet)
        .help(.xOpenTweet)
    }

    private var icon: String {
        switch neighbor.label {
        case "down": "hand.thumbsdown.fill"
        case "save": "star.fill"
        default: "hand.thumbsup.fill"
        }
    }

    private var tone: Color {
        switch neighbor.label {
        case "down": .pink
        case "save": .orange
        default: .green
        }
    }
}
