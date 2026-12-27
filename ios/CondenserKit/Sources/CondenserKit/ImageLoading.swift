import Foundation

/// 关联值为设备像素。正文和分享按宽度排版，ImageIO 的上限则是最长边。
public enum ImagePurpose: Hashable, Sendable {
    case avatar(Int), thumbnail(Int), article(Int), share(Int), viewer

    public func limit(width: Int, height: Int) -> Int {
        let longest = max(width, height)
        guard min(width, height) > 0 else { return 1 }
        let pixels: Int
        switch self {
        case let .avatar(side):
            // 方形裁切以短边为准，极端长宽比不加载超大头像。
            let ratio = min(4, Double(longest) / Double(min(width, height)))
            pixels = Int(min(8192, ceil(Double(side) * ratio)))
        case let .thumbnail(side):
            pixels = side
        case let .article(column), let .share(column):
            let scale = min(1, Double(column) / Double(width))
            pixels = Int(min(8192, ceil(Double(longest) * scale)))
        case .viewer:
            // 允许放大原图，限制异常大图在单次查看时的位图占用。
            let ratio = Double(longest) / Double(min(width, height))
            pixels = Int(min(8192, sqrt(24_000_000 * ratio)))
        }
        return max(1, min(longest, pixels, 8192))
    }
}

/// 每个登录上下文各持一份。缓存命中与登记消费者必须原子完成；网络、解码、
/// 取消底层任务都在锁外。独立 continuation 让离屏和分享超时不必等其他消费者。
public final class ImagePool<Image: Sendable>: @unchecked Sendable {
    public typealias Decoded = (image: Image, bytesPerRow: Int, height: Int)
    private typealias Waiter = CheckedContinuation<Image, Error>
    private struct Key: Hashable {
        let url: URL
        let purpose: ImagePurpose
    }
    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: Waiter]
    }
    private struct Entry {
        let image: Image
        let cost: Int
        var lastUse: UInt64
    }

    private let lock = NSLock()
    private let budget: Int
    private var flights: [Key: Flight] = [:]
    private var cache: [Key: Entry] = [:]
    private var clock: UInt64 = 0
    private var used = 0
    private var invalid = false

    public init(budget: Int = 32 * 1024 * 1024) {
        self.budget = budget
    }

    var consumerCount: Int {
        lock.withLock { flights.values.reduce(0) { $0 + $1.waiters.count } }
    }

    public func load(_ url: URL, for purpose: ImagePurpose,
                     decode: @escaping @Sendable () async throws -> Decoded) async throws -> Image {
        let key = Key(url: url, purpose: purpose)
        let id = UUID()
        let image = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: Waiter) in
                lock.withLock {
                    guard !invalid, !Task.isCancelled else {
                        waiter.resume(throwing: CancellationError())
                        return
                    }
                    if let image = cache[key]?.image {
                        clock &+= 1
                        cache[key]?.lastUse = clock
                        waiter.resume(returning: image)
                    } else if flights[key] != nil {
                        flights[key]?.waiters[id] = waiter
                    } else {
                        let task = Task.detached(priority: Task.currentPriority) {
                            do {
                                try Task.checkCancellation()
                                let decoded = try await decode()
                                self.finish(key, id, .success(decoded))
                            } catch {
                                self.finish(key, id, .failure(error))
                            }
                        }
                        flights[key] = Flight(id: id, task: task, waiters: [id: waiter])
                    }
                }
            }
        } onCancel: {
            self.leave(key, id)
        }
        try Task.checkCancellation()
        return image
    }

    private func leave(_ key: Key, _ id: UUID) {
        let task = lock.withLock { () -> Task<Void, Never>? in
            guard let waiter = flights[key]?.waiters.removeValue(forKey: id) else { return nil }
            waiter.resume(throwing: CancellationError())
            guard flights[key]?.waiters.isEmpty == true else { return nil }
            return flights.removeValue(forKey: key)?.task
        }
        task?.cancel()
    }

    private func finish(_ key: Key, _ id: UUID, _ result: Result<Decoded, Error>) {
        let flight = lock.withLock { () -> Flight? in
            // 取消后可立刻发起同键请求。旧任务迟到不得接管新一轮的消费者。
            guard flights[key]?.id == id else { return nil }
            if case let .success(decoded) = result { insert(decoded, for: key) }
            return flights.removeValue(forKey: key)
        }
        guard let flight else { return }
        for waiter in flight.waiters.values { waiter.resume(with: result.map { $0.image }) }
    }

    private func insert(_ decoded: Decoded, for key: Key) {
        guard decoded.height > 0, decoded.bytesPerRow > 0,
              decoded.bytesPerRow <= budget / decoded.height else { return }
        let cost = decoded.bytesPerRow * decoded.height
        while used > budget - cost, let oldest = cache.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            cache.removeValue(forKey: oldest.key)
            used -= oldest.value.cost
        }
        clock &+= 1
        cache[key] = Entry(image: decoded.image, cost: cost, lastUse: clock)
        used += cost
    }

    public func clear() {
        lock.withLock {
            cache.removeAll()
            used = 0
        }
    }

    public func invalidate() {
        let active = lock.withLock {
            invalid = true
            defer { flights.removeAll() }
            return flights.values
        }
        clear()
        for flight in active {
            flight.task.cancel()
            for waiter in flight.waiters.values { waiter.resume(throwing: CancellationError()) }
        }
    }
}
