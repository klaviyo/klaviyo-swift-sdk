//
//  InboxAPITransportTests.swift
//  KlaviyoCoreTests
//

@testable import KlaviyoCore
import XCTest

@MainActor
final class InboxAPITransportTests: XCTestCase {
    private let token = "secret.jwt.token"
    private var captured: URLRequest?

    override func setUp() {
        super.setUp()
        environment = KlaviyoEnvironment.test()
        captured = nil
    }

    private func stub(status: Int = 200, body: String = "{}", headers: [String: String] = [:]) {
        environment.networkSession = { [unowned self] in
            NetworkSession.test(data: { request in
                self.captured = request
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers
                )!
                return (Data(body.utf8), response)
            })
        }
    }

    func testGetSendsRequiredHeadersAndNoBody() async throws {
        stub()
        _ = try await InboxAPITransport.get(
            path: "/api/inbox-messages",
            percentEncodedQuery: "profile_id=p1&platform=ios",
            token: token
        )
        let request = try XCTUnwrap(captured)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "https://\(environment.apiURL().host ?? "")/api/inbox-messages?profile_id=p1&platform=ios")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret.jwt.token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "revision"), "2027-01-15.pre")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-klaviyo-api-test"), "true")
        XCTAssertEqual(request.value(forHTTPHeaderField: "accept"), "application/vnd.api+json")
        XCTAssertNil(request.httpBody)
    }

    func testPostSetsJSONAPIContentType() async throws {
        stub()
        _ = try await InboxAPITransport.post(
            path: "/api/inbox-message-state-changes", body: Data("{}".utf8), token: token
        )
        let request = try XCTUnwrap(captured)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "content-type"), "application/vnd.api+json")
        XCTAssertEqual(request.httpBody, Data("{}".utf8))
    }

    func testBypassesCacheAndCookies() async throws {
        stub()
        _ = try await InboxAPITransport.get(path: "/api/inbox-messages", percentEncodedQuery: nil, token: token)
        let request = try XCTUnwrap(captured)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.timeoutInterval, InboxAPITransport.timeout)
    }

    func testCursorPercentEncodingIsPassedThroughUntouched() async throws {
        stub()
        let cursor = "ab%2Bc%3D%3D"
        _ = try await InboxAPITransport.get(
            path: "/api/inbox-messages",
            percentEncodedQuery: "profile_id=p1&page%5Bcursor%5D=\(cursor)",
            token: token
        )
        let url = try XCTUnwrap(captured?.url?.absoluteString)
        XCTAssertTrue(url.hasSuffix("page%5Bcursor%5D=ab%2Bc%3D%3D"), url)
    }

    func testInvalidQueryThrowsInsteadOfTrapping() async {
        stub()
        for query in ["page%5Bcursor%5D=a b", "a=%zz", "a=100%", "a=%2", "a=\u{FC}", "a=\n", "a=#frag"] {
            do {
                _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: query, token: token)
                XCTFail("expected throw for \(query.debugDescription)")
            } catch {
                XCTAssertEqual(error as? InboxAPITransportError, .invalidURL, query.debugDescription)
            }
        }
        XCTAssertNil(captured)
    }

    func testValidEncodedQueriesAreAccepted() {
        for query in ["a=b", "page%5Bcursor%5D=ab%2Bc%3D%3D", "a=%2f%2F", "x=1&y=2", "a=b+c"] {
            XCTAssertTrue(InboxAPITransport.isValidPercentEncodedQuery(query), query)
        }
    }

    func testPathWithoutLeadingSlashThrows() async {
        stub()
        do {
            _ = try await InboxAPITransport.get(path: "api/inbox-messages", percentEncodedQuery: nil, token: token)
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? InboxAPITransportError, .invalidURL)
        }
    }

    func testEmptyQueryAddsNoQuestionMark() async throws {
        stub()
        _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: "", token: token)
        XCTAssertFalse(try XCTUnwrap(captured?.url?.absoluteString).contains("?"))
    }

    func testEncodeQueryValueEscapesReservedCharacters() {
        XCTAssertEqual(InboxAPITransport.encodeQueryValue("a+b c&d=e/f"), "a%2Bb%20c%26d%3De%2Ff")
        XCTAssertEqual(InboxAPITransport.encodeQueryValue("Az09-._~"), "Az09-._~")
    }

    func testResponseExposesStatusBodyAndLowercasedHeaders() async throws {
        stub(status: 429, body: "slow down", headers: ["Retry-After": "7"])
        let response = try await InboxAPITransport.get(
            path: "/api/inbox-messages", percentEncodedQuery: nil, token: token
        )
        XCTAssertEqual(response.statusCode, 429)
        XCTAssertEqual(String(data: response.body, encoding: .utf8), "slow down")
        XCTAssertEqual(response.headers["retry-after"], "7")
    }

    func testNon2xxIsReturnedNotThrown() async throws {
        for status in [301, 400, 401, 403, 404, 500, 503] {
            stub(status: status)
            let response = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: nil, token: token)
            XCTAssertEqual(response.statusCode, status)
        }
    }

    func testResponseDescriptionOmitsBodyAndHeaders() {
        let response = InboxAPIResponse(
            statusCode: 200, body: Data("profile-123 secret content".utf8), headers: ["x": "y"]
        )
        for text in [response.description, response.debugDescription, "\(response)", String(reflecting: response)] {
            XCTAssertFalse(text.contains("profile-123"), text)
            XCTAssertFalse(text.contains("secret"), text)
        }
    }

    func testTransportErrorsCarryNoRequestDetail() async {
        environment.networkSession = { NetworkSession.test(data: { _ in throw URLError(.notConnectedToInternet) }) }
        do {
            _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: "profile_id=p1", token: token)
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? InboxAPITransportError, .offline)
            XCTAssertFalse("\(error)".contains(token))
        }
    }

    func testOtherURLErrorMapsToNetwork() async {
        environment.networkSession = { NetworkSession.test(data: { _ in throw URLError(.timedOut) }) }
        do {
            _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: nil, token: token)
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? InboxAPITransportError, .network(.timedOut))
        }
    }

    func testCancelledURLErrorBecomesCancellationError() async {
        environment.networkSession = { NetworkSession.test(data: { _ in throw URLError(.cancelled) }) }
        do {
            _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: nil, token: token)
            XCTFail("expected throw")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testNonHTTPResponseThrows() async {
        environment.networkSession = {
            NetworkSession.test(data: { request in
                (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
            })
        }
        do {
            _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: nil, token: token)
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? InboxAPITransportError, .notHTTPResponse)
        }
    }

    func testRefusesPlainHTTPBaseURL() async {
        stub()
        environment.apiURL = {
            var components = URLComponents()
            components.scheme = "http"
            components.host = "a.klaviyo.com"
            return components
        }
        do {
            _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: nil, token: token)
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? InboxAPITransportError, .insecureBaseURL)
            XCTAssertNil(captured)
        }
    }

    func testDoesNotTouchKlaviyoAPIRequestHandler() async throws {
        stub()
        var handlerCalls = 0
        let previous = KlaviyoAPI.requestHandler
        KlaviyoAPI.requestHandler = { _, _, _ in handlerCalls += 1 }
        defer { KlaviyoAPI.requestHandler = previous }
        _ = try await InboxAPITransport.get(path: "/p", percentEncodedQuery: nil, token: token)
        XCTAssertEqual(handlerCalls, 0)
    }
}

