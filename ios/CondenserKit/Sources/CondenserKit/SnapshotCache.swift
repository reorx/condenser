import Foundation

/// 响应 JSON 的落盘快照（Caches 目录）：冷启动先渲染快照再后台刷新。
/// 缓存是尽力而为的：save 失败静默丢弃，load 遇缺失/损坏返回 nil 不 crash
/// （spec 明确要求容错，系统也可能随时清 Caches）。
/// 目录带契约版本号：多信源 envelope 是 breaking change，v2 起换目录，
/// 旧契约快照（或未来再升级时的旧文件）decode 失败一律按 miss 处理。
public final class SnapshotCache: @unchecked Sendable {
    /// 快照契约版本：API breaking change 时 +1（v2 = 多信源 envelope；
    /// v3 = RSS 列表载荷只带 content_excerpt——旧快照 decode 得出来但没有摘录，
    /// 会画成空白卡片，按 miss 换目录，代价是冷启动多一次网络请求，一次性）
    public static let contractVersion = 3

    private let directory: URL
    /// DEBUG 注入登录只活在进程内，避免每次启动遗留一个无主目录。
    private var volatile: [String: Data]?
    private let io = DispatchQueue(label: "condenser.snapshot", qos: .utility)
    private let lock = NSLock()
    private var invalid = false
    private var generations: [String: UInt64] = [:]
    private var revisions: [String: UInt64] = [:]

    public init(directory: URL? = nil, scope: SessionScope? = nil) {
        let root = directory ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("condenser-snapshots-v\(Self.contractVersion)", isDirectory: true)
        volatile = scope?.debug == true ? [:] : nil
        self.directory = scope.map { root.appendingPathComponent($0.namespace, isDirectory: true) } ?? root
    }

    /// 每个列表实例创建时取一次，后续异步读写沿用。旧列表迟到的回调不能重新取得写权限。
    public func beginGeneration(key: String) -> UInt64 {
        lock.withLock {
            generations[key, default: 0] += 1
            return generations[key, default: 0]
        }
    }

    public func isCurrent(key: String, generation: UInt64) -> Bool {
        lock.withLock { !invalid && generations[key, default: 0] == generation }
    }

    private struct Version {
        let key: String
        let generation: UInt64
        let revision: UInt64
    }

    private func version(_ key: String, _ generation: UInt64?, writing: Bool) -> Version? {
        lock.withLock {
            let current = generations[key, default: 0]
            guard !invalid, generation == nil || generation == current else { return nil }
            if writing { revisions[key, default: 0] += 1 }
            return Version(key: key, generation: current, revision: revisions[key, default: 0])
        }
    }

    private func current(_ version: Version) -> Bool {
        lock.withLock {
            !invalid && generations[version.key, default: 0] == version.generation
                && revisions[version.key, default: 0] == version.revision
        }
    }

    /// 在发起处同步登记版本，避免另起 Task 后入队顺序倒转。
    public func enqueueSave<T: Encodable & Sendable>(_ value: T, key: String, generation: UInt64? = nil) {
        guard let version = version(key, generation, writing: true) else { return }
        io.async { self.write(value, version) }
    }

    public func loadAsync<T: Decodable & Sendable>(
        _ type: T.Type, key: String, generation: UInt64? = nil
    ) async -> T? {
        guard !Task.isCancelled, let version = version(key, generation, writing: false) else { return nil }
        let value: T? = await withCheckedContinuation { continuation in
            io.async { continuation.resume(returning: self.read(type, version)) }
        }
        return !Task.isCancelled && current(version) ? value : nil
    }

    /// 旧调用与专测用的同步入口，也经过同一队列。
    public func save<T: Encodable>(_ value: T, key: String) {
        guard let version = version(key, nil, writing: true) else { return }
        io.sync { write(value, version) }
    }

    public func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        io.sync {
            guard let version = version(key, nil, writing: false) else { return nil }
            return read(type, version)
        }
    }

    private func write<T: Encodable>(_ value: T, _ version: Version) {
        guard current(version), let data = try? JSONEncoder.condenserAPI.encode(value),
              current(version) else { return }
        if volatile != nil { volatile?[version.key] = data; return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: version.key), options: .atomic)
    }

    private func read<T: Decodable>(_ type: T.Type, _ version: Version) -> T? {
        guard current(version) else { return nil }
        let stored = volatile != nil ? volatile?[version.key] : try? Data(contentsOf: fileURL(for: version.key))
        guard let data = stored,
              let value = try? JSONDecoder.condenserAPI.decode(type, from: data),
              current(version) else { return nil }
        return value
    }

    public func remove(key: String) {
        guard let version = version(key, nil, writing: true) else { return }
        io.sync {
            guard current(version) else { return }
            if volatile != nil { volatile?[key] = nil; return }
            try? FileManager.default.removeItem(at: fileURL(for: key))
        }
    }

    /// 同步封闭读写，再排到正在写入的文件之后删除，退登不等待 JSON 编解码。
    public func invalidate() {
        lock.withLock { invalid = true }
        io.async { [self] in
            if volatile != nil { volatile = [:]; return }
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// key → 文件路径（非法字符替换，internal 供测试构造损坏文件）
    func fileURL(for key: String) -> URL {
        let safe = String(key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        return directory.appendingPathComponent(safe + ".json")
    }
}
