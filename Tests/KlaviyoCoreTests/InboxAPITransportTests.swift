//
//  InboxAPITransportTests.swift
//  KlaviyoCoreTests
//

@testable import KlaviyoCore
import Foundation

#if canImport(Testing)
import Testing

/// Records the last request and replies with a fixed response. Every test passes its own session and
/// base URL, so no suite touches the global `environment`.
private final class StubSession: @unchecked Sendable {
    private let lock = NSLock()
    private var request: URLRequest?
    var reply: (URLRequest) throws -> (Data, URLResponse)

    init(status: Int = 200, body: String = "{}", headers: [String: String] = [:]) {
        reply = { request in
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers
            )!
            return (Data(body.utf8), response)
        }
    }

    init(throwing error: Error) {
        reply = { _ in throw error }
    }

    var captured: URLRequest? {
        lock.lock(); defer { lock.unlock() }
        return request
    }

    var session: NetworkSession {
        NetworkSession(data: { [self] request in
            lock.lock(); self.request = request; lock.unlock()
            return try reply(request)
        })
    }
}

private let token = "test-token"
private let baseURL = URLComponents(string: "https://a.klaviyo.com")!

private func get(
    _ stub: StubSession,
    path: String = "/api/inbox-messages",
    query: String? = nil,
    base: URLComponents = baseURL
) async throws -> InboxAPIResponse {
    try await InboxAPITransport.get(
        path: path, percentEncodedQuery: query, token: token, session: stub.session, baseURL: base
    )
}

struct InboxAPITransportTests {
    // MARK: - Request shape

    @Test
    func getSendsRequiredHeadersAndNoBody() async throws {
        let stub = StubSession()
        _ = try await get(stub, query: "profile_id=p1&platform=ios")
        let request = try #require(stub.captured)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://a.klaviyo.com/api/inbox-messages?profile_id=p1&platform=ios")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(request.value(forHTTPHeaderField: "revision") == "2027-01-15.pre")
        #expect(request.value(forHTTPHeaderField: "x-klaviyo-api-test") == "true")
        #expect(request.value(forHTTPHeaderField: "accept") == "application/vnd.api+json")
        #expect(request.value(forHTTPHeaderField: "content-type") == nil)
        #expect(request.httpBody == nil)
    }

    @Test
    func postSetsJSONAPIContentType() async throws {
        let stub = StubSession()
        _ = try await InboxAPITransport.post(
            path: "/api/inbox-message-state-changes", body: Data("{}".utf8), token: token,
            session: stub.session, baseURL: baseURL
        )
        let request = try #require(stub.captured)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "content-type") == "application/vnd.api+json")
        #expect(request.httpBody == Data("{}".utf8))
    }

    @Test
    func bypassesCacheAndCookies() async throws {
        let stub = StubSession()
        _ = try await get(stub)
        let request = try #require(stub.captured)
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(!request.httpShouldHandleCookies)
        #expect(request.timeoutInterval == InboxAPITransport.timeout)
    }

    // MARK: - Query

    @Test
    func cursorPercentEncodingIsPassedThroughUntouched() async throws {
        let stub = StubSession()
        _ = try await get(stub, query: "profile_id=p1&page%5Bcursor%5D=ab%2Bc%3D%3D")
        let url = try #require(stub.captured?.url?.absoluteString)
        #expect(url.hasSuffix("page%5Bcursor%5D=ab%2Bc%3D%3D"), "\(url)")
    }

