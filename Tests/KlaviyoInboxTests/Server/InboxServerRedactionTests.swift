//
//  InboxServerRedactionTests.swift
//  KlaviyoInboxTests
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoCore
#if canImport(Testing)
import Testing

struct InboxServerRedactionTests {
    private let pid = Fixture.profileID

    @Test
    func descriptionsNeverPrintIDsOrContent() {
        let message = InboxServerMessage(
            transmissionID: Fixture.profileID, sentAt: nil, expiresAt: nil, isRead: false, readUpdatedAt: nil,
            isArchived: false, archivedUpdatedAt: nil, updatedAt: nil, contentJSON: Fixture.contentSecret
        )
        let page = InboxServerPage(messages: [message], nextCursor: "CURSOR-SECRET")
        let change = InboxServerChange(transmissionID: Fixture.profileID, change: .archive, changedAt: Date())
        let result = InboxServerResult<InboxServerPage>.rejected(code: 400, detail: "detail with \(Fixture.profileID)")
        let texts: [String] = [
            "\(message)", "\(page)", "\(change)", "\(result)",
            String(reflecting: message), String(reflecting: page),
            String(reflecting: change), String(reflecting: result)
        ]
        for text in texts {
            for secret in [Fixture.profileID, Fixture.contentSecret, "CURSOR-SECRET"] {
                #expect(!text.contains(secret), "\(text)")
            }
        }
    }

    @Test
    func logsNeverContainTokenProfileCursorOrContent() async throws {
        let logs = LogCapture()
        let secretItem = Fixture.item(id: "TM-SECRET", content: "{\"title\":\"\(Fixture.contentSecret)\"}")
        let secretNext = "https://a.klaviyo.com/x?page%5Bcursor%5D=CURSOR-SECRET"
        let scripted: [[Result<InboxAPIResponse, Error>]] = [
            [response(200, Fixture.page(items: secretItem, next: secretNext))],
            [response(401)],
            [response(403, "{\"errors\":[{\"detail\":\"\(Fixture.profileID) \(Fixture.contentSecret)\"}]}")],
            [response(404, "{\"errors\":[{\"detail\":\"\(Fixture.profileID)\"}]}")],
            [response(429, "{}", headers: ["retry-after": "3"])],
            [response(503, "\(Fixture.contentSecret)")],
            [response(200, "\(Fixture.contentSecret) not json")],
            [.failure(InboxAPITransportError.offline)]
        ]
        for script in scripted {
            let client = makeClient(
                tokens: FakeTokens(tokens: ["TOKEN-SECRET"]), transport: FakeTransport(script), logs: logs
            )
            _ = try await client.fetchPage(profileId: Fixture.profileID, cursor: "CURSOR-SECRET")
            _ = try await client.submitChanges(profileId: Fixture.profileID, changes: [Fixture.change])
        }
        #expect(!logs.lines.isEmpty)
        for line in logs.lines {
            for secret in ["TOKEN-SECRET", Fixture.profileID, "CURSOR-SECRET", Fixture.contentSecret, "TM-SECRET"] {
                #expect(!line.contains(secret), "\(line)")
            }
        }
    }

    @Test
    func logLevelsFollowTheResult() async throws {
        var seen = [InboxLogLevel]()
        let client = InboxServerClient(
            tokens: FakeTokens(),
            get: FakeTransport([response(503)]).get,
            post: { _, _, _ in throw InboxAPITransportError.invalidURL },
            log: { level, _ in seen.append(level) }
        )
        _ = try await client.fetchPage(profileId: nil)
        _ = try await client.fetchPage(profileId: pid)
        #expect(seen == [.debug, .warning])
    }

    @Test
    func a404LogsOneErrorLine() async throws {
        let logs = LogCapture()
        let client = makeClient(transport: FakeTransport(status: 404), logs: logs)
        _ = try await client.fetchPage(profileId: pid)
        #expect(logs.lines == ["inbox fetch: rejected(404), check the API revision or route"])
    }
}
#endif
