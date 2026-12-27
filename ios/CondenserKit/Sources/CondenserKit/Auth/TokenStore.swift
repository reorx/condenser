import CryptoKit
import Foundation
import OSLog
import Security

/// token 的安全存储抽象：生产为 Keychain，测试注入内存 fake。
public protocol SecureStore {
    func read(key: String) -> String?
    func write(key: String, value: String)
    func remove(key: String)
}

/// kSecClassGenericPassword 实现；service 固定、key 作 account。
public final class KeychainStore: SecureStore {
    private let service: String

    public init(service: String) {
        self.service = service
    }

    private func query(key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    public func read(key: String) -> String? {
        var q = query(key: key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func write(key: String, value: String) {
        remove(key: key)
        var q = query(key: key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(q as CFDictionary, nil)
        // 只记日志不处理：写失败的后果（下次启动回登录页）在上层可见，但原因不可见——
        // Mac Catalyst 走 data-protection keychain，ad-hoc 签名的本地构建没有
        // keychain-access-groups entitlement，这里静默返回 -34018（2026-09-04 排查）
        if status != errSecSuccess {
            Logger(subsystem: "com.reorx.condenser", category: "keychain")
                .error("SecItemAdd failed: \(status)")
        }
    }

    public func remove(key: String) {
        SecItemDelete(query(key: key) as CFDictionary)
    }
}

/// device token（SecureStore/Keychain）+ 服务器地址（UserDefaults）的持久化门面。
/// 登出只清 token、保留服务器地址（便于重新登录预填）。
public final class TokenStore {
    private enum Keys {
        static let loginID = "device-login-id"
        static let token = "device-token"
        static let serverURL = "condenser.server-url"
        static let deviceName = "condenser.device-name"
    }

    private let secureStore: SecureStore
    private let defaults: UserDefaults

    public init(
        secureStore: SecureStore = KeychainStore(service: "com.reorx.condenser"),
        defaults: UserDefaults = .standard
    ) {
        self.secureStore = secureStore
        self.defaults = defaults
    }

    public var token: String? {
        get { secureStore.read(key: Keys.token) }
        set {
            // 先移除旧 token，写入中断也不能把旧账号与新标识配对。
            secureStore.remove(key: Keys.token)
            secureStore.remove(key: Keys.loginID)
            if let newValue {
                secureStore.write(key: Keys.loginID, value: UUID().uuidString)
                secureStore.write(key: Keys.token, value: newValue)
            }
        }
    }

    /// 升级旧登录时只补本机 UUID，不认领旧版共享缓存。
    public var sessionScope: SessionScope? {
        guard let serverURL, token != nil else { return nil }
        if let id = secureStore.read(key: Keys.loginID).flatMap(UUID.init(uuidString:)) {
            return SessionScope(server: serverURL, id: id)
        }
        let id = UUID()
        secureStore.write(key: Keys.loginID, value: id.uuidString)
        return SessionScope(server: serverURL, id: id)
    }

    public var serverURL: URL? {
        get { defaults.string(forKey: Keys.serverURL).flatMap(URL.init(string:)) }
        set { defaults.set(newValue?.absoluteString, forKey: Keys.serverURL) }
    }

    /// 授权时填写的设备名（设置页展示用），登出保留
    public var deviceName: String? {
        get { defaults.string(forKey: Keys.deviceName) }
        set { defaults.set(newValue, forKey: Keys.deviceName) }
    }

    public func clearToken() {
        token = nil
    }
}

/// 本机登录标识与规范服务器地址（含路径前缀）共同决定缓存目录，不把凭据传给文件系统。
public struct SessionScope: Equatable, Sendable {
    public let id: UUID
    public let debug: Bool
    public let namespace: String

    public init(server: URL, id: UUID = UUID(), debug: Bool = false) {
        self.id = id
        self.debug = debug
        let base = AuthFlow.normalizeServerAddress(server.absoluteString) ?? server
        let hostKey = SHA256.hash(data: Data(base.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        namespace = "\(debug ? "debug" : "device")-\(hostKey)-\(id.uuidString)"
    }
}
