//
//  InboxServerClientTests.swift
//  KlaviyoInboxTests
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoCore
#if canImport(Testing)
import Testing

private struct StatusCase {
    let status: Int
    let body: String
    let headers: [String: String]
    let expected: InboxServerResult<InboxServerPage>

    init(_ status: Int, _ body: String, _ headers: [String: String], _ expected: InboxServerResult<InboxServerPage>) {
        self.status = status
        self.body = body
        self.headers = headers
        self.expected = expected
    }
}

struct InboxServerClientTests {
    private let pid = Fixture.profileID
    private let okPage = Fixture.page(items: Fixture.item())

    private func fetch(
        _ transport: FakeTransport,
        tokens: FakeTokens = FakeTokens(),
        profile: String? = Fixture.profileID,
        cursor: String? = nil
    ) async throws -> InboxServerResult<InboxServerPage> {
        try await makeClient(tokens: tokens, transport: transport).fetchPage(profileId: profile, cursor: cursor)
    }

    private func submit(
        _ transport: FakeTransport,
        tokens: FakeTokens = FakeTokens(),
        changes: [InboxServerChange] = [Fixture.change]
    ) async throws -> InboxServerResult<Int> {
        try await makeClient(tokens: tokens, transport: transport).submitChanges(profileId: pid, changes: changes)
    }

    // MARK: - Request shape

    @Test
    func fetchBuildsTheQueryAndPassesTheCursorThrough() async throws {
        let transport = FakeTransport([response(200, okPage)])
        let client = makeClient(transport: transport)
        _ = try await client.fetchPage(profileId: "a+b c", cursor: "ab%2Bc%3D%3D", pageSize: 25)
        let call = try #require(transport.calls.first)
        #expect(call.path == "/api/inbox-messages")
        #expect(call.token == "tok-1")
        #expect(call.query == "profile_id=a%2Bb%20c&platform=ios&page%5Bsize%5D=25&page%5Bcursor%5D=ab%2Bc%3D%3D")
    }

    @Test
    func fetchWithoutCursorOmitsIt() async throws {
        let transport = FakeTransport([response(200, okPage)])
        _ = try await fetch(transport)
        #expect(transport.calls.first?.query?.contains("cursor") == false)
    }

    @Test
    func submitBodyHasNoDataIDAndAllFourChangeValues() async throws {
        let transport = FakeTransport([response(200, Fixture.accepted(4))])
        let changes = InboxStateChange.allCases.map {
            InboxServerChange(transmissionID: "tm", change: $0, changedAt: Fixture.changedAt)
        }
        #expecttry await (submit(transport, changes: changes) == .success(4))
        let body = try #require(transport.calls.first?.body)
        let root = try #requiretry(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let data = try #require(root["data"] as? [String: Any])
        #expect(data["id"] == nil)
        #expect(data["type"] as? String == "inbox-message-state-change")
        let attributes = try #require(data["attributes"] as? [String: Any])
        #expect(attributes["profile_id"] as? String == pid)
        let sent = try #require(attributes["changes"] as? [[String: String]])
        #expect(sent.map { $0["change"] } == ["mark_read", "mark_unread", "archive", "unarchive"])
        #expect(sent.allSatisfy { $0["changed_at"] == "2025-10-15T12:05:00.123+00:00" })
    }

    // MARK: - Local validation and not ready

    @Test
    func missingProfileIsNotReadyAndSendsNothing() async {
        let transport = FakeTransport(status: 200)
        for profile in [nil, "", "  "] {
            #expecttry await (fetch(transport, profile: profile) == .notReady)
        }
        #expect(transport.calls.isEmpty)
    }

    @Test
    func localValidationFailuresAreRejectedWithoutACode() async {
        let transport = FakeTransport(status: 200)
        let client = makeClient(transport: transport)
        #expecttry await (client.fetchPage(profileId: pid, pageSize: 0) == .rejected(code: nil, detail: nil))
        #expecttry await (client.fetchPage(profileId: pid, pageSize: 101) == .rejected(code: nil, detail: nil))
        #expecttry await (submit(transport, changes: []) == .rejected(code: nil, detail: nil))
        let tooMany = Array(repeating: Fixture.change, count: 101)
        #expecttry await (submit(transport, changes: tooMany) == .rejected(code: nil, detail: nil))
        let blank = InboxServerChange(transmissionID: " ", change: .archive, changedAt: Date())
        #expecttry await (submit(transport, changes: [blank]) == .rejected(code: nil, detail: nil))
        #expect(transport.calls.isEmpty)
    }

