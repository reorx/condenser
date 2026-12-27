import SwiftUI
import CondenserKit

/// 不预取。SwiftUI 会提前建立相邻的行和图集页，只给进入视口的图片发请求。
/// 无滚动容器的固定详情头也要加载。滚动时只交付尺寸或可见性变化。
extension GeometryProxy {
    var visibleImageSize: CGSize {
        if let viewport = bounds(of: .scrollView),
           !viewport.intersects(CGRect(origin: .zero, size: size)) { return .zero }
        return size
    }
}

struct ImageTaskID: Equatable {
    let url: URL?
    let purpose: ImagePurpose
}

/// 父级固定缩略图尺寸，解码结果不参与测量。
struct AuthedAsyncImage: View {
    let request: URLRequest
    var contentMode: ContentMode = .fill

    @Environment(\.displayScale) private var scale
    @State private var edge: CGFloat = 0
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        let purpose = ImagePurpose.thumbnail(Int(ceil(edge * scale)))
        Color(.secondarySystemBackground).overlay {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed {
                Image(systemName: "photo")
                    .foregroundStyle(.tertiary)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            let size = proxy.visibleImageSize
            return max(size.width, size.height)
        } action: { edge = $0 }
        .task(id: ImageTaskID(url: request.url, purpose: purpose)) {
            image = nil
            guard edge > 0 else { return }
            failed = false
            do {
                let loaded = try await ImageLoader.shared.load(request, for: purpose)
                guard !Task.isCancelled else { return }
                image = loaded
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear { image = nil }
    }
}

/// 频道头像：/api/channels/{id}/avatar，失败回退彩色首字母。
/// channelID 为 nil（如转发来源只有署名没有 peer id）时不发请求，直接首字母兜底。
struct ChannelAvatarView: View {
    let channelID: Int?
    let title: String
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
        .avatarImage($image, size: size, request: channelID.map {
            reader.api.authedRequest(reader.api.avatarURL(channelID: $0))
        })
    }

    private var initial: String {
        title.first.map(String.init)?.uppercased() ?? "#"
    }

    private var fallbackColor: Color {
        // 与 web 版一致的思路：按 id 稳定取色（无 id 时按标题字符稳定取色）
        let seed = channelID ?? title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        let palette: [Color] = [.blue, .green, .orange, .pink, .purple, .teal, .indigo, .red]
        return palette[abs(seed) % palette.count]
    }
}

private struct AvatarImage: ViewModifier {
    @Binding var image: UIImage?
    @State private var visible = false
    let size: CGFloat
    let request: URLRequest?
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        // 列表、引用、详情和订阅的同一头像共用当前最大显示尺寸（40 pt）。
        let purpose = ImagePurpose.avatar(Int(ceil(max(size, 40) * scale)))
        content
            .onGeometryChange(for: Bool.self) { $0.visibleImageSize != .zero } action: { visible = $0 }
            .task(id: ImageTaskID(url: visible ? request?.url : nil, purpose: purpose)) {
                image = nil
                guard visible, let request else { return }
                let loaded = try? await ImageLoader.shared.load(request, for: purpose)
                if !Task.isCancelled { image = loaded }
            }
            .onDisappear { image = nil }
    }
}

extension View {
    func avatarImage(_ image: Binding<UIImage?>, size: CGFloat, request: URLRequest?) -> some View {
        modifier(AvatarImage(image: image, size: size, request: request))
    }
}
