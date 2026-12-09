//
//  InboxServerClient.swift
//  KlaviyoInbox
//
//  Fetch and update calls for the Mobile Inbox API. Internal: nothing calls it yet.
//
//  Out of scope here, owned by the sync layer: merging pages into the store, the outbox,
//  backoff and retry policy, page ceilings, and cancelling on identity change. A 2xx POST is a receipt
//  only. The server may drop the change silently (for example when a company gate is off), so the next
//  fetch is the check.
//

import Foundation
import KlaviyoCore
import OSLog

enum InboxLogLevel {
    case debug, warning, error
}

struct InboxServerClient {
    typealias GetCall = (_ path: String, _ query: String?, _ token: String) async throws -> InboxAPIResponse
    typealias PostCall = (_ path: String, _ body: Data, _ token: String) async throws -> InboxAPIResponse

    static let messagesPath = "/api/inbox-messages"
    static let stateChangesPath = "/api/inbox-message-state-changes"
    static let pageSizeRange = 1...100
    static let defaultPageSize = 50
    static let maxChanges = 100

    private let tokens: InboxTokenSource
    private let get: GetCall
    private let post: PostCall
    private let log: (InboxLogLevel, String) -> Void

    init(
        tokens: InboxTokenSource = AuthTokenManagerTokenSource(),
        get: @escaping GetCall = { path, query, token in
            try await InboxAPITransport.get(path: path, percentEncodedQuery: query, token: token)
        },
        post: @escaping PostCall = { path, body, token in
            try await InboxAPITransport.post(path: path, body: body, token: token)
        },
        log: @escaping (InboxLogLevel, String) -> Void = InboxServerClient.osLog
    ) {
        self.tokens = tokens
        self.get = get
        self.post = post
        self.log = log
    }

    // MARK: - Fetch

    /// One page of messages. `cursor` is the raw `nextCursor` of the previous page, passed through as is.
    /// Throws only `CancellationError`, when the calling task was cancelled.
    func fetchPage(
        profileId: String?,
        cursor: String? = nil,
        pageSize: Int = InboxServerClient.defaultPageSize
    ) async throws -> InboxServerResult<InboxServerPage> {
        guard let profileId = Self.usable(profileId) else { return finish("fetch", .notReady) }
        guard Self.pageSizeRange.contains(pageSize) else { return finish("fetch", .rejected(code: nil, detail: nil)) }

        // A cursor is a single query value. An empty one, or one that could add a parameter or a
        // fragment, is a caller bug, and the transport would not catch it.
        if let cursor, cursor.isEmpty || cursor.contains("&") || cursor.contains("#") {
            return finish("fetch", .rejected(code: nil, detail: nil))
        }
        var query = "profile_id=\(InboxAPITransport.encodeQueryValue(profileId))&platform=ios&page%5Bsize%5D=\(pageSize)"
        if let cursor {
            query += "&page%5Bcursor%5D=\(cursor)"
        }
        let result: InboxServerResult<InboxServerPage> = try await execute { [get] token in
            try await get(Self.messagesPath, query, token)
        } handle: { response in
            guard response.statusCode == 200, let page = InboxServerParser.parsePage(response.body) else {
                return .protocolFailure
            }
            // A cursor equal to the one just sent would loop forever.
            if let next = page.nextCursor, next == cursor {
                return .protocolFailure
            }
            return .success(page)
        }
        return finish("fetch", result)
    }

    // MARK: - Update

    /// Sends a batch of state changes and returns the server's `accepted_count`, which must equal the
    /// number sent. Keep the changes until a later fetch confirms them.
    func submitChanges(
        profileId: String?,
        changes: [InboxServerChange]
    ) async throws -> InboxServerResult<Int> {
        guard let profileId = Self.usable(profileId) else { return finish("submit", .notReady) }
        guard (1...Self.maxChanges).contains(changes.count),
              changes.allSatisfy({ Self.usable($0.transmissionID) != nil }),
              let body = Self.body(profileId: profileId, changes: changes) else {
            return finish("submit", .rejected(code: nil, detail: nil))
        }
        let sent = changes.count
        let result: InboxServerResult<Int> = try await execute { [post] token in
            try await post(Self.stateChangesPath, body, token)
        } handle: { response in
            guard response.statusCode == 200,
                  let accepted = InboxServerParser.parseAcceptedCount(response.body),
                  accepted == sent else { return .protocolFailure }
            return .success(accepted)
        }
        return finish("submit", result)
    }

    // MARK: - Shared call path

    /// Token, send, one refresh and retry on 401, with the identity generation checked before sending
    /// and before returning. The generation snapshot is taken before waiting for the token.
    private func execute<Value>(
        send: (String) async throws -> InboxAPIResponse,
        handle: (InboxAPIResponse) -> InboxServerResult<Value>
    ) async throws -> InboxServerResult<Value> {
        let snapshot = tokens.currentGeneration
        var attempt = 0
        while true {
            let token: String
            let outcome: TokenOutcome<Value> = try await acquireToken(snapshot: snapshot)
            switch outcome {
            case let .success(value): token = value
            case let .failure(early): return early
            }

            let response: InboxAPIResponse
            do {
                response = try await send(token)
            } catch let error as InboxAPITransportError {
                return tokens.currentGeneration == snapshot ? Self.map(error) : .identityChanged
            } catch is CancellationError {
                // The transport reports URLError.cancelled as CancellationError. Only a cancelled caller
                // stays cancelled. A session-level cancel with a live caller is a failed send.
                if Task.isCancelled {
                    throw CancellationError()
                }
                return tokens.currentGeneration == snapshot
                    ? .unavailable(.network, retryAfter: nil)
                    : .identityChanged
            }
            if tokens.currentGeneration != snapshot {
                return .identityChanged
            }

            if response.statusCode == 401, attempt == 0 {
                attempt += 1
                await tokens.replaceIfCurrent(token, generation: snapshot)
                try Task.checkCancellation()
                continue
            }
            let result = Self.classify(response, handle: handle)
            return tokens.currentGeneration == snapshot ? result : .identityChanged
        }
    }

