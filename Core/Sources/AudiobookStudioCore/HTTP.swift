import Foundation

public struct HTTPRequest: Sendable, Equatable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: String, url: URL, headers: [String: String], body: Data?) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var statusCode: Int
    public var body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

public protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public protocol DelayScheduler: Sendable {
    func sleep(nanoseconds: UInt64) async
}

public struct ImmediateDelay: DelayScheduler {
    public init() {}
    public func sleep(nanoseconds: UInt64) async {}
}

public enum SecretRedaction {
    public static func redacted(_ message: String, secret: String) -> String {
        guard secret.count >= 4 else { return message }
        return message.replacingOccurrences(of: secret, with: "[redacted]")
    }
}

public enum HTTPRetry {
    public static func send(
        _ request: HTTPRequest,
        client: HTTPClient,
        scheduler: DelayScheduler,
        attempts: Int = 4
    ) async throws -> HTTPResponse {
        var delay: UInt64 = 500_000_000
        var lastError: Error = PackageError.invalidManifest("The request failed.")
        let tries = max(1, attempts)
        for attempt in 0..<tries {
            do {
                let response = try await client.send(request)
                if response.statusCode == 429 || (500...599).contains(response.statusCode) {
                    lastError = PackageError.invalidManifest("The provider returned \(response.statusCode).")
                    if attempt + 1 < tries {
                        await scheduler.sleep(nanoseconds: delay)
                        delay = min(delay * 2, 8_000_000_000)
                        continue
                    }
                }
                return response
            } catch {
                lastError = error
                if attempt + 1 < tries {
                    await scheduler.sleep(nanoseconds: delay)
                    delay = min(delay * 2, 8_000_000_000)
                    continue
                }
            }
        }
        throw lastError
    }

    public static func requireOK(_ response: HTTPResponse, secret: String) throws {
        guard (200...299).contains(response.statusCode) else {
            let body = String(data: response.body, encoding: .utf8) ?? ""
            let message = SecretRedaction.redacted(body, secret: secret)
            throw PackageError.invalidManifest("The provider returned \(response.statusCode). \(message.prefix(180))")
        }
    }
}

public protocol SecretStore: Sendable {
    func save(_ secret: String, account: String) throws
    func load(account: String) throws -> String?
    func delete(account: String) throws
}

public enum SecretAccount {
    public static let openAI = "openai"
    public static let elevenLabs = "elevenlabs"
}

public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    public init() {}

    public func save(_ secret: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        values[account] = secret
    }

    public func load(account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return values[account]
    }

    public func delete(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        values[account] = nil
    }
}
