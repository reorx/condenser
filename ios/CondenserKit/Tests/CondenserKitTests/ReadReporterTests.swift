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

    @Test("debounce 窗口内多次入队合并为一次批量请求（跨源 key 混合）")
    func batchesWithinDebounce() async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        reporter.enqueue("tg:1:1")
        reporter.enqueue("tg:1:2")
        reporter.enqueue("hn:900")
        #expect(api.markReadCalls.isEmpty, "debounce 未到不发请求")
        try await clock.advance()
        #expect(api.markReadCalls.count == 1)
        let keys = try #require(api.markReadCalls.first)
        #expect(Set(keys) == ["tg:1:1", "tg:1:2", "hn:900"])
    }

    @Test("入队即乐观置已读；重复入队被忽略")
    func optimisticAndIdempotent() async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        reporter.enqueue("tg:1:1")
        #expect(reporter.readKeys.contains("tg:1:1"), "入队即本地已读")
        reporter.enqueue("tg:1:1")
        try await clock.advance()
        #expect(api.markReadCalls.count == 1)
        #expect(api.markReadCalls == [["tg:1:1"]])
    }

    @Test("失败后队列不丢，恢复后重试补发")
    func retryAfterFailure() async throws {
        let api = StubAPI()
        api.markReadError = APIError.http(status: 500, detail: nil)
        let clock = Clock()
        let reporter = clock.reporter(api)
        reporter.enqueue("tg:1:1")
        try await clock.advance()
        #expect(api.markReadCalls.isEmpty, "失败不算发送成功")

        api.markReadError = nil
        try await clock.advance(.seconds(10))
        #expect(api.markReadCalls.count == 1, "重试补发")
        #expect(api.markReadCalls == [["tg:1:1"]])
    }

    @Test("待同步集合：入队即进，服务器确认后才出")
    func unsyncedUntilConfirmed() async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        reporter.enqueue("tg:1:1")
        #expect(reporter.unsyncedKeys.contains("tg:1:1"), "还没发出去，绿点亮着")
        try await clock.advance()
        #expect(api.markReadCalls.count == 1)
        #expect(reporter.unsyncedKeys.isEmpty, "服务器确认后熄灭")
    }

    @Test("同步失败保持待同步，重试成功后才消失")
    func unsyncedSurvivesFailure() async throws {
        let api = StubAPI()
        api.markReadError = APIError.http(status: 500, detail: nil)
        let clock = Clock()
        let reporter = clock.reporter(api)
        reporter.enqueue("tg:1:1")
        try await clock.advance()
        #expect(reporter.unsyncedKeys.contains("tg:1:1"), "失败不熄灭")

        api.markReadError = nil
        try await clock.advance(.seconds(10))
        #expect(api.markReadCalls.count == 1)
        #expect(reporter.unsyncedKeys.isEmpty, "退避重试成功后熄灭")
    }

    @Test("发送期间新入队的条目不被本批的成功误清")
    func laterEnqueueSurvivesBatchSuccess() async throws {
        let api = StubAPI()
        let clock = Clock()
        let reporter = clock.reporter(api)
        reporter.enqueue("tg:1:1")
        api.beforeMarkRead = { [weak reporter] in
            reporter?.enqueue("tg:1:2")
        }
        try await clock.advance()
        api.beforeMarkRead = nil
        #expect(!reporter.unsyncedKeys.contains("tg:1:1"), "本批已确认")
        #expect(reporter.unsyncedKeys.contains("tg:1:2"), "在途期间新入队的还没发出去")
        try await clock.advance()
        #expect(reporter.unsyncedKeys.isEmpty, "下一批也确认后全部熄灭")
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
    }
}