    @Test(arguments: ["page%5Bcursor%5D=a b", "a=%zz", "a=100%", "a=%2", "a=\u{FC}", "a=\n", "a=#frag"])
    func invalidQueryThrowsInsteadOfTrapping(query: String) async {
        let stub = StubSession()
        await #expect(throws: InboxAPITransportError.invalidURL) {
            try await get(stub, path: "/p", query: query)
        }
        #expect(stub.captured == nil)
    }

    @Test(arguments: ["a=b", "page%5Bcursor%5D=ab%2Bc%3D%3D", "a=%2f%2F", "x=1&y=2", "a=b+c"])
    func validEncodedQueriesAreAccepted(query: String) {
        #expect(InboxAPITransport.isValidPercentEncodedQuery(query))
    }

    @Test
    func pathWithoutLeadingSlashThrows() async {
        await #expect(throws: InboxAPITransportError.invalidURL) {
            try await get(StubSession(), path: "api/inbox-messages")
        }
    }

    @Test
    func emptyQueryAddsNoQuestionMark() async throws {
        let stub = StubSession()
        _ = try await get(stub, path: "/p", query: "")
        let url = try #require(stub.captured?.url?.absoluteString)
        #expect(!url.contains("?"))
    }

    @Test
    func encodeQueryValueEscapesReservedCharacters() {
        #expect(InboxAPITransport.encodeQueryValue("a+b c&d=e/f") == "a%2Bb%20c%26d%3De%2Ff")
        #expect(InboxAPITransport.encodeQueryValue("Az09-._~") == "Az09-._~")
    }

    @Test
    func refusesPlainHTTPBaseURL() async throws {
        let stub = StubSession()
        await #expect(throws: InboxAPITransportError.insecureBaseURL) {
            try await get(stub, base: #require(URLComponents(string: "http://a.klaviyo.com")))
        }
        #expect(stub.captured == nil)
    }

    // MARK: - Response

    @Test
    func responseExposesStatusBodyAndLowercasedHeaders() async throws {
        let response = try await get(StubSession(status: 429, body: "slow down", headers: ["Retry-After": "7"]))
        #expect(response.statusCode == 429)
        #expect(String(data: response.body, encoding: .utf8) == "slow down")
        #expect(response.headers["retry-after"] == "7")
    }

    @Test(arguments: [301, 400, 401, 403, 404, 500, 503])
    func non2xxIsReturnedNotThrown(status: Int) async throws {
        let response = try await get(StubSession(status: status), path: "/p")
        #expect(response.statusCode == status)
    }

    @Test
    func responseDescriptionOmitsBodyAndHeaders() {
        let response = InboxAPIResponse(
            statusCode: 200, body: Data("profile-123 secret content".utf8), headers: ["x": "y"]
        )
        for text in [response.description, response.debugDescription, "\(response)", String(reflecting: response)] {
            #expect(!text.contains("profile-123"), "\(text)")
            #expect(!text.contains("secret"), "\(text)")
        }
    }

    // MARK: - Errors

    @Test
    func offlineErrorCarriesNoRequestDetail() async {
        do {
            let offline = StubSession(throwing: URLError(.notConnectedToInternet))
            _ = try await get(offline, path: "/p", query: "profile_id=p1")
            Issue.record("expected throw")
        } catch {
            #expect(error as? InboxAPITransportError == .offline)
            #expect(!"\(error)".contains(token))
        }
    }

    @Test
    func otherURLErrorMapsToNetwork() async {
        await #expect(throws: InboxAPITransportError.network(.timedOut)) {
            try await get(StubSession(throwing: URLError(.timedOut)), path: "/p")
        }
    }

    @Test
    func cancelledURLErrorBecomesCancellationError() async {
        await #expect(throws: CancellationError.self) {
            try await get(StubSession(throwing: URLError(.cancelled)), path: "/p")
        }
    }

    @Test
    func nonHTTPResponseThrows() async {
        let stub = StubSession()
        stub.reply = { request in
            (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
        }
        await #expect(throws: InboxAPITransportError.notHTTPResponse) {
            try await get(stub, path: "/p")
        }
    }

    // MARK: - Inbox session

    @Test
    func inboxSessionHasNoCacheAndNoDefaultContentType() {
        let configuration = createInboxSession(protocolClasses: []).configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpAdditionalHeaders?["content-type"] == nil)
        #expect(configuration.httpAdditionalHeaders?["X-Klaviyo-Mobile"] as? String == "1")
    }

    @Test
    func sdkSessionIsUnchanged() {
        let session = createEmphemeralSession(protocolClasses: [])
        #expect(session.delegate == nil)
        #expect(session.configuration.httpAdditionalHeaders?["content-type"] as? String == "application/json")
    }
}
#endif
