import Foundation

/// 认证图片手动缓存。请求的本地标记只用于校验；落盘的缓存键不带 Authorization。
public final class SessionImageCache: @unchecked Sendable {
    private let api: APIClient
    private let cache: URLCache
    private let lock = NSLock()
    private var invalid = false

    public convenience init(api: APIClient, scope: SessionScope, root: URL? = nil) {
        self.init(api: api, scope: scope, root: root) { directory in
            URLCache(memoryCapacity: 64 * 1024 * 1024,
                     diskCapacity: scope.debug ? 0 : 512 * 1024 * 1024, directory: directory)
        }
    }

    init(api: APIClient, scope: SessionScope, root: URL? = nil, makeCache: (URL) -> URLCache) {
        self.api = api
        let root = root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = root.appendingPathComponent("condenser-images-\(scope.namespace)", isDirectory: true)
        cache = makeCache(directory)
    }

    public func data(for request: URLRequest) -> Data? {
        lock.withLock {
            guard !invalid, api.ownsResource(request), let url = request.url else { return nil }
            return cache.cachedResponse(for: URLRequest(url: url))?.data
        }
    }

    public func store(_ data: Data, response: URLResponse, for request: URLRequest) {
        lock.withLock {
            guard !invalid, api.ownsResource(request), let url = request.url else { return }
            cache.storeCachedResponse(CachedURLResponse(response: response, data: data), for: URLRequest(url: url))
        }
    }

    public func invalidate() {
        lock.withLock {
            invalid = true
            cache.removeAllCachedResponses()
        }
    }
}
