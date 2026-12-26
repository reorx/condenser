import Foundation
import Testing
@testable import CondenserKit

// ReadReporter：滚动过顶入队（item key）→ debounce 合并为一次批量 POST /api/read；
// 本地乐观已读集合；失败后队列不丢、按退避重试。

// 等待任务真实登记，放行后用 task.value 等到本次 flush 返回。
// 只有事件丢失才会触发超时，正常推进不依赖墙钟。
@MainActor
final class ReadDelivery {
    let api = StubAPI()
    let reporter: ReadReporter
    private let requests = AsyncStream.makeStream(of: [String].self)
    private var reply: AsyncStream<Result<Void, Error>>.Continuation?
    private(set) var attempts: [[String]] = []

    struct Timer {
        let delay: Duration
        let fire: AsyncStream<Void>.Continuation
        let task: Task<Void, Never>
    }
    private(set) var timers: [Timer] = []

    init() {
        reporter = ReadReporter(api: api)
        reporter.delayedTask = { [weak self] delay, send in
            let (ticks, fire) = AsyncStream.makeStream(of: Void.self)
            let task = Task {
                _ = await ticks.first { _ in true }
                await send()
            }
            self?.timers.append(Timer(delay: delay, fire: fire, task: task))
            return task
        }
        api.onMarkRead = { [weak self] keys in
            try await self?.receive(keys)
        }
    }

    private func receive(_ keys: [String]) async throws {
        attempts.append(keys)
        // 网络已收到请求，即使发送方取消定时任务，服务器仍可确认。
        let (results, response) = AsyncStream.makeStream(of: Result<Void, Error>.self)
        reply = response
        requests.continuation.yield(keys)
        let timeout = DispatchWorkItem { response.finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
        defer { timeout.cancel() }
        let result = await Task { await results.first { _ in true } }.value
        try #require(result, "未放行已读请求：\(keys)").get()
    }

    func waitForRequest(_ expected: [String]) async throws {
        let timeout = DispatchWorkItem { [requests] in requests.continuation.finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
        defer { timeout.cancel() }
        let keys = await requests.stream.first { _ in true }
        let batch = try #require(keys, "没有收到预期的已读请求：\(expected)")
        #expect(batch.sorted() == expected.sorted())
    }

    func startBatch(_ expected: [String], after delay: Duration = .seconds(2)) async throws -> Task<Void, Never> {
        let timer = try #require(timers.last, "没有安排已读发送")
        #expect(timer.delay == delay)
        try #require(!timer.task.isCancelled, "最新一批不应已被取消")
        timer.fire.finish()
        try await waitForRequest(expected)
        return timer.task
    }

    func respond(to task: Task<Void, Never>, with result: Result<Void, Error> = .success(())) async {
        reply?.yield(result)
        reply?.finish()
        reply = nil
        await task.value
    }

    func finish() {
        for timer in timers {
            timer.task.cancel()
            timer.fire.finish()
        }
        requests.continuation.finish()
        reply?.finish()
        reply = nil
    }
}

@MainActor
@Suite("ReadReporter")
struct ReadReporterTests {
    @Test("跨源入队即乐观已读，重复 key 只发一次，确认后只清待同步")
    func batchesWithinDebounce() async throws {
        let delivery = ReadDelivery()
        defer { delivery.finish() }
        let reporter = delivery.reporter
        let keys = ["tg:1:1", "tg:1:2", "hn:900"]
        for key in keys { reporter.enqueue(key) }
        reporter.enqueue(keys[0])
        #expect(reporter.readKeys == Set(keys))
        #expect(reporter.unsyncedKeys == Set(keys))
        #expect(delivery.timers.count == keys.count)
        for old in delivery.timers.dropLast() {
            try #require(old.task.isCancelled)
            await old.task.value
        }
        #expect(delivery.attempts.isEmpty)
        let batch = try await delivery.startBatch(keys)
        #expect(reporter.unsyncedKeys == Set(keys))
        await delivery.respond(to: batch)
        #expect(delivery.api.markReadCalls.map { $0.sorted() } == [keys.sorted()])
        #expect(reporter.readKeys == Set(keys))
        #expect(reporter.unsyncedKeys.isEmpty)
    }

    @Test("失败保持待同步，等到五倍退避再补发本批，确认后熄灭")
    func retryAfterFailure() async throws {
        let delivery = ReadDelivery()
        defer { delivery.finish() }
        let reporter = delivery.reporter
        reporter.enqueue("tg:1:1")
        let first = try await delivery.startBatch(["tg:1:1"])
        await delivery.respond(to: first, with: .failure(APIError.http(status: 500, detail: nil)))
        #expect(delivery.api.markReadCalls.isEmpty)
        #expect(delivery.attempts == [["tg:1:1"]])
        try #require(delivery.timers.count == 2, "首次失败应只安排一次退避")
        #expect(reporter.unsyncedKeys == ["tg:1:1"])
        let retry = try await delivery.startBatch(["tg:1:1"], after: .seconds(10))
        #expect(delivery.attempts == [["tg:1:1"], ["tg:1:1"]])
        #expect(reporter.unsyncedKeys == ["tg:1:1"])
        await delivery.respond(to: retry)
        #expect(delivery.api.markReadCalls == [["tg:1:1"]])
        #expect(reporter.unsyncedKeys.isEmpty)
    }

    @Test("首批成功只清本批，在途期间新入队的条目随后自动发送")
    func laterEnqueueSurvivesBatchSuccess() async throws {
        let delivery = ReadDelivery()
        defer { delivery.finish() }
        let reporter = delivery.reporter
        reporter.enqueue("tg:1:1")
        let first = try await delivery.startBatch(["tg:1:1"])
        reporter.enqueue("tg:1:2")
        #expect(reporter.unsyncedKeys == ["tg:1:1", "tg:1:2"])
        await delivery.respond(to: first)
        #expect(reporter.unsyncedKeys == ["tg:1:2"])
        try #require(delivery.timers.count == 2)
        let second = try await delivery.startBatch(["tg:1:2"])
        await delivery.respond(to: second)
        #expect(delivery.api.markReadCalls == [["tg:1:1"], ["tg:1:2"]])
        #expect(reporter.unsyncedKeys.isEmpty)
    }

    @Test("flushNow 立即发送，不等 debounce")
    func flushNow() async throws {
        let api = StubAPI()
        let reporter = ReadReporter(api: api, debounce: .seconds(60))
        reporter.enqueue("hn:42")
        await reporter.flushNow()
        #expect(api.markReadCalls == [["hn:42"]])
    }

    @Test("401 → onUnauthorized")
    func unauthorized() async throws {
        let api = StubAPI()
        api.markReadError = APIError.unauthorized
        let reporter = ReadReporter(api: api, debounce: .seconds(60))
        var fired = false
        reporter.onUnauthorized = { fired = true }
        reporter.enqueue("tg:1:1")
        await reporter.flushNow()
        #expect(fired)
        #expect(reporter.unsyncedKeys.isEmpty)
    }
}
