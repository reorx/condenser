import Foundation
import Testing
@testable import CondenserKit

private extension Result where Failure == Error {
    var isCancelled: Bool {
        if case .failure(let error) = self { return error is CancellationError }
        return false
    }
}

@Suite("按显示用途加载图片")
struct ImageLoadingTests {
    private let url = URL(string: "https://reader.example/image")!

    @Test("行跨度计费、超大图不挤走小图、用途分离、最近访问与压力清理")
    func budget() async throws {
        let images = ImagePool<Int>(budget: 128)
        func get(_ purpose: ImagePurpose, _ value: Int, _ stride: Int = 32) async throws -> Int {
            try await images.load(url, for: purpose) { (value, stride, 2) }
        }
        #expect(try await get(.thumbnail(10), 1) == 1)
        #expect(try await get(.article(10), 2) == 2)
        #expect(try await get(.thumbnail(10), 3) == 1)
        #expect(try await get(.viewer, 4, 128) == 4)
        #expect(try await get(.viewer, 5, 128) == 5)
        #expect(try await get(.share(10), 6) == 6)
        #expect(try await get(.thumbnail(10), 7) == 1)
        #expect(try await get(.article(10), 8) == 8)
        images.clear()
        #expect(try await get(.article(10), 9) == 9)
        let nextLogin = ImagePool<Int>()
        #expect(try await nextLogin.load(url, for: .article(10)) { (10, 32, 2) } == 10)
    }

    @Test("同图在途只执行一次，先离开者立即返回，最后离开才取消底层")
    func join() async throws {
        let images = ImagePool<Int>()
        let gate = AsyncStream<Int>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let stopped = AsyncStream<Bool>.makeStream()
        var starts = started.stream.makeAsyncIterator()
        var stops = stopped.stream.makeAsyncIterator()
        func consumer() -> Task<Int, Error> {
            Task {
                try await images.load(url, for: .viewer) {
                    started.continuation.yield()
                    var values = gate.stream.makeAsyncIterator()
                    let value = await values.next()
                    stopped.continuation.yield(Task.isCancelled)
                    return (value ?? 0, 12, 1)
                }
            }
        }
        let first = consumer()
        _ = await starts.next()
        let second = consumer()
        while images.consumerCount < 2 { await Task.yield() }
        first.cancel()
        #expect(await first.result.isCancelled)
        #expect(images.consumerCount == 1)
        gate.continuation.yield(7)
        #expect(try await second.value == 7)
        #expect(await stops.next() == false)
        images.clear()
        let final = consumer()
        _ = await starts.next()
        final.cancel()
        #expect(await final.result.isCancelled)
        #expect(await stops.next() == true)
        #expect(images.consumerCount == 0)
        #expect(try await images.load(url, for: .viewer) { (9, 8, 1) } == 9)
    }

    @Test("撤销会话立即释放消费者，迟到的完成不能写缓存或接受新请求")
    func invalidate() async throws {
        let images = ImagePool<Int>()
        let gate = AsyncStream<Int>.makeStream()
        let task = Task {
            try await images.load(url, for: .viewer) {
                var values = gate.stream.makeAsyncIterator()
                return (await values.next() ?? 0, 8, 1)
            }
        }
        while images.consumerCount == 0 { await Task.yield() }
        images.invalidate()
        #expect(await task.result.isCancelled)
        #expect(images.consumerCount == 0)
        await #expect(throws: CancellationError.self) {
            try await images.load(url, for: .viewer) { (3, 8, 1) }
        }
    }

    @Test("缩略图取显示边长，正文与分享保留竖图全宽，全屏独立，不放大小图")
    func sizes() {
        #expect(ImagePurpose.thumbnail(360).limit(width: 3840, height: 2160) == 360)
        #expect(ImagePurpose.avatar(108).limit(width: 640, height: 640) == 108)
        #expect(ImagePurpose.avatar(108).limit(width: 640, height: 320) == 216)
        #expect(ImagePurpose.article(900).limit(width: 2400, height: 3600) == 1350)
        #expect(ImagePurpose.share(1200).limit(width: 2400, height: 3600) == 1800)
        #expect(ImagePurpose.viewer.limit(width: 3840, height: 2160) == 3840)
        var seed: UInt64 = 127
        for _ in 0..<128 {
            seed = seed &* 6364136223846793005 &+ 1
            let w = Int(seed % 16384) + 1
            let h = Int((seed >> 16) % 16384) + 1
            for use in [ImagePurpose.viewer, .share(1200), .thumbnail(360), .article(900), .avatar(96)] {
                let limit = use.limit(width: w, height: h)
                #expect((1...min(8192, max(w, h))).contains(limit))
            }
        }
    }
}
