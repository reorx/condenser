import Foundation
import Testing
@testable import CondenserKit

struct LocalizationTests {
    private func chinese(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = Locale(identifier: "zh-Hans")
        return String(localized: resource)
    }

    @Test("包里带着中文资源，占位符按位置填入")
    func resolvesChinese() {
        #expect(chinese(.fontScaleSmall) == "小")
        let record = chinese(.verdictAuthorRecord("ibkr", 6, 2))
        #expect(record.contains("@ibkr") && record.contains("6") && record.contains("2"))
        #expect(!record.contains("%"))
    }

    @Test("有代号用对应文案，不认识的代号和旧服务器用带状态码的通用提示，detail 从不展示")
    func errorMessage() {
        #expect(APIError.http(status: 404, detail: "x", code: "item_not_found").message == .errorItemNotFound)
        #expect(APIError.http(status: 418, detail: "teapot", code: "brand_new").message == .errorHttpStatus("418"))
        #expect(APIError.http(status: 500, detail: "boom").message == .errorHttpStatus("500"))
        #expect(!chinese(APIError.http(status: 500, detail: "boom").message).contains("boom"))
        #expect(APIError.invalidResponse.message == .errorRequestFailed)
    }

    @Test("界面语言归成服务端约定的两种", arguments: [
        (["zh-Hans"], "zh"), (["zh-Hans", "en"], "zh"), (["en", "zh-Hans"], "en"), (["fr"], "en"), ([], "en"),
    ])
    func language(localizations: [String], expected: String) {
        #expect(interfaceLanguage(localizations: localizations) == expected)
    }
}
