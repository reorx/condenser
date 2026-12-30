import Foundation
import Testing
@testable import CondenserKit

@MainActor
struct ItemNoteFlowTests {
    @Test("先保存，确认页独立改附言，手势返回后重新打开从已保存笔记开始")
    func saveAndNavigate() async throws {
        let note = ItemNoteFlow(note: "旧")
        note.text = "  新笔记\n"
        await note.save(.forward) { text in
            #expect(text == "新笔记")
            #expect(note.forward == nil)
            #expect(note.exit == .blocked)
            await note.save(.forward) { _ in Issue.record("重复保存") }
        }
        let first = try #require(note.forward)
        #expect(first.comment == "新笔记")
        await first.load { "@samples" }
        first.comment = "另一份附言"
        #expect(first.exit == .confirm)
        #expect(note.text == "新笔记")
        note.back()
        #expect(note.forward == nil)
        #expect(note.exit == .allow)
        await note.save(.forward) { _ in }
        #expect(note.forward !== first)
        #expect(note.forward?.comment == "新笔记")
    }

    @Test("失败保留原草稿，取消与下拉都先确认，重试保存关闭")
    func failure() async {
        let note = ItemNoteFlow(note: "")
        #expect(note.exit == .allow)
        note.text = " 内容 "
        await note.save(.forward) { _ in throw URLError(.notConnectedToInternet) }
        #expect(note.text == " 内容 ")
        #expect(note.error != nil)
        #expect(note.forward == nil)
        #expect(note.exit == .confirm)
        #expect(!note.finished)
        await note.save(.save) { #expect($0 == "内容") }
        #expect(note.finished)
    }

    @Test("只有确认删除才写入空串，失败可重试")
    func deletion() async {
        let note = ItemNoteFlow(note: "旧")
        note.text = "  \n"
        #expect(note.deleting)
        #expect(note.exit == .confirm)
        for action in [ItemNoteFlow.Action.save, .forward] {
            await note.save(action) { _ in Issue.record("未经确认删除") }
        }
        await note.save(.delete) { _ in throw APIError.invalidResponse }
        #expect(note.deleting && !note.finished)
        await note.save(.delete) { #expect($0 == "") }
        #expect(note.finished && !note.deleting)
    }

    @Test("未配置、预检失败均不发送，重新读取到有效目标才可提交")
    func target() async {
        let draft = ForwardDraft()
        await draft.load { throw URLError(.timedOut) }
        #expect(draft.phase == .loadFailed)
        await draft.send { _ in fatalError("没有目标") }
        await draft.load { "  " }
        #expect(draft.phase == .notConfigured)
        await draft.send { _ in fatalError("未配置") }
    }

    @Test("回退后过期的预检不能打开确认或污染新附言")
    func lateLoad() async throws {
        let note = ItemNoteFlow(note: "草稿")
        await note.save(.forward) { _ in }
        let old = try #require(note.forward)
        await old.load {
            note.back()
            note.text = "新内容"
            await note.save(.forward) { _ in }
            return "@old"
        }
        #expect(note.forward?.target == nil)
        #expect(note.forward?.comment == "新内容")
    }

    @Test("旧版、已发未记、正常结果均只发一次", arguments: [true, false, nil] as [Bool?])
    func result(recorded: Bool?) async {
        let draft = ForwardDraft(comment: "预填")
        await draft.load { " @samples " }
        #expect(draft.target == "@samples")
        draft.comment = "发送版"
        let result = ForwardResult(mode: .quote, link: "https://t.me/samples/1", recorded: recorded)
        await draft.send { text in
            #expect(text == "发送版")
            #expect(draft.exit == .blocked)
            await draft.send { _ in fatalError("重复点击") }
            return result
        }
        #expect(draft.phase == .sent(result))
        #expect(draft.message == (recorded == false ? .forwardSentUnrecorded : .forwardSent))
        #expect(draft.exit == .allow)
        await draft.send { _ in fatalError("已发送重试") }
    }

    @Test("超时、网关故障和解码失败都提示先查频道，禁止重发")
    func unknown() async {
        for error: Error in [URLError(.timedOut), APIError.http(status: 502, detail: nil), APIError.invalidResponse] {
            let draft = ForwardDraft()
            await draft.load { "@samples" }
            await draft.send { _ in throw error }
            #expect(draft.phase == .unknown)
            #expect(draft.message == .forwardResultUnknown)
            await draft.send { _ in fatalError("结果不明重发") }
        }
    }

    @Test("明确拒绝保留附言，仅手动重试")
    func rejected() async {
        let draft = ForwardDraft()
        await draft.load { "@samples" }
        draft.comment = "留下"
        await draft.send { _ in throw APIError.http(status: 429, detail: nil) }
        #expect(draft.phase == .ready)
        #expect(draft.comment == "留下")
        #expect(draft.error == .errorTelegramRateLimited)
    }

    @Test("拒绝原因先看 code，旧服务器没有 code 时按状态码和 detail 推断", arguments: [
        (APIError.http(status: 503, detail: "telegram not authorized"), LocalizedStringResource.errorTelegramUnauthorized),
        (.http(status: 503, detail: "改过措辞", code: "telegram_unauthorized"), .errorTelegramUnauthorized),
        (.http(status: 503, detail: "rate limited by telegram", code: "telegram_rate_limited"), .errorTelegramRateLimited),
        (.http(status: 404, detail: "item not found"), .errorItemNotFound),
        (.http(status: 404, detail: nil, code: "item_not_found"), .errorItemNotFound),
    ])
    func rejectionReason(failure: APIError, expected: LocalizedStringResource) async {
        let draft = ForwardDraft()
        await draft.load { "@samples" }
        await draft.send { _ in throw failure }
        #expect(draft.phase == .ready)
        #expect(draft.error == expected)
    }

    @Test("没设转发频道回到未配置提示，说不清原因的 503 不能当成没发出去", arguments: [
        (APIError.http(status: 422, detail: nil), ForwardDraft.Phase.notConfigured),
        (.http(status: 422, detail: nil, code: "forward_target_missing"), .notConfigured),
        (.http(status: 503, detail: "telegram upstream", code: "brand_new_code"), .unknown),
        (.http(status: 503, detail: "bad gateway"), .unknown),
    ])
    func rejectionPhase(failure: APIError, expected: ForwardDraft.Phase) async {
        let draft = ForwardDraft()
        await draft.load { "@samples" }
        await draft.send { _ in throw failure }
        #expect(draft.phase == expected)
    }
}
