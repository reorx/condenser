import Foundation
import Testing
@testable import CondenserKit

struct ForwardResultTests {
    @Test("转发记录失败仍返回成功的发送链接，兼容旧服务", arguments: [true, false, nil] as [Bool?])
    func sent(recorded: Bool?) throws {
        var response: [String: Any] = ["mode": "quote", "link": "https://t.me/example/12"]
        response["recorded"] = recorded
        let result = try JSONDecoder.condenserAPI.decode(
            ForwardResult.self, from: JSONSerialization.data(withJSONObject: response))
        #expect(result.mode == .quote)
        #expect(result.link == "https://t.me/example/12")
        #expect(result.recorded == recorded)
    }
}
