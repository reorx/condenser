import Foundation
import Testing
@testable import CondenserKit

// ReadReporter：滚动过顶入队（item key）→ debounce 合并为一次批量 POST /api/read；
// 本地乐观已读集合；失败后队列不丢、按退避重试。

@MainActor
@Suite("ReadReporter")
struct ReadReporterTests {
    private final class Clock {
        private var delay: Duration?
        private var fire: (@MainActor () async -> Void)?

        @MainActor
        func reporter(_ api: StubAPI) -> ReadReporter {
            ReadReporter(api: api, debounce: .seconds(2)) { delay, fire in
                #expect(self.fire == nil, "前一个计时器必须先取消")
                self.delay = delay
                self.fire = fire
                return { self.fire = nil }
            }
        }

        @MainActor
        func advance(_ expected: Duration = .seconds(2)) async throws {
            #expect(delay == expected)
            let action = try #require(fire)
            fire = nil
            await action()
        }

        var pending: Bool { fire != nil }
    }

    @Test("跨源入队即乐观已读，重复 key 只发一次，确认后只清待同步")
    func batchesWithinDebounce() async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        let keys = ["tg:1:1", "tg:1:2", "hn:900"]
        for key in keys { reporter.enqueue(key) }
        reporter.enqueue(keys[0])
        #expect(reporter.readKeys == Set(keys))
        #expect(reporter.unsyncedKeys == Set(keys))
        #expect(api.markReadCalls.isEmpty)
        api.beforeMarkRead = { #expect(reporter.unsyncedKeys == Set(keys)) }
        defer { api.beforeMarkRead = nil }
        try await clock.advance()
        #expect(api.markReadCalls.map { $0.sorted() } == [keys.sorted()])
        #expect(reporter.readKeys == Set(keys))
        #expect(reporter.unsyncedKeys.isEmpty)
    }

    @Test("失败保持待同步，等到五倍退避再补发本批，确认后熄灭")
    func retryAfterFailure() async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        var attempts = 0
        api.beforeMarkRead = {
            attempts += 1
            #expect(reporter.unsyncedKeys == ["tg:1:1"])
        }
        defer { api.beforeMarkRead = nil }
        reporter.enqueue("tg:1:1")
        api.markReadError = APIError.http(status: 500, detail: nil)
        try await clock.advance()
        #expect(attempts == 1)
        #expect(api.markReadCalls.isEmpty)
        #expect(reporter.unsyncedKeys == ["tg:1:1"])
        api.markReadError = nil
        try await clock.advance(.seconds(10))
        #expect(attempts == 2)
        #expect(api.markReadCalls == [["tg:1:1"]])
        #expect(reporter.unsyncedKeys.isEmpty)
        #expect(!clock.pending)
    }

    @Test("首批确认慢，第二批定时到期后仍会补发，首批成功只清本批", arguments: [true, false])
    func laterEnqueueSurvivesBatchSuccess(manual: Bool) async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (blocked, release) = AsyncStream<Void>.makeStream()
        api.beforeReadResponse = {
            signal.yield()
            signal.finish()
            for await _ in blocked { break }
        }
        reporter.enqueue("tg:1:1")
        let first = Task {
            if manual { await reporter.flushNow() }
            else { try await clock.advance() }
        }
        let timeout = DispatchWorkItem { signal.finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
        defer { timeout.cancel() }
        let received: Void? = await started.first { _ in true }
        try #require(received != nil, "首批请求未发出")
        api.beforeReadResponse = nil
        reporter.enqueue("tg:1:2")
        #expect(reporter.unsyncedKeys == ["tg:1:1", "tg:1:2"])
        api.beforeMarkRead = { #expect(reporter.unsyncedKeys == ["tg:1:2"]) }
        defer { api.beforeMarkRead = nil }
        // 同一 MainActor 上，先让第二个定时器触发并挂起，再放行首批回复。
        Task { release.finish() }
        try await clock.advance()
        try await first.value
        #expect(api.markReadCalls == [["tg:1:1"], ["tg:1:2"]])
        #expect(reporter.unsyncedKeys.isEmpty)
    }

    @Test("flushNow 立即发送，不等 debounce")
    func flushNow() async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        reporter.enqueue("hn:42")
        await reporter.flushNow()
        #expect(!clock.pending)
        #expect(api.markReadCalls == [["hn:42"]])
    }

    @Test("401 → onUnauthorized")
    func unauthorized() async throws {
        let api = StubAPI()
        api.markReadError = APIError.unauthorized
        let clock = Clock()
        let reporter = clock.reporter(api)
        var fired = false
        reporter.onUnauthorized = { fired = true }
        reporter.enqueue("tg:1:1")
        await reporter.flushNow()
        #expect(!clock.pending)
        #expect(fired)
        #expect(reporter.unsyncedKeys.isEmpty)
    }
}