    @Test
    func aCursorWithInvalidCharactersNeverReachesTheTransportAsAnError() async {
        let transport = FakeTransport(status: 200)
        // The real transport turns this into invalidURL, which maps to a local rejection.
        let client = InboxServerClient(
            tokens: FakeTokens(),
            get: { _, _, _ in throw InboxAPITransportError.invalidURL },
            post: transport.post,
            log: { _, _ in }
        )
        #expecttry await (client.fetchPage(profileId: pid, cursor: "a b") == .rejected(code: nil, detail: nil))
    }

    // MARK: - Token failures

    @Test
    func tokenFailuresMapToNotReadyOrUnavailable() async {
        let transport = FakeTransport(status: 200)
        let cases: [(InboxTokenFailure, InboxServerResult<InboxServerPage>)] = [
            (.notReady, .notReady),
            (.unavailable, .unavailable(.token, retryAfter: nil)),
            (.identityChanged, .identityChanged)
        ]
        for (failure, expected) in cases {
            let tokens = FakeTokens()
            tokens.failure = failure
            #expecttry await (fetch(transport, tokens: tokens) == expected)
        }
        #expect(transport.calls.isEmpty)
    }

    @Test
    func tokenManagerErrorsMapToFailures() {
        #expect(InboxTokenFailure(.noProviderRegistered) == .notReady)
        #expect(InboxTokenFailure(.noProfileIdentifier) == .notReady)
        #expect(InboxTokenFailure(.timedOut) == .unavailable)
        #expect(InboxTokenFailure(.validationFailed(.malformedStructure)) == .unavailable)
        #expect(InboxTokenFailure(.companyChanged) == .identityChanged)
    }