    private enum TokenOutcome<Value> {
        case success(String)
        case failure(InboxServerResult<Value>)
    }

    private func acquireToken<Value>(snapshot: UInt64) async throws -> TokenOutcome<Value> {
        do {
            let issued = try await tokens.token()
            guard issued.generation == snapshot, tokens.currentGeneration == snapshot else {
                return .failure(.identityChanged)
            }
            return .success(issued.token)
        } catch let failure as InboxTokenFailure {
            // A cancelled caller stays cancelled, even when the token wait timed out or the identity moved.
            if Task.isCancelled {
                throw CancellationError()
            }
            // A provider change also bumps the generation, so check it before reading the failure.
            guard tokens.currentGeneration == snapshot else { return .failure(.identityChanged) }
            switch failure {
            case .notReady: return .failure(.notReady)
            case .unavailable: return .failure(.unavailable(.token, retryAfter: nil))
            case .identityChanged: return .failure(.identityChanged)
            }
        } catch is CancellationError {
            // A cancelled caller stays cancelled. Cancellation with a live caller means the generation
            // moved while the token was being fetched.
            if Task.isCancelled {
                throw CancellationError()
            }
            return .failure(.identityChanged)
        }
    }

    // MARK: - Classification

    private static func classify<Value>(
        _ response: InboxAPIResponse,
        handle: (InboxAPIResponse) -> InboxServerResult<Value>
    ) -> InboxServerResult<Value> {
        let code = response.statusCode
        switch code {
        case 200...299:
            return handle(response)
        case 300...399:
            return .unavailable(.edgeBlock, retryAfter: nil)
        case 403:
            let error = InboxServerParser.errorBody(response.body)
            return error.isStructured
                ? .rejected(code: 403, detail: error.detail)
                : .unavailable(.edgeBlock, retryAfter: nil)
        case 429:
            return .unavailable(.rateLimited, retryAfter: retryAfter(response))
        case 500...599:
            return .unavailable(.server, retryAfter: retryAfter(response))
        case 400...499:
            // 404 means a wrong or future revision, a missing test header, or an unknown path.
            return .rejected(code: code, detail: InboxServerParser.errorBody(response.body).detail)
        default:
            return .protocolFailure
        }
    }

    /// Delta-seconds only. An HTTP-date or any other value gives nil. The header name is lowercased.
    private static func retryAfter(_ response: InboxAPIResponse) -> TimeInterval? {
        guard let value = response.headers[RetryBackoffConstants.retryAfterHeader.lowercased()],
              let seconds = Int(value.trimmingCharacters(in: .whitespaces)), seconds >= 0 else { return nil }
        return TimeInterval(seconds)
    }

    private static func map<Value>(_ error: InboxAPITransportError) -> InboxServerResult<Value> {
        switch error {
        case .offline: return .unavailable(.offline, retryAfter: nil)
        case .network, .notHTTPResponse: return .unavailable(.network, retryAfter: nil)
        case .invalidURL, .insecureBaseURL: return .rejected(code: nil, detail: nil)
        }
    }

    // MARK: - Helpers

    private static func usable(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    /// The JSON:API body. No `data.id`: the server rejects it.
    private static func body(profileId: String, changes: [InboxServerChange]) -> Data? {
        let items: [[String: String]] = changes.map {
            [
                "transmission_id": $0.transmissionID,
                "change": $0.change.rawValue,
                "changed_at": InboxServerTime.changedAt($0.changedAt)
            ]
        }
        let object: [String: Any] = [
            "data": [
                "type": "inbox-message-state-change",
                "attributes": ["profile_id": profileId, "changes": items]
            ]
        ]
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// Logs the operation and the result case only: never a url, query, body, id, cursor or token.
    private func finish<Value>(_ operation: String, _ result: InboxServerResult<Value>) -> InboxServerResult<Value> {
        let level: InboxLogLevel
        var hint = ""
        switch result {
        case .success, .notReady, .identityChanged: level = .debug
        case .unavailable: level = .warning
        case let .rejected(code, _):
            level = .error
            if code == 404 {
                hint = ", check the API revision or route"
            }
        case .protocolFailure: level = .error
        }
        log(level, "inbox \(operation): \(result)\(hint)")
        return result
    }

    static func osLog(_ level: InboxLogLevel, _ message: String) {
        guard #available(iOS 14.0, *) else { return }
        switch level {
        case .debug: Logger.mobileInbox.debug("\(message, privacy: .public)")
        case .warning: Logger.mobileInbox.warning("\(message, privacy: .public)")
        case .error: Logger.mobileInbox.error("\(message, privacy: .public)")
        }
    }
}
