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
        let actual1 = try await submit(transport, changes: changes)
        #expect(actual1 == .success(4))
        let body = try #require(transport.calls.first?.body)
        let object = try JSONSerialization.jsonObject(with: body)
        let root = try #require(object as? [String: Any])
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
    func missingProfileIsNotReadyAndSendsNothing() async throws {
        let transport = FakeTransport(status: 200)
        for profile in [nil, "", "  "] {
            let actual2 = try await fetch(transport, profile: profile)
            #expect(actual2 == .notReady)
        }
        #expect(transport.calls.isEmpty)
    }

    @Test
    func localValidationFailuresAreRejectedWithoutACode() async throws {
        let transport = FakeTransport(status: 200)
        let client = makeClient(transport: transport)
        let actual3 = try await client.fetchPage(profileId: pid, pageSize: 0)
        #expect(actual3 == .rejected(code: nil, detail: nil))
        let actual4 = try await client.fetchPage(profileId: pid, pageSize: 101)
        #expect(actual4 == .rejected(code: nil, detail: nil))
        let actual5 = try await submit(transport, changes: [])
        #expect(actual5 == .rejected(code: nil, detail: nil))
        let tooMany = Array(repeating: Fixture.change, count: 101)
        let actual6 = try await submit(transport, changes: tooMany)
        #expect(actual6 == .rejected(code: nil, detail: nil))
        let blank = InboxServerChange(transmissionID: " ", change: .archive, changedAt: Date())
        let actual7 = try await submit(transport, changes: [blank])
        #expect(actual7 == .rejected(code: nil, detail: nil))
        #expect(transport.calls.isEmpty)
    }

    @Test
    func aTransportInvalidURLMapsToALocalRejection() async throws {
        let transport = FakeTransport(status: 200)
        // The real transport turns this into invalidURL, which maps to a local rejection.
        let client = InboxServerClient(
            tokens: FakeTokens(),
            get: { _, _, _ in throw InboxAPITransportError.invalidURL },
            post: transport.post,
            log: { _, _ in }
        )
        let actual8 = try await client.fetchPage(profileId: pid, cursor: "a b")
        #expect(actual8 == .rejected(code: nil, detail: nil))
    }

    // MARK: - Token failures

    @Test
    func tokenFailuresMapToNotReadyOrUnavailable() async throws {
        let transport = FakeTransport(status: 200)
        let cases: [(InboxTokenFailure, InboxServerResult<InboxServerPage>)] = [
            (.notReady, .notReady),
            (.unavailable, .unavailable(.token, retryAfter: nil)),
            (.identityChanged, .identityChanged)
        ]
        for (failure, expected) in cases {
            let tokens = FakeTokens()
            tokens.failure = failure
            let actual9 = try await fetch(transport, tokens: tokens)
            #expect(actual9 == expected)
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
        // Cancel from inside the call, so the task is cancelled before the error is thrown. Cancelling
        // after creating the task races with a call that has no suspension point.
        tokens.onToken = { withUnsafeCurrentTask { $0?.cancel() } }
        let client = makeClient(tokens: tokens, transport: FakeTransport(status: 200))
        let task = Task { try await client.fetchPage(profileId: Fixture.profileID) }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test
    func cancellationWithALiveCallerMeansTheIdentityMoved() async throws {
        let tokens = FakeTokens()
        tokens.failure = CancellationError()
        let actual10 = try await fetch(FakeTransport(status: 200), tokens: tokens)
        #expect(actual10 == .identityChanged)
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
    func aPostRetryKeepsTheSameBody() async throws {
        let transport = FakeTransport([response(401), response(200, Fixture.accepted(1))])
        let actual11 = try await submit(transport)
        #expect(actual11 == .success(1))
        #expect(transport.calls[0].body == transport.calls[1].body)
    }

    // MARK: - Identity

    @Test
    func identityMovingBeforeSendDiscardsTheCall() async throws {
        let transport = FakeTransport([response(200, okPage)])
        let tokens = FakeTokens()
        tokens.onToken = { tokens.bumpGeneration() }
        let actual12 = try await fetch(transport, tokens: tokens)
        #expect(actual12 == .identityChanged)
        #expect(transport.calls.isEmpty)
    }

    @Test
    func identityMovingDuringTheSendDiscardsTheAnswer() async throws {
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
        let actual13 = try await client.fetchPage(profileId: pid)
        #expect(actual13 == .identityChanged)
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
    func transportErrorsMapToUnavailableOrRejected() async throws {
        let cases: [(InboxAPITransportError, InboxServerResult<InboxServerPage>)] = [
            (.offline, .unavailable(.offline, retryAfter: nil)),
            (.network(.timedOut), .unavailable(.network, retryAfter: nil)),
            (.notHTTPResponse, .unavailable(.network, retryAfter: nil)),
            (.invalidURL, .rejected(code: nil, detail: nil)),
            (.insecureBaseURL, .rejected(code: nil, detail: nil))
        ]
        for (error, expected) in cases {
            let actual14 = try await fetch(FakeTransport([.failure(error)]))
            #expect(actual14 == expected)
        }
    }

    @Test
    func aSelfLoopCursorIsAProtocolFailure() async throws {
        let loop = Fixture.page(next: "https://a.klaviyo.com/x?page%5Bcursor%5D=same")
        let actual15 = try await fetch(FakeTransport([response(200, loop)]), cursor: "same")
        #expect(actual15 == .protocolFailure)
        let actual16 = try await fetch(FakeTransport([response(200, loop)]), cursor: "other")
        #expect(actual16 != .protocolFailure)
    }

    @Test
    func emptyPageWithANextCursorSucceeds() async throws {
        let page = Fixture.page(next: "https://a.klaviyo.com/x?page%5Bcursor%5D=abc")
        let result = try await fetch(FakeTransport([response(200, page)]))
        #expect(result == .success(InboxServerPage(messages: [], nextCursor: "abc")))
    }

    @Test
    func submitRequiresAcceptedCountEqualToSent() async throws {
        let cases: [(String, InboxServerResult<Int>)] = [
            ("{\"data\":{\"attributes\":{\"accepted_count\":1}}}", .success(1)),
            ("{\"data\":{\"attributes\":{\"accepted_count\":0}}}", .protocolFailure),
            ("{\"data\":{\"attributes\":{\"accepted_count\":1.5}}}", .protocolFailure),
            ("{\"data\":{\"attributes\":{\"accepted_count\":true}}}", .protocolFailure),
            ("{}", .protocolFailure)
        ]
        for (body, expected) in cases {
            let actual17 = try await submit(FakeTransport([response(200, body)]))
            #expect(actual17 == expected, "\(body)")
        }
    }

    @Test
    func aCancelledTransportWithALiveCallerIsAFailedSendNotCancellation() async throws {
        let client = InboxServerClient(
            tokens: FakeTokens(),
            get: { _, _, _ in throw CancellationError() },
            post: { _, _, _ in throw CancellationError() },
            log: { _, _ in }
        )
        let result = try await client.fetchPage(profileId: pid)
        #expect(result == .unavailable(.network, retryAfter: nil))
    }

    @Test
    func aSendFailureAfterTheIdentityMovedIsIdentityChanged() async throws {
        let tokens = FakeTokens()
        let client = InboxServerClient(
            tokens: tokens,
            get: { _, _, _ in
                tokens.bumpGeneration()
                throw InboxAPITransportError.offline
            },
            post: { _, _, _ in throw InboxAPITransportError.invalidURL },
            log: { _, _ in }
        )
        let result = try await client.fetchPage(profileId: pid)
        #expect(result == .identityChanged)
    }

    @Test
    func unusableCursorsAreRejectedLocally() async throws {
        let transport = FakeTransport(status: 200)
        for cursor in ["", "abc&profile_id=other", "abc#frag"] {
            let result = try await fetch(transport, cursor: cursor)
            #expect(result == .rejected(code: nil, detail: nil), "\(cursor.debugDescription)")
        }
        #expect(transport.calls.isEmpty)
    }
}

extension InboxServerClientTests {
    @Test
    func aTokenFailureAfterTheGenerationMovedIsIdentityChanged() async throws {
        let tokens = FakeTokens()
        tokens.failure = InboxTokenFailure.notReady
        tokens.onToken = { tokens.bumpGeneration() }
        let result = try await fetch(FakeTransport(status: 200), tokens: tokens)
        #expect(result == .identityChanged)
    }

    /// The manager decides whether the token is still current, in one step (see
    /// `AuthTokenManager.refreshIfCurrent`). The client only names the token and its generation.
    @Test
    func a401AsksToReplaceTheRejectedTokenOfItsGeneration() async throws {
        let transport = FakeTransport([response(401), response(200, okPage)])
        let tokens = FakeTokens()
        _ = try await fetch(transport, tokens: tokens)
        #expect(tokens.replaceRequests.map(\.token) == ["tok-1"])
        #expect(tokens.replaceRequests.map(\.generation) == [tokens.currentGeneration])
    }

    /// A cancelled caller whose token wait ends in a failure (for example a timeout) still throws.
    /// The generation also moves, so this pins cancellation ahead of `identityChanged`.
    @Test
    func callerCancellationWinsOverATokenFailure() async {
        let tokens = FakeTokens()
        tokens.failure = InboxTokenFailure.unavailable
        tokens.onToken = {
            tokens.bumpGeneration()
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let client = makeClient(tokens: tokens, transport: FakeTransport(status: 200))
        let task = Task { try await client.fetchPage(profileId: Fixture.profileID) }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
#endif
