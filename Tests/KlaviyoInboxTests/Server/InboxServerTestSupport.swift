//
//  InboxServerTestSupport.swift
//  KlaviyoInboxTests
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoCore
import KlaviyoFoundation

/// Scriptable token source. `generation` can be moved to simulate an identity change.
final class FakeTokens: InboxTokenSource, @unchecked Sendable {
    private let lock = NSLock()
    private var generationValue: UInt64 = 1
    private var queue: [String]
    private(set) var replaceRequests = [(token: String, generation: UInt64)]()
    var failure: Error?
    var onToken: (() -> Void)?

    init(tokens: [String] = ["tok-1", "tok-2"]) {
        queue = tokens
    }

    var currentGeneration: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return generationValue
    }

    func bumpGeneration() {
        lock.lock(); generationValue += 1; lock.unlock()
    }

    func token() async throws -> (token: String, generation: UInt64) {
        onToken?()
        if let failure {
            throw failure
        }
        lock.lock(); defer { lock.unlock() }
        return (queue.count > 1 ? queue.removeFirst() : queue[0], generationValue)
    }

    var replaceCalls: Int {
        lock.lock(); defer { lock.unlock() }
        return replaceRequests.count
    }

    func replaceIfCurrent(_ token: String, generation: UInt64) async {
        lock.lock(); replaceRequests.append((token, generation)); lock.unlock()
    }
}

/// Records calls and replays scripted responses. The last response repeats.
final class FakeTransport: @unchecked Sendable {
    struct Call { let path: String; let query: String?; let body: Data?; let token: String }
    private let lock = NSLock()
    private var responses: [Result<InboxAPIResponse, Error>]
    private(set) var calls = [Call]()

    init(_ responses: [Result<InboxAPIResponse, Error>]) {
        self.responses = responses
    }

    convenience init(status: Int, body: String = "{}", headers: [String: String] = [:]) {
        self.init([.success(InboxAPIResponse(statusCode: status, body: Data(body.utf8), headers: headers))])
    }

    private func next(_ call: Call) throws -> InboxAPIResponse {
        lock.lock(); defer { lock.unlock() }
        calls.append(call)
        let result = responses.count > 1 ? responses.removeFirst() : responses[0]
        return try result.get()
    }

    func get(path: String, query: String?, token: String) async throws -> InboxAPIResponse {
        try next(Call(path: path, query: query, body: nil, token: token))
    }

    func post(path: String, body: Data, token: String) async throws -> InboxAPIResponse {
        try next(Call(path: path, query: nil, body: body, token: token))
    }
}

final class LogCapture: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var lines = [String]()
    func append(_ line: String) {
        lock.lock(); lines.append(line); lock.unlock()
    }
}

func makeClient(
    tokens: FakeTokens = FakeTokens(),
    transport: FakeTransport,
    logs: LogCapture = LogCapture()
) -> InboxServerClient {
    InboxServerClient(
        tokens: tokens,
        get: transport.get,
        post: transport.post,
        log: { _, message in logs.append(message) }
    )
}

func response(
    _ status: Int,
    _ body: String = "{}",
    headers: [String: String] = [:]
) -> Result<InboxAPIResponse, Error> {
    .success(InboxAPIResponse(statusCode: status, body: Data(body.utf8), headers: headers))
}

enum Fixture {
    static let profileID = "PROFILE-SECRET-1"
    static let contentSecret = "CONTENT-SECRET-BODY"

    static func page(
        items: String = "",
        next: String? = nil
    ) -> String {
        let link = next.map { "\"\($0)\"" } ?? "null"
        return "{\"data\":[\(items)],\"links\":{\"self\":\"x\",\"next\":\(link),\"prev\":null}}"
    }

    static func item(
        id: String = "01TM",
        extra: String = "",
        isRead: String = "false",
        content: String = "null"
    ) -> String {
        """
        {"type":"inbox-message","id":"\(id)","attributes":{"sent_at":"2026-10-15T12:00:00+00:00",\
        "expires_at":"2027-01-13T12:00:00+00:00","is_read":\(isRead),"read_updated_at":null,\
        "is_archived":false,"archived_updated_at":null,"content":\(content)\(extra)}}
        """
    }

    static let changedAt = Date(timeIntervalSince1970: 1_760_529_900.123)

    static let change = InboxServerChange(transmissionID: "01TM", change: .markRead, changedAt: changedAt)

    static func accepted(_ count: Int) -> String {
        "{\"data\":{\"attributes\":{\"accepted_count\":\(count)}}}"
    }
}
