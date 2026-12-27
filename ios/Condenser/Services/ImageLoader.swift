import UIKit
import ImageIO
import CondenserKit

/// 保留 shared.load 入口；捕获发起时的会话，不允许旧任务使用新账号的图片缓存。
final class ImageLoader {
    static let shared = ImageLoader()

    private struct Context {
        let api: APIClient
        let cache: SessionImageCache
        let session: URLSession
        let pool = ImagePool<UIImage>()
    }

    private let lock = NSLock()
    private var current: Context?

    private init() {
        // 与单例同寿命，内存警告只清解码图，不影响正在显示的视图和磁盘缓存。
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            let context = self.lock.withLock { self.current }
            context?.pool.clear()
        }
    }

    @MainActor
    func configure(api: APIClient, scope: SessionScope) {
        reset()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let context = Context(api: api, cache: SessionImageCache(api: api, scope: scope),
                              session: URLSession(configuration: config))
        lock.withLock { current = context }
    }

    @MainActor
    func reset() {
        let previous = lock.withLock {
            defer { current = nil }
            return current
        }
        previous?.pool.invalidate()
        previous?.session.invalidateAndCancel()
        previous?.cache.invalidate()
    }

    func load(_ request: URLRequest, for purpose: ImagePurpose) async throws -> UIImage {
        guard let context = lock.withLock({ current }), context.api.ownsResource(request),
              let url = request.url else { throw CancellationError() }
        let image = try await context.pool.load(url, for: purpose) {
            let image = try await Self.fetch(request, for: purpose, in: context)
            guard let bitmap = image.cgImage else { throw APIError.invalidResponse }
            return (image, bitmap.bytesPerRow, bitmap.height)
        }
        guard context.api.isActive, lock.withLock({ current?.pool === context.pool })
        else { throw CancellationError() }
        return image
    }

    private static func fetch(_ request: URLRequest, for purpose: ImagePurpose,
                              in context: Context) async throws -> UIImage {
        try Task.checkCancellation()
        if let data = context.cache.data(for: request), let image = Self.decode(data, for: purpose) {
            try Task.checkCancellation()
            guard context.api.isActive else { throw CancellationError() }
            return image
        }
        let (data, response) = try await context.session.data(for: request)
        try Task.checkCancellation()
        guard context.api.isActive else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode == 401, let url = response.url, context.api.sameOrigin(url) {
            await context.api.reportUnauthorized()
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode), let image = Self.decode(data, for: purpose) else {
            throw APIError.invalidResponse
        }
        try Task.checkCancellation()
        context.cache.store(data, response: response, for: request)
        guard context.api.isActive else { throw CancellationError() }
        return image
    }

    private static func decode(_ data: Data, for purpose: ImagePurpose) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let rotated = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let limit = purpose.limit(width: rotated ? height : width, height: rotated ? width : height)
        let thumbnail: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}