    @Test
    func callerCancellationIsRethrown() async {
        let tokens = FakeTokens()
        tokens.failure = CancellationError()
        let client = makeClient(tokens: tokens, transport: FakeTransport(status: 200))
        let task = Task { try await client.fetchPage(profileId: Fixture.profileID) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test
    func cancellationWithALiveCallerMeansTheIdentityMoved() async {
        let tokens = FakeTokens()
        tokens.failure = CancellationError()
        #expecttry await (fetch(FakeTransport(status: 200), tokens: tokens) == .identityChanged)
    }

    // MARK: - 401

    @Test
    func a401RefreshesOnceAndRetriesWithTheNewToken() async throws {
        let transport = FakeTransport([response(401), response(200, okPage)])
        let tokens = FakeTokens()
        let result = try await fetch(transport, tokens: tokens)
        guard case .success = result else { Issue.record("expected success, got \(result)"); return }
        #expect(transport.calls.map(\.token) == ["tok-1", "tok-2"])
        #expect(tokens.replaceCalls == 1)
    }

    @Test
    func aSecond401IsRejectedAfterExactlyTwoSends() async throws {
        let transport = FakeTransport([response(401)])
        let tokens = FakeTokens()
        let result = try await fetch(transport, tokens: tokens)
        #expect(result == .rejected(code: 401, detail: nil))
        #expect(result.isAuthFailure)
        #expect(transport.calls.count == 2)
        #expect(tokens.replaceCalls == 1)
    }

    @Test
    func a401WithAStaleTokenSkipsTheRefreshButStillRetries() async throws {
        let transport = FakeTransport([response(401), response(200, okPage)])
        let tokens = FakeTokens()
        tokens.currentIsFresh = false
        _ = try await fetch(transport, tokens: tokens)
        #expect(tokens.replaceCalls == 0)
        #expect(transport.calls.count == 2)
    }

    @Test
    func aPostRetryKeepsTheSameBody() async {
        let transport = FakeTransport([response(401), response(200, Fixture.accepted(1))])
        #expecttry await (submit(transport) == .success(1))
        #expect(transport.calls[0].body == transport.calls[1].body)
    }

    // MARK: - Identity

    @Test
    func identityMovingBeforeSendDiscardsTheCall() async {
        let transport = FakeTransport([response(200, okPage)])
        let tokens = FakeTokens()
        tokens.onToken = { tokens.bumpGeneration() }
        #expecttry await (fetch(transport, tokens: tokens) == .identityChanged)
        #expect(transport.calls.isEmpty)
    }

    @Test
    func identityMovingDuringTheSendDiscardsTheAnswer() async {
        let tokens = FakeTokens()
        let client = InboxServerClient(
            tokens: tokens,
            get: { _, _, _ in
                tokens.bumpGeneration()
                return InboxAPIResponse(statusCode: 200, body: Data(okPage.utf8), headers: [:])
            },
            post: { _, _, _ in throw InboxAPITransportError.invalidURL },
            log: { _, _ in }
        )
        #expecttry await (client.fetchPage(profileId: pid) == .identityChanged)
    }

    // MARK: - Taxonomy

    @Test
    func statusCodesMapToTheTaxonomy() async throws {
        let structured403 = "{\"errors\":[{\"detail\":\"no scope\"}]}"
        let cases: [StatusCase] = [
            StatusCase(400, "{\"errors\":[{\"detail\":\"bad\"}]}", [:], .rejected(code: 400, detail: "bad")),
            StatusCase(403, structured403, [:], .rejected(code: 403, detail: "no scope")),
            StatusCase(403, "<html>blocked</html>", [:], .unavailable(.edgeBlock, retryAfter: nil)),
            StatusCase(404, "{}", [:], .rejected(code: 404, detail: nil)),
            StatusCase(405, "", [:], .rejected(code: 405, detail: nil)),
            StatusCase(302, "", [:], .unavailable(.edgeBlock, retryAfter: nil)),
            StatusCase(429, "{}", ["retry-after": "7"], .unavailable(.rateLimited, retryAfter: 7)),
            StatusCase(429, "{}", ["retry-after": "Wed, 21 Oct 2026"], .unavailable(.rateLimited, retryAfter: nil)),
            StatusCase(500, "{}", [:], .unavailable(.server, retryAfter: nil)),
            StatusCase(503, "{}", ["retry-after": "30"], .unavailable(.server, retryAfter: 30)),
            StatusCase(522, "<html/>", [:], .unavailable(.server, retryAfter: nil)),
            StatusCase(200, "not json", [:], .protocolFailure),
            StatusCase(204, "", [:], .protocolFailure)
        ]
        for item in cases {
            let result = try await fetch(FakeTransport([response(item.status, item.body, headers: item.headers)]))
            #expect(result == item.expected, "status \(item.status)")
        }
    }

    @Test
    func authFailureHelperCoversOnly401And403() {
        #expect(InboxServerResult<Int>.rejected(code: 403, detail: nil).isAuthFailure)
        #expect(!InboxServerResult<Int>.rejected(code: 404, detail: nil).isAuthFailure)
        #expect(!InboxServerResult<Int>.rejected(code: nil, detail: nil).isAuthFailure)
        #expect(!InboxServerResult<Int>.protocolFailure.isAuthFailure)
    }

    @Test
    func transportErrorsMapToUnavailableOrRejected() async {
        let cases: [(InboxAPITransportError, InboxServerResult<InboxServerPage>)] = [
            (.offline, .unavailable(.offline, retryAfter: nil)),
            (.network(.timedOut), .unavailable(.network, retryAfter: nil)),
            (.notHTTPResponse, .unavailable(.network, retryAfter: nil)),
            (.invalidURL, .rejected(code: nil, detail: nil)),
            (.insecureBaseURL, .rejected(code: nil, detail: nil))
        ]
        for (error, expected) in cases {
            #expecttry await (fetch(FakeTransport([.failure(error)])) == expected)
        }
    }

    @Test
    func aSelfLoopCursorIsAProtocolFailure() async {
        let loop = Fixture.page(next: "https://a.klaviyo.com/x?page%5Bcursor%5D=same")
        #expecttry await (fetch(FakeTransport([response(200, loop)]), cursor: "same") == .protocolFailure)
        #expecttry await (fetch(FakeTransport([response(200, loop)]), cursor: "other") != .protocolFailure)
    }

    @Test
    func emptyPageWithANextCursorSucceeds() async throws {
        let page = Fixture.page(next: "https://a.klaviyo.com/x?page%5Bcursor%5D=abc")
        let result = try await fetch(FakeTransport([response(200, page)]))
        #expect(result == .success(InboxServerPage(messages: [], nextCursor: "abc")))
    }

    @Test
    func submitRequiresAcceptedCountEqualToSent() async {
        let cases: [(String, InboxServerResult<Int>)] = [
            ("{\"data\":{\"attributes\":{\"accepted_count\":1}}}", .success(1)),
            ("{\"data\":{\"attributes\":{\"accepted_count\":0}}}", .protocolFailure),
            ("{\"data\":{\"attributes\":{\"accepted_count\":1.5}}}", .protocolFailure),
            ("{\"data\":{\"attributes\":{\"accepted_count\":true}}}", .protocolFailure),
            ("{}", .protocolFailure)
        ]
        for (body, expected) in cases {
            #expecttry await (submit(FakeTransport([response(200, body)])) == expected, "\(body)")
        }
    }
}
#endif
