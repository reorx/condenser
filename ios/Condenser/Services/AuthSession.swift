import Foundation
import Observation
import CondenserKit

/// 每次登录只有一棵 ReaderSession。窗口共享，不让旧窗口或迟到的 401 注销新会话。
@MainActor
@Observable
final class AuthSession {
    private let store: TokenStore
    private var debug = false

    private(set) var serverURL: URL?
    private(set) var token: String?
    private(set) var deviceName: String?
    private(set) var reader: ReaderSession?
    var notice: LocalizedStringResource?

    var isAuthenticated: Bool { reader != nil }

    init(store: TokenStore = TokenStore()) {
        self.store = store
        #if DEBUG
        // 模拟器样本绝不读写真实登录、设备名及其缓存。
        let env = ProcessInfo.processInfo.environment
        if env["CONDENSER_DEBUG_LOGIN"] == "1" || env["CONDENSER_DEBUG_TOKEN"] != nil {
            debug = true
            serverURL = env["CONDENSER_DEBUG_SERVER"].flatMap(AuthFlow.normalizeServerAddress)
            if env["CONDENSER_DEBUG_LOGIN"] != "1", let serverURL,
               let value = env["CONDENSER_DEBUG_TOKEN"], !value.isEmpty {
                start(server: serverURL, token: value, scope: SessionScope(server: serverURL, debug: true))
            }
            return
        }
        #endif
        serverURL = store.serverURL.flatMap { AuthFlow.normalizeServerAddress($0.absoluteString) }
        deviceName = store.deviceName
        if let serverURL, let value = store.token, let scope = store.sessionScope {
            start(server: serverURL, token: value, scope: scope)
        }
    }

    func completeLogin(server: URL, token: String, deviceName: String) {
        guard reader == nil else { return }
        if !debug {
            store.clearToken()
            store.serverURL = server
            store.deviceName = deviceName
            store.token = token
        }
        self.serverURL = server
        self.deviceName = deviceName
        let scope = debug ? nil : store.sessionScope
        start(server: server, token: token, scope: scope ?? SessionScope(server: server, debug: debug))
    }

    private func start(server: URL, token: String, scope: SessionScope) {
        notice = nil
        self.token = token
        reader = ReaderSession(server: server, token: token, scope: scope) { [weak self] in
            guard let self, self.reader?.scope == scope else { return }
            self.handleUnauthorized()
        }
    }

    func signOut() {
        guard let reader else { return }
        self.reader = nil
        token = nil
        reader.invalidate()
        if !debug { store.clearToken() }
    }

    func handleUnauthorized() {
        guard isAuthenticated else { return }
        signOut()
        notice = .loginSessionExpired
    }
}
