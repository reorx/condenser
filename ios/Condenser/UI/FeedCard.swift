import CondenserKit
import SwiftUI

extension Color {
    // 不透明颜色，在系统背景、选中底色与摘要浅底上保留小字对比度。
    static let feedMetadata = Color(uiColor: UIColor { traits in
        if traits.accessibilityContrast == .high { return .label }
        return UIColor(white: traits.userInterfaceStyle == .dark ? 0.78 : 0.34, alpha: 1)
    })
    static let feedAction = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.46, green: 0.78, blue: 1, alpha: 1)
        }
        return UIColor(red: 0, green: 0.31, blue: 0.66, alpha: 1)
    })
}

struct FeedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// 只有图标跟随乐观状态变化，成功触感和报读由写入端统一处理。
struct FeedToggleIcon: View {
    let symbol: String
    let selected: Bool
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Image(systemName: selected ? symbol + ".fill" : symbol)
            .font(.system(size: 21, weight: contrast == .increased ? .bold : .regular))
            .foregroundStyle(selected ? color : Color.feedMetadata)
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: selected)
    }
}

struct FeedCard<Avatar: View, Content: View>: View {
    let item: TimelineItem
    let showsUnread: Bool
    let author: String
    let caption: String
    let onToggleSaved: () -> Void
    @ViewBuilder var avatar: () -> Avatar
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                avatar()
                    .frame(height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(author)
                        .readingFont(.feedBody, weight: contrast == .increased ? .bold : .semibold)
                        .lineLimit(size.isAccessibilitySize ? nil : 2)
                    HStack(spacing: 5) {
                        ReadStateDot(item: item, showsUnread: showsUnread)
                        Text(caption)
                            .foregroundStyle(Color.feedMetadata)
                    }
                    .readingFont(.footnote)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilitySortPriority(1)
                if showsUnread, item.hasNotes {
                    indicators.labelStyle(.iconOnly)
                }
                save
            }
            if !showsUnread, item.hasNotes {
                indicators
            }
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var save: some View {
        Button(action: onToggleSaved) {
            FeedToggleIcon(symbol: "star", selected: item.isSaved,
                           color: scheme == .dark ? .yellow : Color(red: 0.66, green: 0.34, blue: 0))
        }
        .buttonStyle(FeedButtonStyle())
        .accessibilityIdentifier("feed.save")
        .accessibilityLabel(.itemSave)
        .accessibilityValue(item.isSaved ? .itemSaved : .itemNotSaved)
        .accessibilityHint(item.isSaved ? .itemUnsaveHint : .itemSaveHint)
        .help(item.isSaved ? .itemUnsave : .itemSave)
        .accessibilitySortPriority(-1)
    }

    @ViewBuilder private var indicators: some View {
        HStack(spacing: 8) {
            if item.note?.isEmpty == false {
                Label(.itemHasNote, systemImage: "note.text")
            }
            if item.annotations?.isEmpty == false {
                Label(.itemHasHighlight, systemImage: "highlighter")
            }
        }
        .readingFont(.footnote, weight: .semibold)
        .foregroundStyle(Color.feedAction)
    }
}

func feedTimestamp(_ date: Date) -> String {
    switch MessageTimestamp.style(for: date) {
    case .relative: date.formatted(.relative(presentation: .named))
    case .absolute: date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// 仅文字占用外链热区，同行剩余空间交给卡片打开详情。
struct FeedTitle: View {
    let title: String
    let url: URL?
    var discussion = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let url {
            let action: LocalizedStringResource = discussion ? .hnOpenComments : .itemOpenOriginal
            Button { openURL(url) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    headline
                    if !discussion {
                        Image(systemName: "arrow.up.right")
                            .readingFont(.feedBody, weight: .semibold)
                            .foregroundStyle(Color.feedAction)
                            .accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(FeedButtonStyle())
            .accessibilityHint(Text(action))
            .help(action)
        } else {
            headline
        }
    }

    private var headline: some View {
        Text(title)
            .readingFont(.articleTitle, weight: .semibold)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
