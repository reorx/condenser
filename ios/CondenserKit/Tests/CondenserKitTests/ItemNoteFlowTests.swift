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
        #expect(draft.message == (recorded == false ? "已发送，转发记录未保存" : "已发送"))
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
            #expect(draft.message.contains("先查看频道"))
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
        #expect(draft.error != nil)
    }
}
