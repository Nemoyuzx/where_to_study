import Foundation
import Security

protocol AcademicCredentialItem: CredentialStoring {
    func loadInteractively() throws -> Credentials?
}

// This flag belongs to the process, not a thread. Only the synchronous
// file-based read takes exclusive access. Ordinary calls (including QMplus)
// may proceed together, even while a user is considering an authorization.
enum MacKeychainInteraction {
    private static let queue = DispatchQueue(label: "app.keychain.interaction", attributes: .concurrent)

    static func normal<T>(_ operation: () throws -> T) rethrows -> T {
        try queue.sync(execute: operation)
    }

    static func read(query: CFDictionary, interactive: Bool, result: inout CFTypeRef?) -> OSStatus {
        if interactive { return normal { SecItemCopyMatching(query, &result) } }
        return queue.sync(flags: .barrier) { WTSCopyWithoutInteraction(query, &result) }
    }
}

/// All windows, the academic client and the teaching cloud share this instance.
/// The short-lived snapshot avoids another ACL check at each suspension point.
/// The durable epoch and the client's existing owner checks still apply.
final class MacAcademicCredentialStore: CredentialStoring, @unchecked Sendable {
    private struct Snapshot {
        let epoch: String
        let value: Credentials?
        let expires: ContinuousClock.Instant
    }

    private let item: any AcademicCredentialItem
    private let cache: CourseBusinessCacheStorage
    private let now: @Sendable () -> ContinuousClock.Instant
    private let lock = NSLock()
    private var snapshot: Snapshot?
    private var paused = false
    private var authorizing = false
    private var sampleMode = false
    private var generation: UInt64 = 0
    private var onPause: (@Sendable () -> Void)?

    init(item: any AcademicCredentialItem, cache: CourseBusinessCacheStorage,
         now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.item = item
        self.cache = cache
        self.now = now
    }

    var isPaused: Bool { lock.withLock { paused } }

    func observePause(_ action: @escaping @Sendable () -> Void) {
        lock.withLock { onPause = action }
    }

    func setSampleMode(_ enabled: Bool) {
        lock.withLock {
            generation &+= 1
            sampleMode = enabled
            snapshot = nil
        }
    }

    func load() throws -> Credentials? {
        // A damaged course cache must not prevent repairing the account.
        let scope = try? cache.scope(kind: .courses, owner: "ucloud")
        return try load(epoch: scope?.epoch)
    }

    func load(epoch: String?) throws -> Credentials? {
        try lock.withLock {
            guard !sampleMode else { throw CancellationError() }
            guard !paused, !authorizing else { throw CredentialStoreError.authorizationRequired }
            if let snapshot, snapshot.epoch == epoch, now() < snapshot.expires { return snapshot.value }
            snapshot = nil
            do {
                let value = try item.load()
                if let epoch { remember(value, epoch: epoch) }
                return value
            } catch {
                paused = true
                onPause?()
                throw CredentialStoreError.authorizationRequired
            }
        }
    }

    // Never hold either the business cache lock or the credential lock while
    // waiting for the system prompt. A late result cannot undo a mutation.
    func reauthorize(knownAccountKey: String? = nil) throws -> Credentials? {
        let scope = try? cache.scope(kind: .courses, owner: "ucloud")
        let ticket = try lock.withLock {
            guard paused, !sampleMode, !authorizing else { throw CancellationError() }
            authorizing = true
            return generation
        }
        defer { lock.withLock { authorizing = false } }
        let value = try item.loadInteractively()
        let sameOwner = value.map { CourseDeletionLogic.accountKey($0.account) == knownAccountKey } ?? false
        try cache.finishUCloudAuthorization(epoch: scope?.epoch, keepCache: sameOwner) { resolveEpoch in
            try lock.withLock {
                guard ticket == generation, !sampleMode else { throw CancellationError() }
                if let epoch = try resolveEpoch() { remember(value, epoch: epoch) }
                paused = false
            }
        }
        return value
    }

    private func remember(_ value: Credentials?, epoch: String) {
        let lifetime = 300
        let expires = now().advanced(by: .seconds(lifetime))
        snapshot = Snapshot(epoch: epoch, value: value, expires: expires)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(lifetime)) { [weak self] in
            guard let self else { return }
            lock.withLock {
                if snapshot?.expires == expires { snapshot = nil }
            }
        }
    }

    func save(_ credentials: Credentials) throws {
        try mutate { try item.save(credentials) }
    }

    func clear() throws {
        try mutate { try item.clear() }
    }

    private func mutate(_ operation: () throws -> Void) throws {
        try lock.withLock {
            guard !sampleMode else { throw CancellationError() }
            generation &+= 1
            snapshot = nil
            try MacKeychainInteraction.normal(operation)
            paused = false
        }
    }
}
