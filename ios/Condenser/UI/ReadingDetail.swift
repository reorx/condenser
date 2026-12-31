import CondenserKit
import SwiftUI

/// 四种来源共用一个可见层。只有文章滚动，子层关闭时不替换滚动容器。
struct ReadingDetail<Avatar: View, Story: View>: View {
    let item: TimelineItem
    let title: String
    let subtitle: String
    let annotations: ItemAnnotationsModel
    let onToggleSaved: () -> Void
    var article: ArticleContent?
    var text: () -> String? = { nil }
    @ViewBuilder let avatar: () -> Avatar
    @ViewBuilder let story: () -> Story

    @Environment(ReaderSession.self) private var reader
    @Environment(\.detailColumnDismiss) private var columnDismiss
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var height
    @State private var safari: SafariItem?
    @State private var media: MediaPresentation?
    @State private var selecting = false
    @State private var editing = false
    @FocusState private var closeFocused: Bool

    private var childPresented: Bool {
        editing || annotations.editingComment || media != nil || safari != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    story()
                    AnnotationFooterView(model: annotations)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ItemActionBar(item: item, article: article, safari: $safari,
                              editing: $editing, onToggleSaved: onToggleSaved)
            }
        }
        .onAppear {
            if Platform.isMac { closeFocused = true }
            let isArticle = item.rss != nil || item.x?.article != nil
            annotations.configure(
                item: reader.records.currentVersion(of: item), api: reader.api,
                blocks: isArticle ? article?.document.textBlocks : text().map { [$0] },
                usesBlocks: isArticle, records: reader.records,
                onChange: { [records = reader.records, item] _, values in
                    records.updateAnnotations(values, for: item)
                },
                onSelectionChange: { [selection = $selecting] in selection.wrappedValue = $0 }
            )
        }
        .readingFontScale()
        .detailSheetPresentation(blocked: childPresented || selecting)
        .externalLinks(safari: $safari)
        .sheet(item: $safari) { page in
            SafariView(url: page.url).ignoresSafeArea()
        }
        .mediaEntries(item: $media, safari: $safari)
    }

    private var header: some View {
        HStack(spacing: 10) {
            avatar().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .readingFont(.headline, weight: .semibold)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if height != .compact && !subtitle.isEmpty {
                    Text(subtitle)
                        .readingFont(.footnote)
                        .foregroundStyle(Color.feedMetadata)
                        // 英文的「转发自 · 日期」一行放不下，换行比截掉日期好
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button {
                if let columnDismiss { columnDismiss() } else { dismiss() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 32, height: 32)
                    .background(Color(.secondarySystemBackground), in: Circle())
            }
            .buttonStyle(FeedButtonStyle())
            .accessibilityLabel(.detailClose)
            .accessibilityHint(.detailCloseHint)
            .help(.detailClose)
            .keyboardShortcut(.cancelAction)
            .focused($closeFocused)
            .disabled(childPresented)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, height == .compact ? 0 : 8)
    }
}
