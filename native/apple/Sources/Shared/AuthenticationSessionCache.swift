import CryptoKit
import Foundation

enum AuthenticationSessionError: LocalizedError {
    case expired

    var errorDescription: String? { "登录状态已过期，请刷新重试。" }
}

struct AuthenticationSession<Value: Sendable>: Sendable {
    let value: Value
    let expiresAt: Date
}

/// Process-memory only. Credentials remain in the existing Keychain store;
/// tokens, cookies and credential fingerprints are never persisted or logged.
/// A synchronous reset also invalidates an in-flight login before it can publish.
final class AuthenticationSessionCache<Value: Sendable>: @unchecked Sendable {
    private typealias Lease = (id: UUID, value: Value, generation: UUID)
    private typealias Waiter = CheckedContinuation<Lease, Error>

    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: Waiter] = [:]

        func cancel() {
            task.cancel()
            for waiter in waiters.values { waiter.resume(throwing: CancellationError()) }
        }
    }
    private let lock = NSLock()
    private var key: String?
    private var generation = UUID()
    private var flight: Flight?
    private var cached: (id: UUID, session: AuthenticationSession<Value>)?

    func reset() {
        let invalidated = lock.withLock {
            let invalidated = flight
            key = nil
            generation = UUID()
            flight = nil
            cached = nil
            return invalidated
        }
        invalidated?.cancel()
    }

    private func invalidate(id: UUID) {
        lock.withLock {
            if cached?.id == id { cached = nil }
        }
    }

    private func session(
        key nextKey: String,
        expectedGeneration: UUID?,
        login: @escaping @Sendable () async throws -> AuthenticationSession<Value>
    ) async throws -> Lease {
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: Waiter) in
                var invalidated: Flight?
                let immediate: Result<Lease, Error>? = lock.withLock {
                    // The cancellation handler may run before this waiter is registered.
                    if Task.isCancelled {
                        return .failure(CancellationError())
                    }
                    if let expectedGeneration, generation != expectedGeneration {
                        return .failure(CancellationError())
                    }
                    if key != nextKey {
                        invalidated = flight
                        flight = nil
                        cached = nil
                        key = nextKey
                        generation = UUID()
                    }
                    if let cached, cached.session.expiresAt > Date() {
                        return .success((cached.id, cached.session.value, generation))
                    }
                    if flight == nil {
                        let flightID = UUID()
                        let task = Task {
                            let result: Result<AuthenticationSession<Value>, Error>
                            do {
                                try Task.checkCancellation()
                                result = .success(try await login())
                            } catch {
                                result = .failure(error)
                            }
                            finishFlight(id: flightID, result: result)
                        }
                        flight = Flight(id: flightID, task: task)
                    }
                    flight?.waiters[waiterID] = waiter
                    return nil
                }
                invalidated?.cancel()
                if let immediate { waiter.resume(with: immediate) }
            }
        } onCancel: {
            self.cancelWaiter(id: waiterID)
        }
    }

    private func cancelWaiter(id: UUID) {
        let (waiter, task): (Waiter?, Task<Void, Never>?) = lock.withLock {
            guard let waiter = flight?.waiters.removeValue(forKey: id) else { return (nil, nil) }
            guard let current = flight, current.waiters.isEmpty else { return (waiter, nil) }
            flight = nil
            return (waiter, current.task)
        }
        task?.cancel()
        waiter?.resume(throwing: CancellationError())
    }

    private func finishFlight(id: UUID, result: Result<AuthenticationSession<Value>, Error>) {
        let completion: ([UUID: Waiter], Result<Lease, Error>)? = lock.withLock {
            guard let current = flight, current.id == id else { return nil }
            flight = nil
            let lease: Result<Lease, Error>
            switch result {
            case .success(let session):
                cached = (id, session)
                lease = .success((id: id, value: session.value, generation: generation))
            case .failure(let error):
                lease = .failure(error)
            }
            return (current.waiters, lease)
        }
        guard let (waiters, outcome) = completion else { return }
        for waiter in waiters.values { waiter.resume(with: outcome) }
    }

    func perform<Result: Sendable>(
        key: String,
        login: @escaping @Sendable () async throws -> AuthenticationSession<Value>,
        operation: @Sendable (Value) async throws -> Result
    ) async throws -> Result {
        var expectedGeneration: UUID?
        for attempt in 0 ... 1 {
            let lease = try await session(key: key, expectedGeneration: expectedGeneration, login: login)
            expectedGeneration = lease.generation
            do {
                try Task.checkCancellation()
                try lock.withLock {
                    guard generation == lease.generation else { throw CancellationError() }
                }
                let result = try await operation(lease.value)
                try Task.checkCancellation()
                // Clearing data, changing accounts or entering demo mode must
                // not allow an old request to return as current data.
                try lock.withLock {
                    guard self.key == key, cached?.id == lease.id else { throw CancellationError() }
                }
                return result
            } catch AuthenticationSessionError.expired {
                invalidate(id: lease.id)
                if attempt == 1 { throw AuthenticationSessionError.expired }
            }
        }
        throw AuthenticationSessionError.expired
    }
}

enum AuthenticationSessionPolicy {
    static func key(account: String, password: String) -> String {
        let bytes = (try? JSONEncoder().encode([account.trimmingCharacters(in: .whitespacesAndNewlines), password])) ?? Data()
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func expiresAt(token: String, payload: [String: Any], now: Date = .now) -> Date {
        var candidates = [Date]()
        for field in ["expires_in", "expiresIn"] {
            if let value = payload[field], let seconds = Double(String(describing: value)), seconds.isFinite, seconds >= 0 {
                candidates.append(now.addingTimeInterval(seconds))
            }
        }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 3 {
            var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            if let data = Data(base64Encoded: base64),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let expiration = object["exp"] as? NSNumber {
                candidates.append(Date(timeIntervalSince1970: expiration.doubleValue))
            }
        }
        // The mobile academic service can issue opaque tokens without a TTL.
        // Bound their reuse to 20 minutes; explicit expiration still evicts early.
        return (candidates.min() ?? now.addingTimeInterval(20 * 60)).addingTimeInterval(-30)
    }

    static func checkExpiration(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 { throw AuthenticationSessionError.expired }
        // A server/firewall failure can carry an auth-looking body. Only a
        // successful HTTP response may describe a business-level expiry.
        guard (200 ..< 300).contains(http.statusCode) else { return }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let code = String(describing: object["code"] ?? "")
        let error = object["error"] as? String ?? ""
        let message = ((object["msg"] ?? object["Msg"] ?? object["message"]) as? String ?? "").lowercased()
        let explicitMessages = ["token已过期", "token过期", "token失效", "登录已过期", "登录过期", "登录失效", "登录状态已失效", "token expired", "token has expired", "invalid token"]
        if code == "401" || error == "invalid_token" || explicitMessages.contains(where: message.contains) {
            throw AuthenticationSessionError.expired
        }
    }
}
