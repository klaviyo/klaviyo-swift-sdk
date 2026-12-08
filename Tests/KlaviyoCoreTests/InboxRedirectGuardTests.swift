//
//  InboxRedirectGuardTests.swift
//  KlaviyoCoreTests
//

@testable import KlaviyoCore
import Foundation

#if canImport(Testing)
import Testing

/// Answers the first request with a cross-host 302, then records any follow-up.
private class RedirectingURLProtocol: URLProtocol {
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

/// Serialized because `RedirectingURLProtocol` records into a static.
@Suite(.serialized)
struct InboxRedirectGuardTests {
    private let url = URL(string: "https://a.klaviyo.com/api/inbox-messages?profile_id=p1")!

    @Test
    func inboxSessionSurfacesRedirectAndDoesNotFollowIt() async throws {
        RedirectingURLProtocol.followedRequests = []
        let session = createInboxSession(protocolClasses: [RedirectingURLProtocol.self])
        var request = URLRequest(url: url)
        request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 302)
        #expect(RedirectingURLProtocol.followedRequests.isEmpty)
    }

    @Test
    func sdkSessionStillFollowsAuthenticatedRedirects() async throws {
        RedirectingURLProtocol.followedRequests = []
        let session = createEmphemeralSession(protocolClasses: [RedirectingURLProtocol.self])
        var request = URLRequest(url: url)
        request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(RedirectingURLProtocol.followedRequests.count == 1)
    }
}
#endif