// MARK: - Redirect guard (real URLSession, mocked protocol)

/// Answers the first request with a cross-host 302, then records any follow-up.
class RedirectingURLProtocol: URLProtocol {
    nonisolated(unsafe) static var followedRequests = [URLRequest]()

    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else { return }
        if url.host == "a.klaviyo.com" {
            let target = URL(string: "https://elsewhere.example.com/landing?profile_id=p1")!
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString]
            )!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            // A real loader also delivers the 3xx itself when the delegate declines the redirect.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)
        } else {
            Self.followedRequests.append(request)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("landed".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

@MainActor
final class AuthenticatedRedirectGuardTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // createEmphemeralSession reads the lazy `NetworkSession.defaultUserAgent` static from `environment`.
        environment = KlaviyoEnvironment.test()
        RedirectingURLProtocol.followedRequests = []
    }

    func testAuthenticatedRequestSurfacesRedirectAndDoesNotFollowIt() async throws {
        let session = createEmphemeralSession(protocolClasses: [RedirectingURLProtocol.self])
        var request = try URLRequest(url: XCTUnwrap(URL(string: "https://a.klaviyo.com/api/inbox-messages?profile_id=p1")))
        request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 302)
        XCTAssertTrue(RedirectingURLProtocol.followedRequests.isEmpty)
    }

    func testUnauthenticatedRequestStillFollowsRedirects() async throws {
        let session = createEmphemeralSession(protocolClasses: [RedirectingURLProtocol.self])
        let request = try URLRequest(url: XCTUnwrap(URL(string: "https://a.klaviyo.com/client/profiles")))
        let (_, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(RedirectingURLProtocol.followedRequests.count, 1)
    }
}
