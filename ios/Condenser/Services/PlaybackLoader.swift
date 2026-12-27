import AVFoundation
import CondenserKit
import UniformTypeIdentifiers

/// 一个打开动作对应一个 session。两个 delegate 都在 main 串行交接，网络在
/// URLSession 内部执行。只向 AVFoundation 提供虚拟 URL，所有 HTTP 走 HEAD 的原地址。
final class PlaybackLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private struct Transfer {
        let request: AVAssetResourceLoadingRequest
        let task: URLSessionDataTask
        let segment: Range<Int64>
        let end: Int64
        var data = Data()
    }

    private let head: URLRequest
    private let isActive: () -> Bool
    private var session: URLSession?
    private var info: PlaybackInfo?
    private var transfers: [Int: Transfer] = [:]
    private let onReady: (AVURLAsset) -> Void
    private let onError: (PlaybackFailure) -> Void

    init(head: URLRequest, isActive: @escaping () -> Bool, onReady: @escaping (AVURLAsset) -> Void,
         onError: @escaping (PlaybackFailure) -> Void) {
        self.head = head
        self.isActive = isActive
        self.onReady = onReady
        self.onError = onError
    }

    func start() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        self.session = session
        session.dataTask(with: head).resume()
    }

    func stop() {
        session?.invalidateAndCancel()
        session = nil
        let pending = transfers.values
        transfers.removeAll()
        for transfer in pending where !transfer.request.isCancelled {
            transfer.request.finishLoading(with: URLError(.cancelled))
        }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let info, session != nil else { return false }
        if let metadata = request.contentInformationRequest {
            metadata.contentType = UTType.mpeg4Movie.identifier
            metadata.contentLength = info.length
            metadata.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else {
            request.finishLoading()
            return true
        }
        let end = info.end(offset: data.requestedOffset,
                           length: data.requestsAllDataToEndOfResource ? nil : Int64(data.requestedLength))
        fetch(request, from: data.currentOffset, to: end)
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel request: AVAssetResourceLoadingRequest) {
        guard let transfer = transfers.first(where: { $0.value.request === request }) else { return }
        transfers.removeValue(forKey: transfer.key)?.task.cancel()
    }

    private func fetch(_ request: AVAssetResourceLoadingRequest, from offset: Int64, to end: Int64) {
        guard let session, !request.isCancelled else { return }
        guard isActive() else { return onError(.unauthorized) }
        guard let segment = info?.segment(from: offset, to: end) else {
            request.finishLoading()
            return
        }
        var get = head
        get.httpMethod = "GET"
        get.setValue("bytes=\(offset)-\(segment.upperBound - 1)", forHTTPHeaderField: "Range")
        let task = session.dataTask(with: get)
        transfers[task.taskIdentifier] = Transfer(request: request, task: task, segment: segment, end: end)
        task.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    // 在收正文前拒绝 200、范围偏差和类型错误，防止旧服务把整片送进内存。
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard session === self.session, let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        do {
            if let info {
                guard let transfer = transfers[dataTask.taskIdentifier] else {
                    completionHandler(.cancel)
                    return
                }
                try info.validate(http, segment: transfer.segment)
            } else {
                info = try PlaybackInfo(head: http)
            }
            completionHandler(.allow)
        } catch {
            completionHandler(.cancel)
            onError(error as? PlaybackFailure ?? .network)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        guard let remaining = transfers[id].map({ $0.segment.count - $0.data.count }) else { return }
        guard data.count <= remaining else { return onError(.invalidRange) }
        transfers[id]?.data.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard session === self.session else { return }
        guard isActive() else { return onError(.unauthorized) }
        if task.originalRequest?.httpMethod == "HEAD" {
            guard error == nil, info != nil else { return onError(.network) }
            let asset = AVURLAsset(url: URL(string: "condenser-video://local/\(UUID()).mp4")!)
            asset.resourceLoader.setDelegate(self, queue: .main)
            onReady(asset)
            return
        }
        guard let transfer = transfers[task.taskIdentifier], !transfer.request.isCancelled else {
            transfers[task.taskIdentifier] = nil
            return
        }
        guard error == nil, transfer.data.count == transfer.segment.count else { return onError(.network) }
        transfers[task.taskIdentifier] = nil
        transfer.request.dataRequest?.respond(with: transfer.data)
        fetch(transfer.request, from: transfer.segment.upperBound, to: transfer.end)
    }
}
